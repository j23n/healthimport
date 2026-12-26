import Foundation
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

    /// All entries of the export, with those that hold no data. For one month too, because an import reads all of them.
    public internal(set) var entries = 0
    /// Workouts with a route.
    public private(set) var routes = 0
    /// The years the records start in.
    public private(set) var years: ClosedRange<Int>?
    /// When the records of the types whose devices overlap start, to find them in Health again.
    public private(set) var starts: ClosedRange<Date>?

    init() {}

    /// Reads the export once more, without keeping the months apart.
    public init(_ plan: ImportPlan) throws {
        self = try Overview(plan).everything
    }

    mutating func add(_ element: Element, _ decision: ImportPlan.Decision, _ plan: ImportPlan) {
        entries += 1
        if let year = element["startDate"]?.prefix(4), let year = Int(year) {
            years = min(years?.lowerBound ?? year, year)...max(years?.upperBound ?? year, year)
        }
        let isTyped = element.name == "Record" || element.name == "Correlation"
        let name = isTyped ? element["type"] ?? "" : element.name
        guard element.name != "ExportDate" else { return }
        let addsUp = !plan.sources(of: name).isEmpty
        var count = types[name] ?? Count()
        count.found += 1
        if addsUp, let unit = element["unit"], let value = element["value"].flatMap(Double.init) {
            count.total[unit, default: 0] += value
            if let span = ImportPlan.span(element) { addStart(Date(timeIntervalSince1970: TimeInterval(span.lowerBound))) }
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
                // The rest of a shortened record starts later than its entry.
                addStart(record.start)
            }
            if case .workout(let workout)? = items.first, workout.totals.contains(where: { total in
                workout.measurements.contains(.init(type: total.type, isSettled: true)) && !plan.hasRecords(of: total.type, from: workout.start, to: workout.end)
            }) {
                count.withoutRecords += 1
            }
            if case .workout(let workout)? = items.first, !workout.routes.isEmpty { routes += 1 }
            if case .record(let record)? = items.first, record.details[OriginKey.fullValue] != nil {
                count.trimmed += 1
            }
        }
        types[name] = count
    }

    private mutating func addStart(_ start: Date) {
        starts = min(starts?.lowerBound ?? start, start)...max(starts?.upperBound ?? start, start)
    }

    // MARK: For the review

    public struct Group: Sendable, Equatable, Identifiable {
        public let category: Category
        /// Entries that will be written, before the person leaves anything out.
        public let restored: Int
        public var id: Category { category }
    }

    /// The groups that have something to restore. The copies that an export makes of a food entry's parts don't count.
    public func groups(_ choices: ImportPlan.Choices) -> [Group] {
        var restored: [Category: Int] = [:]
        for (name, count) in types {
            restored[Category(type: name), default: 0] += count.restored - count.inGroups + (choices.keepsEveryDevice ? count.leftOut[Omission.overlapped.rawValue] ?? 0 : 0)
        }
        return Category.allCases.compactMap { category in
            restored[category].flatMap { $0 > 0 ? Group(category: category, restored: $0) : nil }
        }
    }

    /// The entries that will be written.
    public func restored(_ choices: ImportPlan.Choices) -> Int {
        groups(choices).filter { !choices.leftOut.contains($0.category) }.reduce(0) { $0 + $1.restored }
    }

    /// The types that will be written, to ask permission for.
    public func restoredTypes(_ choices: ImportPlan.Choices) -> Set<String> {
        var names = Set(types.filter { $0.value.restored > 0 && !choices.leftOut.contains(Category(type: $0.key)) }.keys)
        if routes > 0, names.contains(PlannedWorkout.typeName) { names.insert(PlannedRoute.typeName) }
        return names
    }

    /// The entries of a time that another device covers: those left out, and those that keep only the rest of their time.
    public var overlapped: Int {
        types.values.reduce(0) { $0 + $1.trimmed + ($1.leftOut[Omission.overlapped.rawValue] ?? 0) }
    }

    /// How many entries were left out for this reason, by type, the most first.
    public func leftOut(for reason: Omission) -> [(type: String, count: Int)] {
        types.compactMap { name, count in count.leftOut[reason.rawValue].map { (name, $0) } }.sorted { ($1.count, $0.type) < ($0.count, $1.type) }
    }
}
