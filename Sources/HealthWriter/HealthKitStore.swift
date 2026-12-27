import Coverage
import Foundation
import HealthKit
import ImportPlan
import ImportRun

/// Health on this device.
public struct HealthKitStore: RecordStore {
    let store = HKHealthStore()
    /// The types the importer writes and this version of iOS has, by Apple's identifier.
    let types: [String: HKSampleType]

    public init(coverage: Coverage) {
        var types: [String: HKSampleType] = [:]
        for (name, type) in coverage.types where type.write == .yes {
            types[name] = sampleType(name)
        }
        for name in [PlannedWorkout.typeName, PlannedRoute.typeName] {
            types[name] = sampleType(name)
        }
        self.types = types
    }

    public static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    // MARK: Permission

    /// Asks to write these types, and to read them to find what's already there. Apple's sheet lists only what wasn't decided before.
    ///
    /// iOS 26.5 leaves blood pressure off the sheet and still reports success, so check `undecided` afterwards.
    public func requestPermission(for names: Set<String>) async throws {
        // A group's permission is that of its parts.
        let wanted = Set(types.filter { names.contains($0.key) && !($0.value is HKCorrelationType) }.values)
        guard !wanted.isEmpty else { return }
        try await store.requestAuthorization(toShare: wanted, read: wanted)
    }

    /// The types nobody has allowed or refused yet.
    public func undecided(of names: Set<String>) -> Set<String> {
        names.filter { name in
            types[name].map { !($0 is HKCorrelationType) && store.authorizationStatus(for: $0) == .notDetermined } ?? false
        }
    }

    public func canSave(_ type: String) async -> Bool {
        types[type].map { store.authorizationStatus(for: $0) == .sharingAuthorized } ?? false
    }

    // MARK: Records

    public func others(_ type: String, unit: String?, from start: Date, to end: Date) async throws -> [StoredRecord] {
        guard let sampleType = types[type] else { return [] }
        // A unit that HealthKit can't read shows up when the record is saved.
        let healthKitUnit = try? unit.map { unit in try catching { HKUnit(from: unit) } }
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate),
            NSCompoundPredicate(notPredicateWithSubpredicate: HKQuery.predicateForObjects(from: HKSource.default())),
        ])
        let query = HKSampleQueryDescriptor(predicates: [.sample(type: sampleType, predicate: predicate)], sortDescriptors: [])
        let samples: [HKSample]
        do {
            samples = try await query.result(for: store)
        } catch let error as HKError where error.code == .errorAuthorizationNotDetermined {
            return []
        }
        return samples.compactMap { sample in
            if let sample = sample as? HKQuantitySample {
                guard let healthKitUnit, sample.quantity.is(compatibleWith: healthKitUnit) else { return nil }
                return StoredRecord(start: sample.startDate, end: sample.endDate, value: sample.quantity.doubleValue(for: healthKitUnit))
            }
            return (sample as? HKCategorySample).map { StoredRecord(start: $0.startDate, end: $0.endDate, value: Double($0.value)) }
        }
    }

    public func save(_ items: [PlannedItem]) async throws(SaveError) {
        do {
            try await store.save(items.map { try $0.healthKitObject() })
        } catch {
            throw saveError(error)
        }
    }

    func saveError(_ error: any Error) -> SaveError {
        if let error = error as? SaveError { return error }
        if let error = error as? Unusable { return .refused(reason: error.description) }
        guard let error = error as? HKError else { return .unavailable(reason: error.localizedDescription) }
        switch error.code {
        case .errorHealthDataUnavailable, .errorHealthDataRestricted, .errorDatabaseInaccessible, .errorUserCanceled:
            return .unavailable(reason: error.localizedDescription)
        default:
            return .refused(reason: error.localizedDescription)
        }
    }

    /// The sum of what the importer has saved of a type that adds up, such as steps, and that starts in this time. Nil when Health can't tell.
    public func total(of name: String, unit: String, startingIn time: ClosedRange<Date>? = nil) async -> Double? {
        guard let type = types[name] as? HKQuantityType, let unit = try? catching({ HKUnit(from: unit) }), type.is(compatibleWith: unit) else { return nil }
        var mine = HKQuery.predicateForObjects(from: HKSource.default())
        if let time {
            let starts = NSPredicate(
                format: "%K >= %@ AND %K <= %@", HKPredicateKeyPathStartDate, time.lowerBound as NSDate, HKPredicateKeyPathStartDate, time.upperBound as NSDate
            )
            mine = NSCompoundPredicate(andPredicateWithSubpredicates: [mine, starts])
        }
        let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: type, predicate: mine), options: .cumulativeSum)
        return try? await query.result(for: store)?.sumQuantity()?.doubleValue(for: unit)
    }

    public func removeAll() async throws -> Int {
        let mine = HKQuery.predicateForObjects(from: HKSource.default())
        // Routes, workouts and groups first, because they hold records of the other types.
        let holders = [PlannedRoute.typeName, PlannedWorkout.typeName].compactMap { types[$0] }.filter { store.authorizationStatus(for: $0) == .sharingAuthorized }
        let groups = holders + types.values.filter { $0 is HKCorrelationType }
        let allowed = types.values.filter { !($0 is HKCorrelationType) && !holders.contains($0) && store.authorizationStatus(for: $0) == .sharingAuthorized }
        var removed = 0
        var problem: (any Error)?
        for type in groups + allowed {
            do {
                removed += try await store.deleteObjects(of: type, predicate: mine)
            } catch let error as HKError where error.code == .errorNoData {
                continue
            } catch let error as HKError where type is HKCorrelationType && [.errorAuthorizationNotDetermined, .errorAuthorizationDenied].contains(error.code) {
                continue
            } catch {
                problem = problem ?? error
            }
        }
        if let problem { throw problem }
        return removed
    }
}
