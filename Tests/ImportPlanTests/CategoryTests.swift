import Coverage
import ImportPlan
import Testing

@Suite struct CategoryTests {
    @Test func everyTypeHasAGroup() throws {
        let others = try Coverage.bundled().types.keys.filter { Category(type: $0) == .other }.map(TypeName.readable).sorted()
        #expect(others == [
            "Blood glucose", "Electrodermal activity", "Handwashing", "Insulin delivery", "Mindful minutes", "Toothbrushing", "UV exposure",
        ])
    }

    @Test(arguments: [
        ("HKQuantityTypeIdentifierDietaryVitaminB12", "Vitamin B12"), ("HKQuantityTypeIdentifierStepCount", "Steps"),
        ("HKQuantityTypeIdentifierDietaryVitaminC", "Vitamin C"), ("HKQuantityTypeIdentifierBodyFatPercentage", "Body fat percentage"),
        ("HKCategoryTypeIdentifierHighHeartRateEvent", "High heart rate"), ("HKQuantityTypeIdentifierAppleSleepingWristTemperature", "Sleeping wrist temperature"),
        ("HKQuantityTypeIdentifierSomethingNew", "Something new"), ("Workout", "Workouts"),
    ])
    func namesAreReadable(type: String, name: String) {
        #expect(TypeName.readable(type) == name)
    }
}
