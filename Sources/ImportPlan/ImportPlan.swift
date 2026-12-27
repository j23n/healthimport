import Coverage
import Foundation
import HealthExport

/// Decides what happens to each entry of an export. It doesn't touch HealthKit.
///
/// Making a plan reads the export once, to learn which times each device covers and which records are
/// parts of a group. `decisions` reads it again, so a large export never has to fit in memory.
public struct ImportPlan: Sendable {
    /// What the person decides before anything is written.
    public struct Choices: Codable, Sendable, Equatable {
        public var leftOut: Set<Category> = []
        /// Keeps every record where devices overlap, so totals can be too high.
        public var keepsEveryDevice = false
        /// Only what belongs to this month, or everything.
        public var month: Month?

        public init() {}
    }

    public enum Decision: Sendable, Equatable {
        /// More than one when another device covers a time in the middle.
        case restore([PlannedItem])
        /// A copy of a part of blood pressure or food. The part is restored with its group.
        case restoreInGroup
        case leaveOut(Omission)
    }

    public let export: HealthExport
    /// Change them only before an import starts, because its place counts on the same decisions.
    /// With another `keepsEveryDevice`, the same entry also becomes other records.
    public var choices = Choices()
    private let coverage: Coverage
    private var overlaps: [String: Overlaps] = [:]
    /// How often each part occurs in the groups that are restored. The export repeats these parts on their own.
    private var parts: [Fingerprint: Int] = [:]

    /// Calls `progress` with the part of the export that was read, from 0 to 1, about once for every percent.
    /// It can throw to stop the reading.
    public init(export: HealthExport, coverage: Coverage, progress: (Double) throws -> Void = { _ in }) throws {
        self.export = export
        self.coverage = coverage
        var overlaps: [String: Overlaps] = [:]
        var parts: [Fingerprint: Int] = [:]
        var items = try export.items()
        var steps = PercentSteps()
        while let element = try items.next() {
            if let fraction = steps.next(items.fraction) { try progress(fraction) }
            if element.name == "Correlation" {
                // The parts of a group that can't be restored stand for themselves.
                guard case .restore = Self.decideGroup(element, coverage) else { continue }
                for part in element.children where part.name == "Record" {
                    parts[Fingerprint(part), default: 0] += 1
                }
            } else if element.name == "Record", let type = element["type"], coverage.types[type]?.overlaps == true,
                      !Self.isEntered(element), let span = Self.span(element) {
                overlaps[type, default: Overlaps()].add(Source(element), span)
            }
        }
        self.parts = parts
        self.overlaps = overlaps.mapValues { type in
            var type = type
            type.settle()
            return type
        }
    }

    /// The sources of a type whose devices overlap, in the order in which they win.
    public func sources(of type: String) -> [Source] {
        overlaps[type]?.order ?? []
    }

    /// Whether the export has any record of this type in this time. Only for types whose devices overlap.
    public func hasRecords(of type: String, from start: Date, to end: Date) -> Bool {
        overlaps[type]?.touches(Int(start.timeIntervalSince1970)..<Int(end.timeIntervalSince1970)) ?? false
    }

    /// Each entry with its decision, in the order of the export.
    public func decisions() throws -> Decisions {
        Decisions(plan: self, items: try export.items(), partsLeft: parts)
    }

    public struct Decisions {
        fileprivate let plan: ImportPlan
        fileprivate var items: ItemReader
        fileprivate var partsLeft: [Fingerprint: Int]

        /// How much of the export was read, from 0 to 1.
        public var fraction: Double { items.fraction }

        public mutating func next() throws -> (entry: Element, decision: Decision)? {
            guard let element = try items.next() else { return nil }
            if element.name == "Record", !partsLeft.isEmpty {
                let fingerprint = Fingerprint(element)
                if let left = partsLeft[fingerprint] {
                    partsLeft[fingerprint] = left > 1 ? left - 1 : nil
                    return (element, .restoreInGroup)
                }
            }
            return (element, plan.decide(element))
        }
    }

    // MARK: Decisions

    fileprivate func decide(_ element: Element) -> Decision {
        if let month = choices.month, Month(element) != month { return .leaveOut(.notChosen) }
        let decision = decideFreely(element)
        if !choices.leftOut.isEmpty, case .restore = decision, choices.leftOut.contains(Category(type: element.typeName)) { return .leaveOut(.notChosen) }
        return decision
    }

    private func decideFreely(_ element: Element) -> Decision {
        switch element.name {
        case "Record":
            return decideRecord(element)
        case "Correlation":
            return Self.decideGroup(element, coverage)
        case "Workout":
            guard let kind = element["workoutActivityType"].flatMap({ coverage.workoutTypes[$0] }) else { return .leaveOut(.unknownType) }
            guard var workout = Self.workout(element, activityType: kind, coverage) else { return .leaveOut(.unreadable) }
            if choices.keepsEveryDevice {
                workout.measurements = Set(workout.measurements.map { .init(type: $0.type, isSettled: false) })
            }
            return .restore([.workout(workout)])
        case PlannedHearingTest.typeName:
            return Self.hearingTest(element, coverage).map { .restore([.hearingTest($0)]) } ?? .leaveOut(.unreadable)
        case PlannedPrescription.typeName:
            return Self.prescription(element, coverage).map { .restore([.prescription($0)]) } ?? .leaveOut(.unreadable)
        case "ActivitySummary", "ClinicalRecord", "Me":
            return .leaveOut(.closedToApps)
        default:
            return .leaveOut(.unknownType)
        }
    }

    /// Why a type isn't restored, or nil.
    private static func omission(of type: Coverage.DataType?) -> Omission? {
        switch type?.write {
        case .yes: nil
        case .no: .closedToApps
        case .test: .untried
        case nil: .unknownType
        }
    }

    private func decideRecord(_ element: Element) -> Decision {
        let name = element["type"] ?? ""
        let type = coverage.types[name]
        if let omission = Self.omission(of: type) { return .leaveOut(omission) }
        guard let type, let record = Self.record(element, name, type, coverage), let span = Self.span(element) else { return .leaveOut(.unreadable) }
        guard !choices.keepsEveryDevice, let overlaps = overlaps[name], !Self.isEntered(element), case .quantity(let value, let unit) = record.value else {
            return .restore([.record(record)])
        }
        let kept = overlaps.uncovered(Source(element), span)
        if kept == [span] { return .restore([.record(record)]) }
        if kept.isEmpty { return .leaveOut(.overlapped) }
        return .restore(kept.map { part in
            var piece = record
            piece.start = Date(timeIntervalSince1970: TimeInterval(part.lowerBound))
            piece.end = Date(timeIntervalSince1970: TimeInterval(part.upperBound))
            piece.value = .quantity(value * Double(part.count) / Double(span.count), unit: unit)
            piece.identifier += "-\(part.lowerBound - span.lowerBound)"
            piece.details[OriginKey.fullValue] = .quantity(value, unit: unit)
            return .record(piece)
        })
    }

    private static func decideGroup(_ element: Element, _ coverage: Coverage) -> Decision {
        let name = element["type"] ?? ""
        if let omission = omission(of: coverage.types[name]) { return .leaveOut(omission) }
        guard let span = Self.span(element) else { return .leaveOut(.unreadable) }
        var parts: [PlannedRecord] = []
        for child in element.children where child.name == "Record" {
            let partName = child["type"] ?? ""
            let type = coverage.types[partName]
            if let omission = omission(of: type) { return .leaveOut(omission) }
            guard let type, let part = record(child, partName, type, coverage) else { return .leaveOut(.unreadable) }
            parts.append(part)
        }
        guard !parts.isEmpty else { return .leaveOut(.unreadable) }
        let fingerprint = Fingerprint(element, parts: element.children.filter { $0.name == "Record" }.map { Fingerprint($0) })
        return .restore([.group(PlannedGroup(
            type: name, start: Date(timeIntervalSince1970: TimeInterval(span.lowerBound)), end: Date(timeIntervalSince1970: TimeInterval(span.upperBound)),
            identifier: fingerprint.text, device: element["device"].map { Device($0) }, details: details(element, coverage), parts: parts
        ))])
    }

    // MARK: Values

    private static func record(_ element: Element, _ name: String, _ type: Coverage.DataType, _ coverage: Coverage) -> PlannedRecord? {
        guard let span = Self.span(element) else { return nil }
        let value: PlannedRecord.Value
        switch type.kind {
        case .quantity:
            guard let number = Self.number(element["value"]), let unit = element["unit"], !unit.isEmpty else { return nil }
            value = .quantity(number, unit: unit)
        case .category:
            // A type without values of its own can come without one.
            guard let number = type.values?[element["value"] ?? "HKCategoryValueNotApplicable"] else { return nil }
            value = .category(number)
        case .correlation:
            return nil
        }
        return PlannedRecord(
            type: name, value: value, start: Date(timeIntervalSince1970: TimeInterval(span.lowerBound)), end: Date(timeIntervalSince1970: TimeInterval(span.upperBound)),
            identifier: Fingerprint(element).text, device: element["device"].map { Device($0) }, details: details(element, coverage)
        )
    }

    /// The details HealthKit would accept, and where the entry comes from.
    static func details(_ element: Element, _ coverage: Coverage) -> [String: DetailValue] {
        var details = healthKitDetails(element, coverage)
        details[OriginKey.source] = element["sourceName"].map { .text($0) }
        details[OriginKey.sourceVersion] = element["sourceVersion"].map { .text($0) }
        details[OriginKey.creationDate] = Self.date(element["creationDate"]).map { .date($0) }
        return details
    }

    static func healthKitDetails(_ element: Element, _ coverage: Coverage) -> [String: DetailValue] {
        var details: [String: DetailValue] = [:]
        for (key, text) in element.metadata {
            // Apple's internal ones are closed to apps, and the importer sets its own sync identifier.
            if key.hasPrefix("_HK") || key.hasSuffix("SyncIdentifier") || key.hasSuffix("SyncVersion") { continue }
            // HealthKit refuses the whole record for a time zone it doesn't know.
            if key == "HKTimeZone", TimeZone(identifier: text) == nil { continue }
            details[key] = key.hasPrefix("HK") ? coverage.detail(key).flatMap { Self.detail($0, text) } : .text(text)
        }
        return details
    }

    private static func detail(_ detail: Coverage.Detail, _ text: String) -> DetailValue? {
        switch detail.kind {
        case .quantity:
            let parts = text.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let value = number(String(parts[0])) else { return nil }
            return .quantity(value, unit: String(parts[1]))
        case .number: return number(text).map { .number($0) }
        case .boolean: return text == "1" ? .boolean(true) : text == "0" ? .boolean(false) : nil
        case .choice: return Int(text).flatMap { detail.values?.contains($0) == true ? .integer($0) : nil }
        case .date: return date(text).map { .date($0) }
        case .string: return .text(text)
        }
    }

    static func number(_ text: String?) -> Double? {
        text.flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil }
    }

    static func date(_ text: String?) -> Date? {
        text.flatMap(Timestamp.record).map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }

    /// In seconds since 1970. Nil when a date is missing or the entry ends before it starts.
    static func span(_ element: Element) -> Range<Int>? {
        guard let start = element["startDate"].flatMap(Timestamp.record), let end = element["endDate"].flatMap(Timestamp.record), start <= end else { return nil }
        return start..<end
    }

    /// Typed in by hand, which Health always counts.
    private static func isEntered(_ element: Element) -> Bool {
        element.children.contains { $0["key"]?.hasSuffix("WasUserEntered") == true && $0["value"] == "1" }
    }
}

extension Element {
    /// The name under which the entry counts: Apple's identifier for a record or a group, and the element's name for the rest.
    var typeName: String { name == "Record" || name == "Correlation" ? self["type"] ?? "" : name }
}

/// Lets a progress through only when it reaches another percent.
struct PercentSteps {
    private var last = -1

    mutating func next(_ fraction: Double) -> Double? {
        let percent = Int(fraction * 100)
        guard percent != last else { return nil }
        last = percent
        return fraction
    }
}
