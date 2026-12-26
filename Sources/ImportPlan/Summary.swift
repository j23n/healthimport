import HealthExport

/// What a plan comes to, by type: what the review screen shows before anything is written.
public struct Summary: Codable, Sendable, Equatable {
    public struct Count: Codable, Sendable, Equatable {
        public var found = 0
        /// Entries of the export, however many pieces they become.
        public var restored = 0
        /// Restored without the time another device covers.
        public var trimmed = 0
        /// Restored with the blood pressure or food entry they are a part of.
        public var inGroups = 0
        /// Workouts with a distance or energy that no record of the export explains, so it only stays as a note.
        public var withoutRecords = 0
        public var leftOut: [String: Int] = [:]
        /// For types whose devices overlap: the sum of all records, and of what's restored, by unit.
        public var total: [String: Double] = [:]
        public var restoredTotal: [String: Double] = [:]
    }

    /// By Apple's identifier, or by the element's name for entries without one.
    public private(set) var types: [String: Count] = [:]

    /// Reads the export once more, and calls `progress` as `ImportPlan` does.
    public init(_ plan: ImportPlan, progress: (Double) -> Void = { _ in }) throws {
        var types: [String: Count] = [:]
        var decisions = try plan.decisions()
        var steps = PercentSteps()
        while let (element, decision) = try decisions.next() {
            if let fraction = steps.next(decisions.fraction) { progress(fraction) }
            let isTyped = element.name == "Record" || element.name == "Correlation"
            let name = isTyped ? element["type"] ?? "" : element.name
            guard element.name != "ExportDate" else { continue }
            let addsUp = !plan.sources(of: name).isEmpty
            var count = types[name] ?? Count()
            count.found += 1
            if addsUp, let unit = element["unit"], let value = element["value"].flatMap(Double.init) {
                count.total[unit, default: 0] += value
            }
            switch decision {
            case .restoreInGroup:
                count.restored += 1
                count.inGroups += 1
            case .leaveOut(let reason):
                count.leftOut[reason.rawValue, default: 0] += 1
            case .restore(let items):
                count.restored += 1
                for case .record(let record) in items {
                    guard addsUp, case .quantity(let value, let unit) = record.value else { continue }
                    count.restoredTotal[unit, default: 0] += value
                }
                if case .workout(let workout)? = items.first, workout.totals.contains(where: { total in
                    workout.measurements.contains(.init(type: total.type, isSettled: true)) && !plan.hasRecords(of: total.type, from: workout.start, to: workout.end)
                }) {
                    count.withoutRecords += 1
                }
                if case .record(let record)? = items.first, record.details[OriginKey.fullValue] != nil {
                    count.trimmed += 1
                }
            }
            types[name] = count
        }
        self.types = types
    }
}
