import Foundation
import HealthExport

/// Holds the overlap rule against Apple's own numbers.
///
/// An export has Health's active energy for each day (the Move ring), which Apple has settled across
/// devices already. The plan's records have to add up to about the same.
///
/// The two can also differ for reasons of their own. The export writes every time in the zone the phone was
/// in when it was made, while a ring's day is the one the person lived. So this also looks for the shift in
/// hours that fits each month best, and says what is left after it.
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

    /// The days that are more than 10% off after the shift, as parts of all days, from 0 to 1.
    public struct OffDays: Sendable, Equatable {
        /// The plan restores more than Apple counted, or less.
        public var more = 0.0
        public var less = 0.0
        /// Days with records from one source only, so the rule had nothing to decide.
        public var oneSource = 0.0
        /// Days on which the rule took something out, and days with several sources on which it didn't.
        public var ruleApplied = 0.0
        public var ruleIdle = 0.0
    }

    public private(set) var days = 0
    /// Every record of the export added up, as if nothing overlapped.
    public private(set) var everything = Agreement()
    /// What the plan restores.
    public private(set) var restored = Agreement()
    /// What the plan restores, with each month's days moved by the hours that fit it best.
    public private(set) var shifted = Agreement()
    /// The part of the months whose difference at least halves when their days move by an hour or more.
    public private(set) var movedMonths = 0.0
    public private(set) var offDays = OffDays()

    private static let type = "HKQuantityTypeIdentifierActiveEnergyBurned"
    /// Below this, a few calories are many percent.
    private static let smallestDay = 50.0
    private static let binsPerDay = 48
    /// With fewer days, a shift would fit by chance.
    private static let smallestMonth = 14

    /// Reads the export once more, and calls `progress` as `ImportPlan` does.
    public init(_ plan: ImportPlan, progress: (Double) throws -> Void = { _ in }) throws {
        // Days are counted from 1970, in the time zone of the export.
        var apple: [Int: Double] = [:], months: [Int: Substring] = [:]
        var everything = HalfHours(), restored = HalfHours()
        var sources: [Int: Set<Source>] = [:], ruled: Set<Int> = []
        var decisions = try plan.decisions()
        var steps = PercentSteps()
        while let (entry, decision) = try decisions.next() {
            if let fraction = steps.next(decisions.fraction) { try progress(fraction) }
            if entry.name == "ActivitySummary" {
                if let text = entry["dateComponents"], let day = Timestamp.record("\(text) 00:00:00 +0000"),
                   let total = Self.kilocalories(entry["activeEnergyBurned"], entry["activeEnergyBurnedUnit"]) {
                    apple[day / 86400] = total
                    months[day / 86400] = text.prefix(7)
                }
            } else if entry["type"] == Self.type, let text = entry["startDate"], let start = Timestamp.record(text),
                      let local = Timestamp.record(text.prefix(20) + "+0000"), let end = entry["endDate"].flatMap(Timestamp.record), end >= start,
                      let value = Self.kilocalories(entry["value"], entry["unit"]) {
                let zone = local - start
                everything.add(value, from: local, to: end + zone)
                sources[local / 86400, default: []].insert(Source(entry))
                switch decision {
                case .restore(let items):
                    for case .record(let record) in items {
                        guard case .quantity(let value, let unit) = record.value else { continue }
                        restored.add(
                            Self.kilocalories(value, unit) ?? 0, from: Int(record.start.timeIntervalSince1970) + zone, to: Int(record.end.timeIntervalSince1970) + zone
                        )
                        if record.details[OriginKey.fullValue] != nil { ruled.insert(local / 86400) }
                    }
                case .leaveOut, .restoreInGroup:
                    ruled.insert(local / 86400)
                }
            }
        }
        // Days without any record were counted on a device whose records are gone.
        let compared = apple.filter { $0.value >= Self.smallestDay && sources[$0.key] != nil }
        days = compared.count
        guard days > 0 else { return }
        self.everything = Self.agreement(compared) { everything.total($0) }
        self.restored = Self.agreement(compared) { restored.total($0) }

        var shifts: [Int: Int] = [:]
        let byMonth = Dictionary(grouping: compared.keys) { months[$0] ?? "" }.values.filter { $0.count >= Self.smallestMonth }
        var moved = 0
        for month in byMonth {
            func difference(_ shift: Int) -> Double { month.reduce(0) { $0 + abs(restored.total($1, shift: shift) - (compared[$1] ?? 0)) } }
            let unshifted = difference(0)
            // The smaller shift wins a tie.
            guard let best = (-28...28).map({ (shift: $0, difference: difference($0)) }).min(by: { ($0.difference, abs($0.shift)) < ($1.difference, abs($1.shift)) }),
                  abs(best.shift) >= 2, best.difference <= unshifted / 2 else { continue }
            moved += 1
            for day in month { shifts[day] = best.shift }
        }
        movedMonths = byMonth.isEmpty ? 0 : Double(moved) / Double(byMonth.count)
        shifted = Self.agreement(compared) { restored.total($0, shift: shifts[$0] ?? 0) }

        let one = 1 / Double(days)
        for (day, total) in compared {
            let difference = restored.total(day, shift: shifts[day] ?? 0) / total - 1
            guard abs(difference) > 0.1 else { continue }
            if difference > 0 { offDays.more += one } else { offDays.less += one }
            if ruled.contains(day) {
                offDays.ruleApplied += one
            } else if sources[day]?.count == 1 {
                offDays.oneSource += one
            } else {
                offDays.ruleIdle += one
            }
        }
    }

    /// Energy in half hours, so days can start at another time.
    private struct HalfHours {
        private var bins: [Int: Double] = [:]
        private static let seconds = 86400 / OverlapCheck.binsPerDay

        /// Spreads the value evenly over its time, as the overlap rule does.
        mutating func add(_ value: Double, from start: Int, to end: Int) {
            var from = start
            repeat {
                let bin = from / Self.seconds
                let until = min(end, (bin + 1) * Self.seconds)
                bins[bin, default: 0] += end > start ? value * Double(until - from) / Double(end - start) : value
                from = until
            } while from < end
        }

        /// A day's total, for a day that starts this many half hours after midnight.
        func total(_ day: Int, shift: Int = 0) -> Double {
            let first = day * OverlapCheck.binsPerDay + shift
            return (first..<first + OverlapCheck.binsPerDay).reduce(0) { $0 + (bins[$1] ?? 0) }
        }
    }

    private static func agreement(_ apple: [Int: Double], _ total: (Int) -> Double) -> Agreement {
        let totals = apple.keys.map { (ours: total($0), apple: apple[$0] ?? 0) }
        let differences = totals.map { $0.ours / $0.apple - 1 }.sorted()
        func part(_ limit: Double) -> Double { Double(differences.count { abs($0) <= limit }) / Double(differences.count) }
        return Agreement(
            within2Percent: part(0.02), within5Percent: part(0.05), within10Percent: part(0.1), median: differences[differences.count / 2],
            overall: totals.reduce(0) { $0 + $1.ours } / totals.reduce(0) { $0 + $1.apple } - 1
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
