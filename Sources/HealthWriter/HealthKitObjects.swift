import CoreLocation
import Foundation
import HealthExport
import HealthKit
import ImportPlan
import ObjCExceptions

/// Why a planned record can't become one of HealthKit's.
struct Unusable: Error, CustomStringConvertible {
    let description: String
}

/// Turns the exceptions HealthKit raises, for a unit it can't read for instance, into errors.
func catching<Result>(_ body: () throws -> Result) throws -> Result {
    var result: Swift.Result<Result, any Error>?
    if let reason = HIExceptionReason({ result = Swift.Result(catching: body) }) {
        throw Unusable(description: reason)
    }
    guard let result else { throw Unusable(description: "Nothing came back") }
    return try result.get()
}

/// Reads a unit. HealthKit raises an exception for one it can't read, so call it inside `catching`.
private func healthKitUnit(_ text: String) throws -> HKUnit {
    // HealthKit takes an empty text for a plain number.
    guard !text.isEmpty else { throw Unusable(description: "The unit is empty") }
    return HKUnit(from: text)
}

func sampleType(_ name: String) -> HKSampleType? {
    if name.hasPrefix("HKQuantityTypeIdentifier") {
        return HKObjectType.quantityType(forIdentifier: HKQuantityTypeIdentifier(rawValue: name))
    }
    if name.hasPrefix("HKCategoryTypeIdentifier") {
        return HKObjectType.categoryType(forIdentifier: HKCategoryTypeIdentifier(rawValue: name))
    }
    if name == PlannedWorkout.typeName { return .workoutType() }
    if name == PlannedRoute.typeName { return HKSeriesType.workoutRoute() }
    if name == PlannedHearingTest.typeName { return HKObjectType.audiogramSampleType() }
    if name == PlannedPrescription.typeName { return HKObjectType.visionPrescriptionType() }
    if name.hasPrefix("HKCorrelationTypeIdentifier") {
        return HKObjectType.correlationType(forIdentifier: HKCorrelationTypeIdentifier(rawValue: name))
    }
    return nil
}

extension PlannedItem {
    func healthKitObject() throws -> HKObject {
        switch self {
        case .record(let record): try record.healthKitSample()
        case .group(let group): try group.healthKitCorrelation()
        case .workout: throw Unusable(description: "A workout is saved on its own")
        case .hearingTest(let test): try test.healthKitAudiogram()
        case .prescription(let prescription): try prescription.healthKitPrescription()
        }
    }
}

extension PlannedRecord {
    /// Always 1: a record of an export never changes. A higher one would replace what's in Health.
    static let syncVersion = 1

    func healthKitSample() throws -> HKSample {
        try catching {
            let type = sampleType(self.type)
            let metadata = try healthKitMetadata(details, identifier: identifier)
            // An export has whole seconds, so a short record can look like a moment, which sound levels can't be.
            // A date can't hold a millisecond exactly, so it gets a bit more than HealthKit's minimum.
            let shortest = type.flatMap { $0.isMinimumDurationRestricted ? $0.minimumAllowedDuration * 1.01 : nil } ?? 0
            let longEnough = max(end, start.addingTimeInterval(shortest))
            switch (value, type) {
            case (.quantity(let number, let unit), let type as HKQuantityType):
                return try HKQuantitySample(
                    type: type, quantity: HKQuantity(unit: healthKitUnit(unit), doubleValue: number), start: start, end: longEnough,
                    device: device?.healthKitDevice, metadata: metadata
                )
            case (.category(let number), let type as HKCategoryType):
                return HKCategorySample(type: type, value: number, start: start, end: longEnough, device: device?.healthKitDevice, metadata: metadata)
            default:
                throw Unusable(description: "This version of iOS doesn't have \(self.type)")
            }
        }
    }
}

extension PlannedGroup {
    func healthKitCorrelation() throws -> HKCorrelation {
        let samples = try Set(parts.map { try $0.healthKitSample() })
        guard let type = sampleType(type) as? HKCorrelationType else { throw Unusable(description: "This version of iOS doesn't have \(type)") }
        return try catching {
            try HKCorrelation(
                type: type, start: start, end: end, objects: samples, device: device?.healthKitDevice,
                metadata: healthKitMetadata(details, identifier: identifier)
            )
        }
    }
}

private extension Amount {
    /// Call it inside `catching`, because it reads a unit.
    func healthKitQuantity() throws -> HKQuantity {
        try HKQuantity(unit: healthKitUnit(unit), doubleValue: value)
    }
}

extension PlannedHearingTest {
    func healthKitAudiogram() throws -> HKAudiogramSample {
        try catching {
            let points = try points.map { point in
                var tests: [HKAudiogramSensitivityTest] = []
                if let left = point.left { tests.append(try left.healthKitTest(.left)) }
                if let right = point.right { tests.append(try right.healthKitTest(.right)) }
                return try HKAudiogramSensitivityPoint(frequency: point.frequency.healthKitQuantity(), tests: tests)
            }
            return try HKAudiogramSample(
                sensitivityPoints: points, start: start, end: end, device: device?.healthKitDevice, metadata: healthKitMetadata(details, identifier: identifier)
            )
        }
    }
}

private extension PlannedHearingTest.Ear {
    func healthKitTest(_ side: HKAudiogramSensitivityTestSide) throws -> HKAudiogramSensitivityTest {
        var range: HKAudiogramSensitivityPointClampingRange?
        if lowestLevel != nil || highestLevel != nil {
            range = try HKAudiogramSensitivityPointClampingRange(lowerBound: lowestLevel.map { NSNumber(value: $0) }, upperBound: highestLevel.map { NSNumber(value: $0) })
        }
        // An export doesn't say how the sound reached the ear. Health's own tests use headphones.
        return try HKAudiogramSensitivityTest(sensitivity: sensitivity.healthKitQuantity(), type: .air, masked: isMasked, side: side, clampingRange: range)
    }
}

extension PlannedPrescription {
    func healthKitPrescription() throws -> HKVisionPrescription {
        try catching {
            let metadata = try healthKitMetadata(details, identifier: identifier)
            switch kind {
            case .glasses:
                return try HKGlassesPrescription(
                    rightEyeSpecification: right.map { try Self.glasses($0, .right) }, leftEyeSpecification: left.map { try Self.glasses($0, .left) },
                    dateIssued: issued, expirationDate: expires, device: nil, metadata: metadata
                )
            case .contacts(let brand):
                return try HKContactsPrescription(
                    rightEyeSpecification: right.map { try Self.contact($0) }, leftEyeSpecification: left.map { try Self.contact($0) },
                    brand: brand, dateIssued: issued, expirationDate: expires, device: nil, metadata: metadata
                )
            }
        }
    }

    private static func glasses(_ lens: [Field: Amount], _ eye: HKVisionEye) throws -> HKGlassesLensSpecification {
        guard let sphere = try lens[.sphere]?.healthKitQuantity() else { throw Unusable(description: "The lens has no sphere") }
        var prism: HKVisionPrism?
        if let amount = try lens[.prismAmount]?.healthKitQuantity(), let angle = try lens[.prismAngle]?.healthKitQuantity() {
            prism = HKVisionPrism(amount: amount, angle: angle, eye: eye)
        }
        return try HKGlassesLensSpecification(
            sphere: sphere, cylinder: lens[.cylinder]?.healthKitQuantity(), axis: lens[.axis]?.healthKitQuantity(), addPower: lens[.add]?.healthKitQuantity(),
            vertexDistance: lens[.vertex]?.healthKitQuantity(), prism: prism,
            farPupillaryDistance: lens[.farPD]?.healthKitQuantity(), nearPupillaryDistance: lens[.nearPD]?.healthKitQuantity()
        )
    }

    private static func contact(_ lens: [Field: Amount]) throws -> HKContactsLensSpecification {
        guard let sphere = try lens[.sphere]?.healthKitQuantity() else { throw Unusable(description: "The lens has no sphere") }
        return try HKContactsLensSpecification(
            sphere: sphere, cylinder: lens[.cylinder]?.healthKitQuantity(), axis: lens[.axis]?.healthKitQuantity(), addPower: lens[.add]?.healthKitQuantity(),
            baseCurve: lens[.baseCurve]?.healthKitQuantity(), diameter: lens[.diameter]?.healthKitQuantity()
        )
    }
}

extension PlannedWorkout {
    func healthKitConfiguration() throws -> HKWorkoutConfiguration {
        try Self.configuration(activityType, details)
    }

    func healthKitEvents() throws -> [HKWorkoutEvent] {
        try events.map { event in
            guard let kind = HKWorkoutEventType(rawValue: event.kind) else { throw Unusable(description: "This version of iOS doesn't have workout event \(event.kind)") }
            return try catching {
                let metadata = try healthKitMetadata(event.details)
                return HKWorkoutEvent(type: kind, dateInterval: DateInterval(start: event.start, end: event.end), metadata: metadata.isEmpty ? nil : metadata)
            }
        }
    }

    func healthKitActivities() throws -> [HKWorkoutActivity] {
        try activities.map { activity in
            let configuration = try Self.configuration(activity.activityType, activity.details.isEmpty ? details : activity.details)
            return try catching {
                try HKWorkoutActivity(workoutConfiguration: configuration, start: activity.start, end: activity.end, metadata: healthKitMetadata(activity.details))
            }
        }
    }

    func healthKitDetails() throws -> [String: Any] {
        try catching { try healthKitMetadata(details, identifier: identifier) }
    }

    private static func configuration(_ activityType: Int, _ details: [String: DetailValue]) throws -> HKWorkoutConfiguration {
        guard let type = HKWorkoutActivityType(rawValue: UInt(activityType)) else { throw Unusable(description: "This version of iOS doesn't have workout type \(activityType)") }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = type
        if case .boolean(let isIndoor)? = details[HKMetadataKeyIndoorWorkout] {
            configuration.locationType = isIndoor ? .indoor : .outdoor
        }
        return configuration
    }
}

extension PlannedRoute {
    func healthKitDetails() throws -> [String: Any] {
        try catching { try healthKitMetadata(details, identifier: identifier) }
    }
}

extension RoutePoint {
    /// A negative accuracy tells Core Location that a value isn't known.
    var location: CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), altitude: altitude ?? 0,
            horizontalAccuracy: horizontalAccuracy ?? 0, verticalAccuracy: altitude == nil ? -1 : verticalAccuracy ?? 0,
            course: course ?? -1, speed: speed ?? -1, timestamp: time
        )
    }
}

/// Call it inside `catching`, because it reads units.
private func healthKitMetadata(_ details: [String: DetailValue], identifier: String) throws -> [String: Any] {
    var metadata = try healthKitMetadata(details)
    metadata[HKMetadataKeySyncIdentifier] = identifier
    metadata[HKMetadataKeySyncVersion] = PlannedRecord.syncVersion
    return metadata
}

private func healthKitMetadata(_ details: [String: DetailValue]) throws -> [String: Any] {
    try details.mapValues { value in
        switch value {
        case .quantity(let number, let unit): try HKQuantity(unit: healthKitUnit(unit), doubleValue: number)
        case .number(let number): NSNumber(value: number)
        case .integer(let number): NSNumber(value: number)
        case .boolean(let isTrue): NSNumber(value: isTrue)
        case .date(let date): date
        case .text(let text): text
        }
    }
}

extension Device {
    var healthKitDevice: HKDevice {
        HKDevice(
            name: name, manufacturer: manufacturer, model: model, hardwareVersion: hardware, firmwareVersion: firmware, softwareVersion: software,
            localIdentifier: nil, udiDeviceIdentifier: nil
        )
    }
}
