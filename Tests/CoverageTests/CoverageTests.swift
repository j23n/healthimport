import Coverage
import Testing

@Suite struct CoverageTests {
    @Test func everyTypeHasWhatItsKindNeeds() throws {
        let coverage = try Coverage.bundled()
        #expect(coverage.types.count > 190)
        for (name, type) in coverage.types {
            switch type.kind {
            case .quantity: #expect(type.unit?.isEmpty == false, "\(name) has no unit")
            case .category: #expect(type.values?.isEmpty == false, "\(name) has no values")
            case .correlation: #expect(name.hasPrefix("HKCorrelationTypeIdentifier"))
            }
        }
    }

    @Test func valuesHaveHealthKitsNumbers() throws {
        let coverage = try Coverage.bundled()
        let sleep = coverage.types["HKCategoryTypeIdentifierSleepAnalysis"]?.values
        #expect(sleep?["HKCategoryValueSleepAnalysisAsleepREM"] == 5)
        #expect(coverage.workoutTypes["HKWorkoutActivityTypeRunning"] == 37)
        #expect(coverage.workoutEvents["HKWorkoutEventTypeSegment"] == 7)
    }

    @Test func appleOwnTypesAreNotWritable() throws {
        let types = try Coverage.bundled().types
        #expect(types["HKQuantityTypeIdentifierAppleSleepingWristTemperature"]?.write == .no)
        #expect(types["HKQuantityTypeIdentifierStepCount"]?.write == .yes)
    }
}
