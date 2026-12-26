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
        case .other(let element, _): throw Unusable(description: "\(element.name) isn't written yet")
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
            let end = type.map { $0.isMinimumDurationRestricted ? max(end, start.addingTimeInterval($0.minimumAllowedDuration * 1.01)) : end } ?? end
            switch (value, type) {
            case (.quantity(let number, let unit), let type as HKQuantityType):
                return try HKQuantitySample(
                    type: type, quantity: HKQuantity(unit: healthKitUnit(unit), doubleValue: number), start: start, end: end,
                    device: device?.healthKitDevice, metadata: metadata
                )
            case (.category(let number), let type as HKCategoryType):
                return HKCategorySample(type: type, value: number, start: start, end: end, device: device?.healthKitDevice, metadata: metadata)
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

/// Call it inside `catching`, because it reads units.
private func healthKitMetadata(_ details: [String: DetailValue], identifier: String) throws -> [String: Any] {
    var metadata: [String: Any] = try details.mapValues { value in
        switch value {
        case .quantity(let number, let unit): try HKQuantity(unit: healthKitUnit(unit), doubleValue: number)
        case .number(let number): NSNumber(value: number)
        case .integer(let number): NSNumber(value: number)
        case .boolean(let isTrue): NSNumber(value: isTrue)
        case .date(let date): date
        case .text(let text): text
        }
    }
    metadata[HKMetadataKeySyncIdentifier] = identifier
    metadata[HKMetadataKeySyncVersion] = PlannedRecord.syncVersion
    return metadata
}

private extension Device {
    var healthKitDevice: HKDevice {
        HKDevice(
            name: name, manufacturer: manufacturer, model: model, hardwareVersion: hardware, firmwareVersion: firmware, softwareVersion: software,
            localIdentifier: nil, udiDeviceIdentifier: nil
        )
    }
}
