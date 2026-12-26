import HealthExport

/// Holds the overlap rule against Apple's own numbers.
///
/// An export has Health's active energy for each day (the Move ring), which Apple has settled across
/// devices already. The plan's records have to add up to about the same. Records count for the day they
/// start on, so a workout around midnight makes two days differ a little.
public struct OverlapCheck: Sendable, Equatable {
    public struct Agreement: Sendable, Equatable {
        /// The parts of the days, from 0 to 1, whose total is at most this far from Apple's.
        public var within2Percent = 0.0
        public var within5Percent = 0.0
        public var within10Percent = 0.0
        /// How far the middle day and all days together are from Apple's total: 0.1 is 10% more.
        public var median = 0.0
        public var overall = 0.0
    }

    public private(set) var days = 0
    /// Every record of the export added up, as if nothing overlapped.
    public private(set) var everything = Agreement()
    /// What the plan restores.
    public private(set) var restored = Agreement()

    private static let type = "HKQuantityTypeIdentifierActiveEnergyBurned"
    /// Below this, a few calories are many percent.
    private static let smallestDay = 50.0

    /// Reads the export once more, and calls `progress` as `ImportPlan` does.
    public init(_ plan: ImportPlan, progress: (Double) -> Void = { _ in }) throws {
        var apple: [String: Double] = [:], everything: [String: Double] = [:], restored: [String: Double] = [:]
        var decisions = try plan.decisions()
        var steps = PercentSteps()
        while let (entry, decision) = try decisions.next() {
            if let fraction = steps.next(decisions.fraction) { progress(fraction) }
            if entry.name == "ActivitySummary" {
                if let day = entry["dateComponents"], let total = Self.kilocalories(entry["activeEnergyBurned"], entry["activeEnergyBurnedUnit"]) {
                    apple[day] = total
                }
            } else if entry["type"] == Self.type, let day = entry["startDate"]?.prefix(10), let value = Self.kilocalories(entry["value"], entry["unit"]) {
                everything[String(day), default: 0] += value
                guard case .restore(let items) = decision else { continue }
                for case .record(let record) in items {
                    guard case .quantity(let value, let unit) = record.value else { continue }
                    restored[String(day), default: 0] += Self.kilocalories(value, unit) ?? 0
                }
            }
        }
        // Days without any record were counted on a device whose records are gone.
        let compared = apple.filter { $0.value >= Self.smallestDay && everything[$0.key] != nil }
        days = compared.count
        self.everything = Self.agreement(everything, compared)
        self.restored = Self.agreement(restored, compared)
    }

    private static func agreement(_ totals: [String: Double], _ apple: [String: Double]) -> Agreement {
        guard !apple.isEmpty else { return Agreement() }
        let differences = apple.map { day, total in (totals[day] ?? 0) / total - 1 }.sorted()
        func part(_ limit: Double) -> Double { Double(differences.count { abs($0) <= limit }) / Double(differences.count) }
        return Agreement(
            within2Percent: part(0.02), within5Percent: part(0.05), within10Percent: part(0.1), median: differences[differences.count / 2],
            overall: apple.keys.reduce(0) { $0 + (totals[$1] ?? 0) } / apple.values.reduce(0, +) - 1
        )
    }

    private static func kilocalories(_ text: String?, _ unit: String?) -> Double? {
        text.flatMap(Double.init).flatMap { kilocalories($0, unit ?? "") }
    }

    private static func kilocalories(_ value: Double, _ unit: String) -> Double? {
        switch unit {
        case "kcal", "Cal": value
        case "kJ": value / 4.184
        default: nil
        }
    }
}
