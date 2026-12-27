import HealthExport

/// What a plan comes to, for the whole export and for each month, so the person can choose one.
public struct Overview: Sendable, Equatable {
    public private(set) var everything = Summary()
    private var byMonth: [Month: Summary] = [:]

    /// Reads the export once more, and calls `progress` as `ImportPlan` does, with what it has found so far.
    public init(_ plan: ImportPlan, progress: (Double, Summary) throws -> Void = { _, _ in }) throws {
        var decisions = try plan.decisions()
        var steps = PercentSteps()
        while let (element, decision) = try decisions.next() {
            if let fraction = steps.next(decisions.fraction) { try progress(fraction, everything) }
            everything.add(element, decision, plan)
            if let month = Month(element) { byMonth[month, default: Summary()].add(element, decision, plan) }
        }
    }

    /// The months that have something to restore, the newest first.
    public func months(_ choices: ImportPlan.Choices) -> [(month: Month, restored: Int)] {
        byMonth.map { ($0, $1.restored(choices)) }.filter { $0.1 > 0 }.sorted { $1.0 < $0.0 }
    }

    /// Everything when there is no month.
    public subscript(month: Month?) -> Summary {
        guard let month else { return everything }
        var summary = byMonth[month] ?? Summary()
        summary.entries = everything.entries
        return summary
    }
}
