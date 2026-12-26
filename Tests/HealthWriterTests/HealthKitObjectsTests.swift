import Coverage
import Foundation
import HealthExport
import HealthKit
import ImportPlan
import TestExports
import Testing
@testable import HealthWriter

/// Making HealthKit's records works without a Health store, so a Mac can test it.
@Suite struct HealthKitObjectsTests {
    private func record(_ type: String, _ value: PlannedRecord.Value, details: [String: DetailValue] = [:], device: Device? = nil) -> PlannedRecord {
        let start = Date(timeIntervalSince1970: 1_767_268_800)
        return PlannedRecord(type: type, value: value, start: start, end: start, identifier: "abc", device: device, details: details)
    }

    @Test func everyWritableQuantityTakesItsUnit() throws {
        for (name, type) in try Coverage.bundled().types where type.write == .yes && type.kind == .quantity && sampleType(name) != nil {
            let unit = try #require(type.unit)
            // HealthKit wants to know what insulin was for, and Health always says it.
            let details: [String: DetailValue] = name == "HKQuantityTypeIdentifierInsulinDelivery" ? [HKMetadataKeyInsulinDeliveryReason: .integer(1)] : [:]
            #expect(throws: Never.self, "\(name)") {
                let sample = try #require(try record(name, .quantity(0.5, unit: unit), details: details).healthKitSample() as? HKQuantitySample)
                #expect(sample.quantity.doubleValue(for: HKUnit(from: unit)) == 0.5)
            }
        }
    }

    @Test func keepsTheDeviceAndTheDetails() throws {
        let details: [String: DetailValue] = [
            "HKWeatherTemperature": .quantity(50, unit: "degF"), "HKIndoorWorkout": .boolean(true), OriginKey.source: .text("Watch"),
            "HKDateOfEarliestDataUsedForEstimate": .date(Date(timeIntervalSince1970: 10)),
        ]
        let device = Device("<<HKDevice: 0x1>, name:Apple Watch, model:Watch, hardware:Watch6,2>")
        let sample = try record("HKQuantityTypeIdentifierVO2Max", .quantity(44, unit: "mL/min·kg"), details: details, device: device).healthKitSample()
        #expect(sample.metadata?[HKMetadataKeyWeatherTemperature] as? HKQuantity == HKQuantity(unit: .degreeFahrenheit(), doubleValue: 50))
        #expect(sample.metadata?[HKMetadataKeyIndoorWorkout] as? Bool == true)
        #expect(sample.metadata?[OriginKey.source] as? String == "Watch")
        #expect(sample.metadata?[HKMetadataKeySyncIdentifier] as? String == "abc")
        #expect(sample.metadata?[HKMetadataKeySyncVersion] as? Int == 1)
        #expect(sample.device?.hardwareVersion == "Watch6,2")
    }

    @Test(arguments: ["furlongs", "kg", ""])
    func aWrongUnitIsAnErrorAndNoCrash(unit: String) {
        #expect(throws: Unusable.self) { try record("HKQuantityTypeIdentifierStepCount", .quantity(1, unit: unit)).healthKitSample() }
    }

    @Test func aSoundLevelWithoutLengthGetsTheShortestOne() throws {
        let planned = record("HKQuantityTypeIdentifierHeadphoneAudioExposure", .quantity(60, unit: "dBASPL"))
        let sample = try planned.healthKitSample()
        #expect(sample.startDate == planned.start)
        #expect(sample.endDate > planned.start && sample.endDate.timeIntervalSince(planned.start) < 1)
        #expect(try record("HKQuantityTypeIdentifierStepCount", .quantity(1, unit: "count")).healthKitSample().endDate == planned.start)
    }

    @Test func aTypeThisSystemDoesNotHaveIsAnError() {
        #expect(throws: Unusable.self) { try record("HKQuantityTypeIdentifierMadeUp", .quantity(1, unit: "count")).healthKitSample() }
    }

    @Test func bloodPressureBecomesOneGroup() throws {
        let parts = [record("HKQuantityTypeIdentifierBloodPressureSystolic", .quantity(118, unit: "mmHg")), record("HKQuantityTypeIdentifierBloodPressureDiastolic", .quantity(76, unit: "mmHg"))]
        let group = PlannedGroup(type: "HKCorrelationTypeIdentifierBloodPressure", start: parts[0].start, end: parts[0].end, identifier: "group", device: nil, details: [:], parts: parts)
        #expect(try group.healthKitCorrelation().objects.count == 2)
    }
}
