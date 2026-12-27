// Shows what the importer would do with an export, without Health and without writing anything.
//
//     swift run -c release import-plan [--json | --day 2026-05-03 | --check-overlaps] export.zip

import Coverage
import Foundation
import HealthExport
import ImportPlan

func complain(_ text: String) {
    FileHandle.standardError.write(Data("\(text)\n".utf8))
}

/// The export is read twice: once for what overlaps, and once for the decisions.
func showProgress(_ pass: Int) -> (Double) -> Void {
    { fraction in
        guard isatty(FileHandle.standardError.fileDescriptor) == 1 else { return }
        FileHandle.standardError.write(Data("\rReading the export, \(pass) of 2: \(Int(fraction * 100))% ".utf8))
        if fraction >= 1 { FileHandle.standardError.write(Data("\r\u{1b}[K".utf8)) }
    }
}

func rounded(_ total: Double?, _ unit: String) -> String {
    "\(Int((total ?? 0).rounded())) \(unit)"
}

func show(_ summary: Summary) {
    print("What the importer would do. PRIVATE: this names the kinds of health data you have.\n")
    for (name, count) in summary.types.sorted(by: { ($1.value.found, $0.key) < ($0.value.found, $1.key) }) {
        var line = "\(name): \(count.found) found, \(count.restored) restored"
        if count.trimmed > 0 { line += ", \(count.trimmed) of them shortened" }
        if count.inGroups > 0 { line += ", \(count.inGroups) of them inside a food or blood pressure entry" }
        print(line)
        if count.withoutRecords > 0 {
            print("    \(count.withoutRecords) of them have a distance or energy without any record behind it, which is kept as a note")
        }
        for (reason, number) in count.leftOut.sorted(by: { $0.key < $1.key }) {
            print("    \(number) left out: \(reason)")
        }
        for (unit, total) in count.total.sorted(by: { $0.key < $1.key }) {
            print("    \(rounded(total, unit)) in the export, \(rounded(count.restoredTotal[unit], unit)) restored")
        }
    }
}

/// The totals of the types whose devices overlap, for the records that start on this day in this Mac's time zone.
func show(_ plan: ImportPlan, on day: DateInterval) throws {
    var all: [String: Double] = [:], restored: [String: Double] = [:]
    var decisions = try plan.decisions()
    while let (entry, decision) = try decisions.next() {
        guard let type = entry["type"], !plan.sources(of: type).isEmpty, let unit = entry["unit"], let value = entry["value"].flatMap(Double.init),
              let start = entry["startDate"].flatMap(Timestamp.record),
              start >= Int(day.start.timeIntervalSince1970), start < Int(day.end.timeIntervalSince1970) else { continue }
        let key = "\(type) in \(unit)"
        all[key, default: 0] += value
        guard case .restore(let items) = decision else { continue }
        for case .record(let record) in items {
            if case .quantity(let value, _) = record.value { restored[key, default: 0] += value }
        }
    }
    print("PRIVATE. Compare the last number with what Health shows for this day.\n")
    for (key, total) in all.sorted(by: { $0.key < $1.key }) {
        print("\(key): \(String(format: "%.1f", total)) in the export, \(String(format: "%.1f", restored[key] ?? 0)) restored")
    }
    if all.isEmpty { print("The export has no steps, distances or energy on this day.") }
}

/// Percentages only, so it can be shared.
func show(_ check: OverlapCheck) {
    guard check.days > 0 else { return print("The export has no days with both activity rings and active energy to compare.") }
    func percent(_ part: Double) -> String { "\(Int((part * 100).rounded()))%" }
    func difference(_ part: Double) -> String { String(format: "%+.1f%%", part * 100) }
    print("Active energy for each day, compared with the Move ring. Safe to share.\n")
    print("Days compared: \(check.days < 100 ? "fewer than 100" : check.days < 1000 ? "100+" : "1,000+")")
    for (title, agreement) in [("With the overlap rule", check.restored), ("With every record", check.everything), ("With the overlap rule, and each month moved to the hours that fit it best", check.shifted)] {
        print("\n\(title)")
        print("  Days within 2%, 5% and 10%: \(percent(agreement.within2Percent)), \(percent(agreement.within5Percent)), \(percent(agreement.within10Percent))")
        print("  Middle day: \(difference(agreement.median))")
        print("  All days together: \(difference(agreement.overall))")
    }
    let off = check.offDays
    print("  Months that fit much better when moved: \(percent(check.movedMonths))")
    print("\nDays still more than 10% off, of all days")
    print("  More than the ring: \(percent(off.more)), less: \(percent(off.less))")
    print("  One source only: \(percent(off.oneSource)), rule applied: \(percent(off.ruleApplied)), several sources without overlap: \(percent(off.ruleIdle))")
}

var arguments = Array(CommandLine.arguments.dropFirst())
let isJSON = arguments.contains("--json")
arguments.removeAll { $0 == "--json" }
let checksOverlaps = arguments.contains("--check-overlaps")
arguments.removeAll { $0 == "--check-overlaps" }
var day: DateInterval?
if let index = arguments.firstIndex(of: "--day"), index + 1 < arguments.count {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    day = formatter.date(from: arguments[index + 1]).flatMap { Calendar.current.dateInterval(of: .day, for: $0) }
    if day != nil { arguments.removeSubrange(index...(index + 1)) }
}
guard arguments.count == 1, let path = arguments.first, !path.hasPrefix("--") else {
    complain("Usage: import-plan [--json | --day 2026-05-03 | --check-overlaps] export.zip")
    exit(2)
}

do {
    let export = try HealthExport(url: URL(fileURLWithPath: path))
    let plan = try ImportPlan(export: export, coverage: .bundled(), progress: showProgress(1))
    if let day {
        try show(plan, on: day)
    } else if checksOverlaps {
        show(try OverlapCheck(plan, progress: showProgress(2)))
    } else {
        let showSecondPass = showProgress(2)
        let summary = try Overview(plan) { fraction, _ in showSecondPass(fraction) }.everything
        if isJSON {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            print(String(decoding: try encoder.encode(summary), as: UTF8.self))
        } else {
            show(summary)
        }
    }
} catch {
    // Neither error text holds anything from the export.
    complain("The export could not be read: \(error is ExportError ? "\(error)" : "the file can't be opened")")
    exit(1)
}
