import CoreLocation
import Coverage
import Foundation
import HealthExport
import HealthKit
import HealthWriter
import ImportPlan
import ImportRun
import ObjCExceptions
import UIKit

/// Saves a made-up record of each type, tries what the importer will rely on, and removes everything again.
@MainActor @Observable
final class Probe {
    enum State: Equatable {
        case ready, running(String), finished, failed(String)
    }

    private(set) var state = State.ready
    private(set) var report = Report()

    private let store = HKHealthStore()
    /// Two days ago, so nothing lies in the future or in a day that's still counted.
    private let start = Date(timeIntervalSinceNow: -2 * 86_400)

    func run() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            state = .failed("This device has no Health data store.")
            return
        }
        do {
            report = Report(system: "iOS \(UIDevice.current.systemVersion)")
            let coverage = try Coverage.bundled()
            state = .running("Asking for permission")
            let granted = try await authorize(coverage)
            state = .running("Saving one record of each type")
            await saveEachType(coverage, granted: granted)
            state = .running("Trying what the importer relies on")
            await check("Units as an export writes them") { self.readUnits() }
            await check("The same record twice") { try await self.repeatRecord() }
            await check("The same record in a newer version") { try await self.replaceRecord() }
            await check("Two devices, the same hour") { try await self.overlapSteps() }
            await check("Blood pressure") { try await self.saveBloodPressure() }
            await check("Food") { try await self.saveFood() }
            await check("Workout with a route") { try await self.saveWorkout() }
            await check("Hearing test") { try await self.saveAudiogram() }
            await check("Glasses prescription") { try await self.savePrescription() }
            await check("Light intensity details") { try await self.saveLightIntensity() }
            await check("Remove everything again") { try await self.removeAll(granted) }
            state = .running("Importing a made-up export")
            await check("Import, import again and undo") { try await self.importSample(coverage) }
            try writeReport()
            state = .finished
        } catch {
            state = .failed(String(describing: error))
        }
    }

    // MARK: Permission

    private struct Refusal: Error, CustomStringConvertible {
        let description: String
    }

    private static func sampleType(_ name: String) -> HKSampleType? {
        if name.hasPrefix("HKQuantityTypeIdentifier") {
            return HKObjectType.quantityType(forIdentifier: HKQuantityTypeIdentifier(rawValue: name))
        }
        if name.hasPrefix("HKCategoryTypeIdentifier") {
            return HKObjectType.categoryType(forIdentifier: HKCategoryTypeIdentifier(rawValue: name))
        }
        return nil
    }

    /// Asks for every type at once. HealthKit raises an exception that names the types it never
    /// allows, so those are noted and left out, until it shows the sheet.
    private func authorize(_ coverage: Coverage) async throws -> [String: HKSampleType] {
        var wanted: [String: HKSampleType] = [:]
        for (name, type) in coverage.types where type.kind != .correlation {
            if let sampleType = Self.sampleType(name) {
                wanted[name] = sampleType
            } else {
                report.types.append(.init(name: name, outcome: .missing))
            }
        }
        // They are not in coverage.json's types, because an export has elements of their own for them.
        let extras: Set<HKSampleType> = [
            .workoutType(), HKSeriesType.workoutRoute(), HKObjectType.audiogramSampleType(), HKObjectType.visionPrescriptionType(),
        ]
        while true {
            guard let reason = try await request(Set(wanted.values).union(extras)) else { break }
            let named = Set(reason.split { !$0.isLetter && !$0.isNumber }.map(String.init))
            let disallowed = wanted.keys.filter(named.contains)
            guard !disallowed.isEmpty else { throw Refusal(description: reason) }
            for name in disallowed {
                wanted[name] = nil
                report.types.append(.init(name: name, outcome: .disallowed))
            }
        }
        return wanted
    }

    /// Returns the reason of the exception, or nil once the person has answered.
    private func request(_ types: Set<HKSampleType>) async throws -> String? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String?, any Error>) in
            let reason = HIExceptionReason {
                store.requestAuthorization(toShare: types, read: [HKObjectType.workoutType(), HKSeriesType.workoutRoute()]) { _, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
            if let reason {
                continuation.resume(returning: reason)
            }
        }
    }

    // MARK: One record of each type

    private func saveEachType(_ coverage: Coverage, granted: [String: HKSampleType]) async {
        for (name, sampleType) in granted.sorted(by: { $0.key < $1.key }) {
            guard let type = coverage.types[name] else { continue }
            let longest = sampleType.isMaximumDurationRestricted ? sampleType.maximumAllowedDuration : nil
            guard store.authorizationStatus(for: sampleType) == .sharingAuthorized else {
                report.types.append(.init(name: name, outcome: .notGranted, longestSeconds: longest))
                continue
            }
            var accepted = 0, refusals: [String] = []
            for (value, number) in values(of: type) {
                do {
                    try await save { self.sample(sampleType, type, value: number) }
                    accepted += 1
                } catch {
                    refusals.append([value, describe(error)].filter { !$0.isEmpty }.joined(separator: ": "))
                }
            }
            report.types.append(.init(
                name: name, outcome: accepted > 0 ? .saved : .refused,
                detail: refusals.isEmpty ? nil : refusals.joined(separator: "; "), longestSeconds: longest
            ))
        }
        report.types.sort { $0.name < $1.name }
    }

    /// Every value of a category, and one nameless value for a quantity.
    private func values(of type: Coverage.DataType) -> [(String, Int)] {
        type.kind == .category ? (type.values ?? [:]).sorted { $0.value < $1.value }.map { ($0.key, $0.value) } : [("", 1)]
    }

    private func sample(_ sampleType: HKSampleType, _ type: Coverage.DataType, value: Int) -> HKObject? {
        // Some types, such as the menopausal state, only take a moment.
        let isMoment = sampleType.isMaximumDurationRestricted && sampleType.maximumAllowedDuration == 0
        let end = isMoment ? start : start.addingTimeInterval(60)
        if let quantityType = sampleType as? HKQuantityType, let unit = type.unit {
            let quantity = HKQuantity(unit: HKUnit(from: unit), doubleValue: Self.plausible[unit] ?? 1)
            let metadata: [String: Any] = quantityType == HKQuantityType(.insulinDelivery)
                ? [HKMetadataKeyInsulinDeliveryReason: HKInsulinDeliveryReason.basal.rawValue] : [:]
            return HKQuantitySample(type: quantityType, quantity: quantity, start: start, end: end, metadata: metadata)
        }
        if let categoryType = sampleType as? HKCategoryType {
            let metadata: [String: Any] = categoryType == HKCategoryType(.menstrualFlow) ? [HKMetadataKeyMenstrualCycleStart: true] : [:]
            return HKCategorySample(type: categoryType, value: value, start: start, end: end, metadata: metadata)
        }
        return nil
    }

    private static let plausible: [String: Double] = [
        "%": 0.5, "degC": 36, "mmHg": 100, "dBASPL": 60, "appleEffortScore": 5, "ms": 40, "mg/dL": 90, "count/min": 60,
    ]

    /// Makes and saves a record, turning HealthKit's exceptions into errors.
    private func save(_ make: () -> HKObject?) async throws {
        var made: HKObject?
        if let reason = HIExceptionReason({ made = make() }) {
            throw Refusal(description: reason)
        }
        guard let object = made else { throw Refusal(description: "No record could be made") }
        try await store.save(object)
    }

    // MARK: What the importer relies on

    private func check(_ name: String, _ body: () async throws -> String) async {
        do {
            report.checks.append(.init(name: name, result: try await body()))
        } catch {
            report.checks.append(.init(name: name, result: "FAILED: \(describe(error))"))
        }
    }

    private func describe(_ error: any Error) -> String {
        if let refusal = error as? Refusal { return refusal.description }
        let error = error as NSError
        return "\(error.domain) \(error.code): \(error.localizedDescription)"
    }

    private func readUnits() -> String {
        let units: [(String, HKQuantityTypeIdentifier)] = [
            ("mL/min·kg", .vo2Max), ("kcal/hr·kg", .physicalEffort), ("mmol<180.1558800000541>/L", .bloodGlucose),
            ("dBASPL", .environmentalAudioExposure), ("degF", .bodyTemperature), ("km/hr", .walkingSpeed), ("Cal", .activeEnergyBurned),
        ]
        return units.map { text, identifier in
            var fits = false
            let reason = HIExceptionReason { fits = HKQuantityType(identifier).is(compatibleWith: HKUnit(from: text)) }
            return "\(text): \(reason == nil ? (fits ? "read" : "read as something else") : "not read")"
        }.joined(separator: "; ")
    }

    private func bodyMass(_ kilograms: Double, id: String, version: Int) -> HKQuantitySample {
        HKQuantitySample(
            type: HKQuantityType(.bodyMass), quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: kilograms),
            start: start, end: start, metadata: [HKMetadataKeySyncIdentifier: id, HKMetadataKeySyncVersion: version]
        )
    }

    private func bodyMasses(id: String) async throws -> [Double] {
        let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [id])
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.bodyMass), predicate: predicate)], sortDescriptors: []
        )
        return try await query.result(for: store).map { $0.quantity.doubleValue(for: .gramUnit(with: .kilo)) }
    }

    private func repeatRecord() async throws -> String {
        let id = "probe-repeat-\(UUID().uuidString)"
        try await store.save(bodyMass(70, id: id, version: 1))
        var second = "accepted"
        do {
            try await store.save(bodyMass(70, id: id, version: 1))
        } catch {
            second = "refused (\(describe(error)))"
        }
        return "second save \(second), records in Health: \(try await bodyMasses(id: id).count)"
    }

    private func replaceRecord() async throws -> String {
        let id = "probe-replace-\(UUID().uuidString)"
        try await store.save(bodyMass(70, id: id, version: 1))
        try await store.save(bodyMass(71, id: id, version: 2))
        return "records in Health: \(try await bodyMasses(id: id).map { "\($0) kg" }.joined(separator: ", "))"
    }

    private func overlapSteps() async throws -> String {
        let type = HKQuantityType(.stepCount)
        let hour = Calendar.current.startOfDay(for: start.addingTimeInterval(-5 * 86_400)).addingTimeInterval(12 * 3600)
        let end = hour.addingTimeInterval(3600)
        for (device, steps) in [("Watch", 1000.0), ("iPhone", 800.0)] {
            let device = HKDevice(
                name: device, manufacturer: "Probe", model: device, hardwareVersion: nil, firmwareVersion: nil,
                softwareVersion: nil, localIdentifier: nil, udiDeviceIdentifier: nil
            )
            try await store.save(HKQuantitySample(
                type: type, quantity: HKQuantity(unit: .count(), doubleValue: steps), start: hour, end: end, device: device, metadata: nil
            ))
        }
        let predicate = HKQuery.predicateForSamples(withStart: hour, end: end)
        let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: type, predicate: predicate), options: .cumulativeSum)
        let total = try await query.result(for: store)?.sumQuantity()?.doubleValue(for: .count())
        return "1000 and 800 steps give a total of \(total.map { "\(Int($0))" } ?? "nothing")"
    }

    private func saveBloodPressure() async throws -> String {
        let parts: Set<HKSample> = [
            HKQuantitySample(type: HKQuantityType(.bloodPressureSystolic), quantity: HKQuantity(unit: .millimeterOfMercury(), doubleValue: 118), start: start, end: start),
            HKQuantitySample(type: HKQuantityType(.bloodPressureDiastolic), quantity: HKQuantity(unit: .millimeterOfMercury(), doubleValue: 76), start: start, end: start),
        ]
        try await save { HKCorrelation(type: HKCorrelationType(.bloodPressure), start: self.start, end: self.start, objects: parts) }
        return "saved as one group"
    }

    private func saveFood() async throws -> String {
        let parts: Set<HKSample> = [
            HKQuantitySample(type: HKQuantityType(.dietaryEnergyConsumed), quantity: HKQuantity(unit: .kilocalorie(), doubleValue: 95), start: start, end: start),
            HKQuantitySample(type: HKQuantityType(.dietarySugar), quantity: HKQuantity(unit: .gram(), doubleValue: 19), start: start, end: start),
        ]
        try await save {
            HKCorrelation(type: HKCorrelationType(.food), start: self.start, end: self.start, objects: parts, metadata: [HKMetadataKeyFoodType: "Apple"])
        }
        return "saved as one group"
    }

    private func saveWorkout() async throws -> String {
        let begin = start.addingTimeInterval(3600), end = begin.addingTimeInterval(600)
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .running
        configuration.locationType = .outdoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: nil)
        try await builder.beginCollection(at: begin)
        try await builder.addSamples([
            HKQuantitySample(type: HKQuantityType(.distanceWalkingRunning), quantity: HKQuantity(unit: .meter(), doubleValue: 1500), start: begin, end: end),
            HKQuantitySample(type: HKQuantityType(.activeEnergyBurned), quantity: HKQuantity(unit: .kilocalorie(), doubleValue: 110), start: begin, end: end),
        ])
        try await builder.addWorkoutEvents([
            HKWorkoutEvent(type: .segment, dateInterval: DateInterval(start: begin, end: end), metadata: nil),
        ])
        try await builder.addMetadata([HKMetadataKeyIndoorWorkout: false])
        try await builder.endCollection(at: end)
        guard let workout = try await builder.finishWorkout() else { throw Refusal(description: "No workout came back") }

        let route = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        try await route.insertRouteData((0..<60).map { second in
            CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: 50 + Double(second) / 10_000, longitude: 10), altitude: 40,
                horizontalAccuracy: 3, verticalAccuracy: 3, course: 0, speed: 2.5, timestamp: begin.addingTimeInterval(Double(second))
            )
        })
        _ = try await route.finishRoute(with: workout, metadata: nil)
        let meters = workout.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter())
        return "saved with \(meters.map { "\(Int($0)) m" } ?? "no distance"), \(workout.workoutEvents?.count ?? 0) event, and its route"
    }

    private func saveAudiogram() async throws -> String {
        let hearing = HKUnit.decibelHearingLevel()
        let points = try [500.0, 1000, 2000].map { frequency in
            try HKAudiogramSensitivityPoint(frequency: HKQuantity(unit: .hertz(), doubleValue: frequency), tests: [
                HKAudiogramSensitivityTest(sensitivity: HKQuantity(unit: hearing, doubleValue: 10), type: .air, masked: false, side: .left, clampingRange: nil),
                HKAudiogramSensitivityTest(sensitivity: HKQuantity(unit: hearing, doubleValue: 15), type: .air, masked: false, side: .right, clampingRange: nil),
            ])
        }
        try await save { HKAudiogramSample(sensitivityPoints: points, start: self.start, end: self.start.addingTimeInterval(60), device: nil, metadata: nil) }
        return "saved"
    }

    private func savePrescription() async throws -> String {
        var prescription: HKGlassesPrescription?
        try await save {
            let lens = HKGlassesLensSpecification(
                sphere: HKQuantity(unit: .diopter(), doubleValue: -0.75), cylinder: nil, axis: nil, addPower: nil,
                vertexDistance: nil, prism: nil, farPupillaryDistance: nil, nearPupillaryDistance: nil
            )
            prescription = HKGlassesPrescription(
                rightEyeSpecification: lens, leftEyeSpecification: lens, dateIssued: self.start, expirationDate: nil, device: nil, metadata: nil
            )
            return prescription
        }
        // HealthKit can't delete these by type, as it can the others.
        if let prescription {
            try await store.delete(prescription)
        }
        return "saved, and removed by itself"
    }

    /// An export has an average next to the maximum that Apple documents.
    private func saveLightIntensity() async throws -> String {
        let light = HKQuantity(unit: .lux(), doubleValue: 1500)
        try await save {
            HKQuantitySample(
                type: HKQuantityType(.timeInDaylight), quantity: HKQuantity(unit: .minute(), doubleValue: 1),
                start: self.start.addingTimeInterval(7200), end: self.start.addingTimeInterval(7260),
                metadata: [HKMetadataKeyMaximumLightIntensity: light, "HKMetadataKeyAverageLightIntensity": light]
            )
        }
        return "saved, average and maximum"
    }

    private func removeAll(_ granted: [String: HKSampleType]) async throws -> String {
        let mine = HKQuery.predicateForObjects(from: HKSource.default())
        // Groups and workouts first: they hold records of the other types.
        var types: [HKObjectType] = [
            HKCorrelationType(.bloodPressure), HKCorrelationType(.food), HKSeriesType.workoutRoute(), HKObjectType.workoutType(),
            HKObjectType.audiogramSampleType(),
        ]
        types += granted.values.filter { store.authorizationStatus(for: $0) == .sharingAuthorized }
        var removed = 0, problems: [String] = []
        for type in types {
            do {
                removed += try await store.deleteObjects(of: type, predicate: mine)
            } catch {
                problems.append("\(type.identifier): \(describe(error))")
            }
        }
        return "\(removed) records removed" + (problems.isEmpty ? "" : ", problems: \(problems.joined(separator: "; "))")
    }

    /// Runs the importer on the export that the build made with `tools/export-check/make_sample.py`.
    private func importSample(_ coverage: Coverage) async throws -> String {
        guard let url = Bundle.main.url(forResource: "sample", withExtension: "zip") else { throw Refusal(description: "The app has no sample.zip") }
        let plan = try ImportPlan(export: HealthExport(url: url), coverage: coverage)
        let expected = try Summary(plan).types[HKQuantityTypeIdentifier.stepCount.rawValue]?.restoredTotal["count"] ?? 0
        let health = HealthKitStore(coverage: coverage)
        let importer = Importer(store: health)
        let start = ImportProgress(export: plan.export.fingerprint)

        let first = try await importer.run(plan, from: start) { _ in }
        let steps = try await mySteps()
        let second = try await importer.run(plan, from: start) { _ in }
        let stepsAgain = try await mySteps()
        let workouts = try await myWorkouts()
        let documents = try await myDocuments()
        let removed = try await health.removeAll { _ in }
        let stepsLeft = try await mySteps()
        let documentsLeft = try await myDocuments()
        let removedLater = try await health.removeAll { _ in }

        let result = "saved \(first.saved), refused \(first.refused), not allowed \(first.notAllowed), already there \(first.alreadyThere); "
            + "\(Int(steps.rounded())) of \(Int(expected.rounded())) steps, \(Int(stepsAgain.rounded())) after a second import; "
            + "\(workouts); \(documents); "
            + "undo removed \(removed) records and left \(Int(stepsLeft.rounded())) steps, \(documentsLeft)"
            + (removedLater > 0 ? ", but missed \(removedLater) records" : "")
        guard first.saved > 0, first.refused == 0, second.saved == first.saved, workouts == Self.sampleWorkout, documents == Self.sampleDocuments, documentsLeft == Self.noDocuments, abs(steps - expected) < 1, abs(stepsAgain - expected) < 1, stepsLeft == 0, removedLater == 0 else {
            throw Refusal(description: result + (first.setAside.first.map { "; \($0.type): \($0.reason)" } ?? ""))
        }
        return result
    }

    /// The sample's run, as its export describes it. HealthKit leaves out what was recorded in the pause: one of the 7 heart rates.
    private static let sampleWorkout = "1 workout of 28 minutes with 4760 m, 308 kcal, 6 heart rates, 4 events, 2 activities, 1 route of 300 places"

    private static let sampleDocuments = "1 hearing test, 2 prescriptions", noDocuments = "0 hearing test, 0 prescriptions"

    private func myDocuments() async throws -> String {
        func count(_ type: HKSampleType) async throws -> Int {
            let mine = HKQuery.predicateForObjects(from: HKSource.default())
            return try await HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: mine)], sortDescriptors: []).result(for: store).count
        }
        return "\(try await count(HKObjectType.audiogramSampleType())) hearing test, \(try await count(HKObjectType.visionPrescriptionType())) prescriptions"
    }

    /// What this app's workouts have, to compare with the sample.
    private func myWorkouts() async throws -> String {
        let mine = HKQuery.predicateForObjects(from: HKSource.default())
        let found = try await HKSampleQueryDescriptor(predicates: [.workout(mine)], sortDescriptors: []).result(for: store)
        guard let workout = found.first else { return "no workout" }
        func sum(_ type: HKQuantityTypeIdentifier, _ unit: HKUnit) -> Int {
            Int((workout.statistics(for: HKQuantityType(type))?.sumQuantity()?.doubleValue(for: unit) ?? 0).rounded())
        }
        let inside = HKQuery.predicateForObjects(from: workout)
        let rates = try await HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: inside)], sortDescriptors: []).result(for: store)
        let routes = try await HKSampleQueryDescriptor(predicates: [.workoutRoute(inside)], sortDescriptors: []).result(for: store)
        var places = 0
        for route in routes {
            for try await _ in HKWorkoutRouteQueryDescriptor(route).results(for: store) { places += 1 }
        }
        return "\(found.count) workout of \(Int((workout.duration / 60).rounded())) minutes with \(sum(.distanceWalkingRunning, .meter())) m, "
            + "\(sum(.activeEnergyBurned, .kilocalorie())) kcal, \(rates.count) heart rates, \(workout.workoutEvents?.count ?? 0) events, "
            + "\(workout.workoutActivities.count) activities, \(routes.count) route of \(places) places"
    }

    /// All steps this app has saved.
    private func mySteps() async throws -> Double {
        let mine = HKQuery.predicateForObjects(from: HKSource.default())
        let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: mine), options: .cumulativeSum)
        do {
            return try await query.result(for: store)?.sumQuantity()?.doubleValue(for: .count()) ?? 0
        } catch let error as HKError where error.code == .errorNoData {
            return 0
        }
    }

    // MARK: The report

    var reportText: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(report)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// `make probe` names a file on the Mac, which an app in the Simulator can write to.
    private func writeReport() throws {
        guard let path = ProcessInfo.processInfo.environment["PROBE_REPORT"] else { return }
        try reportText.write(toFile: path, atomically: true, encoding: .utf8)
    }
}
