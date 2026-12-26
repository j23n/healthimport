import Foundation

/// The groups in which the person sees their data, in the order of the review screen.
public enum Category: String, Codable, Sendable, CaseIterable {
    case activity, heart, workouts, movement, sleep, nutrition, body, breathing, hearing, cycle, symptoms, other

    public var name: String {
        switch self {
        case .activity: "Activity"
        case .heart: "Heart"
        case .workouts: "Workouts"
        case .movement: "Walking, running and sports"
        case .sleep: "Sleep"
        case .nutrition: "Nutrition"
        case .body: "Body measurements"
        case .breathing: "Breathing"
        case .hearing: "Hearing"
        case .cycle: "Cycle and pregnancy"
        case .symptoms: "Symptoms"
        case .other: "Other"
        }
    }

    /// The group of a type, by Apple's identifier or by the element's name for entries without one.
    public init(type: String) {
        let name = TypeName.short(type)
        self = if let known = Self.groups[name] {
            known
        } else if name.hasPrefix("Dietary") {
            .nutrition
        } else if name.hasPrefix("Distance") {
            .activity
        } else if ["Walking", "Running", "Cycling", "Rowing", "Paddle", "Stair", "CrossCountry", "Underwater", "Water"].contains(where: name.hasPrefix) {
            .movement
        } else if name.contains("HeartRate") || name.contains("Heartbeat") || name.contains("HeartRhythm") {
            .heart
        } else {
            .other
        }
    }

    private static let groups: [String: Category] = {
        let names: [(Category, String)] = [
            (.activity, "StepCount ActiveEnergyBurned BasalEnergyBurned FlightsClimbed PushCount SwimmingStrokeCount PhysicalEffort AppleExerciseTime AppleMoveTime AppleStandTime AppleStandHour ActivitySummary NikeFuel TimeInDaylight"),
            (.heart, "BloodPressure BloodPressureSystolic BloodPressureDiastolic AtrialFibrillationBurden HypertensionEvent LowCardioFitnessEvent VO2Max PeripheralPerfusionIndex"),
            (.workouts, "Workout WorkoutRoute WorkoutEffortScore EstimatedWorkoutEffortScore"),
            (.movement, "AppleWalkingSteadiness AppleWalkingSteadinessEvent SixMinuteWalkTestDistance NumberOfTimesFallen"),
            (.sleep, "SleepAnalysis SleepApneaEvent AppleSleepingBreathingDisturbances AppleSleepingWristTemperature SleepDurationGoal"),
            (.nutrition, "Food NumberOfAlcoholicBeverages BloodAlcoholContent"),
            (.body, "BodyMass BodyMassIndex BodyFatPercentage LeanBodyMass Height WaistCircumference HipCircumference BodyTemperature"),
            (.breathing, "OxygenSaturation RespiratoryRate ForcedExpiratoryVolume1 ForcedVitalCapacity PeakExpiratoryFlowRate InhalerUsage"),
            (.hearing, "EnvironmentalAudioExposure HeadphoneAudioExposure EnvironmentalSoundReduction AudioExposureEvent EnvironmentalAudioExposureEvent HeadphoneAudioExposureEvent Audiogram"),
            (.cycle, "MenstrualFlow IntermenstrualBleeding CervicalMucusQuality OvulationTestResult BasalBodyTemperature Contraceptive Lactation Pregnancy PregnancyTestResult ProgesteroneTestResult SexualActivity MenopausalState BleedingAfterMenopause BleedingAfterPregnancy BleedingDuringPregnancy InfrequentMenstrualCycles IrregularMenstrualCycles PersistentIntermenstrualBleeding ProlongedMenstrualPeriods"),
            (.symptoms, "AbdominalCramps Acne AppetiteChanges BladderIncontinence Bloating BreastPain ChestTightnessOrPain Chills Constipation Coughing Diarrhea Dizziness DrySkin Fainting Fatigue Fever GeneralizedBodyAche HairLoss Headache Heartburn HotFlashes LossOfSmell LossOfTaste LowerBackPain MemoryLapse MoodChanges Nausea NightSweats PelvicPain RunnyNose ShortnessOfBreath SinusCongestion SleepChanges SoreThroat VaginalDryness Vomiting Wheezing RapidPoundingOrFlutteringHeartbeat SkippedHeartbeat"),
            (.other, "BloodGlucose InsulinDelivery ElectrodermalActivity HandwashingEvent ToothbrushingEvent MindfulSession UVExposure VisionPrescription ClinicalRecord Me"),
        ]
        return Dictionary(names.flatMap { group, names in names.split(separator: " ").map { (String($0), group) } }, uniquingKeysWith: { first, _ in first })
    }()
}

/// What the person reads for one of Apple's identifiers.
public enum TypeName {
    /// Without the part that all identifiers share, such as `StepCount`.
    static func short(_ type: String) -> String {
        for prefix in ["HKQuantityTypeIdentifier", "HKCategoryTypeIdentifier", "HKCorrelationTypeIdentifier", "HKDataType"] where type.hasPrefix(prefix) {
            return String(type.dropFirst(prefix.count))
        }
        return type
    }

    public static func readable(_ type: String) -> String {
        var name = short(type)
        if let known = known[name] { return known }
        for prefix in ["Dietary", "Apple"] where name.hasPrefix(prefix) && name.count > prefix.count {
            name.removeFirst(prefix.count)
        }
        if name.hasSuffix("Event") { name.removeLast("Event".count) }
        var words: [String] = []
        var last: Character = " "
        for character in name {
            if character.isUppercase, !last.isUppercase || words.isEmpty {
                words.append(String(character))
            } else if words.isEmpty {
                words.append(String(character))
            } else {
                words[words.count - 1].append(character)
            }
            last = character
        }
        // "Vitamin B12" keeps its capital.
        return words.enumerated().map { $0 == 0 || $1.count == 1 || $1.contains(where: \.isNumber) ? $1 : $1.lowercased() }.joined(separator: " ")
    }

    private static let known = [
        "StepCount": "Steps", "ActiveEnergyBurned": "Active energy", "BasalEnergyBurned": "Resting energy", "PushCount": "Wheelchair pushes",
        "SwimmingStrokeCount": "Swimming strokes", "AppleExerciseTime": "Exercise minutes", "AppleMoveTime": "Move minutes", "AppleStandTime": "Stand minutes",
        "AppleStandHour": "Stand hours", "ActivitySummary": "Activity rings", "BodyMass": "Weight", "OxygenSaturation": "Blood oxygen",
        "VO2Max": "Cardio fitness (VO2 max)", "LowCardioFitnessEvent": "Low cardio fitness alerts", "HeartRateVariabilitySDNN": "Heart rate variability",
        "HeartRateVariabilityRMSSD": "Heart rate variability (RMSSD)", "HeartRateRecoveryOneMinute": "Heart rate recovery", "SleepAnalysis": "Sleep",
        "DietaryEnergyConsumed": "Dietary energy", "DietaryFatTotal": "Total fat", "DietaryFatSaturated": "Saturated fat",
        "DietaryFatMonounsaturated": "Monounsaturated fat", "DietaryFatPolyunsaturated": "Polyunsaturated fat", "MindfulSession": "Mindful minutes",
        "DistanceWalkingRunning": "Walking and running distance", "DistanceCycling": "Cycling distance", "DistanceSwimming": "Swimming distance",
        "DistanceWheelchair": "Wheelchair distance", "DistanceRowing": "Rowing distance", "DistancePaddleSports": "Paddle sports distance",
        "DistanceSkatingSports": "Skating distance", "DistanceCrossCountrySkiing": "Cross-country skiing distance",
        "DistanceDownhillSnowSports": "Downhill snow sports distance", "UVExposure": "UV exposure", "ForcedExpiratoryVolume1": "Forced expiratory volume",
        "Workout": "Workouts", "WorkoutRoute": "Workout routes", "Audiogram": "Hearing tests", "VisionPrescription": "Glasses prescriptions",
        "ClinicalRecord": "Clinical records", "Me": "Birth date, sex, blood type and skin type", "Food": "Food entries",
    ]
}
