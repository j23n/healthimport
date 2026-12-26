// Shows what the importer would do with an export, without Health and without writing anything.
//
//     swift run -c release import-plan [--json] export.zip

import Coverage
import Foundation
import HealthExport
import ImportPlan

let arguments = CommandLine.arguments.dropFirst()
guard let path = arguments.first(where: { !$0.hasPrefix("--") }) else {
    FileHandle.standardError.write(Data("Usage: import-plan [--json] export.zip\n".utf8))
    exit(2)
}

/// The export is read twice: once for what overlaps, and once for the decisions.
func showProgress(_ pass: Int) -> (Double) -> Void {
    { fraction in
        guard isatty(FileHandle.standardError.fileDescriptor) == 1 else { return }
        FileHandle.standardError.write(Data("\rReading the export, \(pass) of 2: \(Int(fraction * 100))% ".utf8))
        if fraction >= 1 { FileHandle.standardError.write(Data("\r\u{1b}[K".utf8)) }
    }
}

do {
    let export = try HealthExport(url: URL(fileURLWithPath: path))
    let plan = try ImportPlan(export: export, coverage: .bundled(), progress: showProgress(1))
    let summary = try Summary(plan, progress: showProgress(2))
    if arguments.contains("--json") {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        print(String(decoding: try encoder.encode(summary), as: UTF8.self))
    } else {
        print("What the importer would do. PRIVATE: this names the kinds of health data you have.\n")
        for (name, count) in summary.types.sorted(by: { ($1.value.found, $0.key) < ($0.value.found, $1.key) }) {
            print("\(name): \(count.found) found, \(count.restored) restored" + (count.trimmed > 0 ? ", \(count.trimmed) of them shortened" : ""))
            for (reason, number) in count.leftOut.sorted(by: { $0.key < $1.key }) {
                print("    \(number) left out: \(reason)")
            }
            for (unit, total) in count.total.sorted(by: { $0.key < $1.key }) {
                print("    \(Int(total.rounded())) \(unit) in the export, \(Int((count.restoredTotal[unit] ?? 0).rounded())) \(unit) restored")
            }
        }
    }
} catch {
    // Neither error text holds anything from the export.
    FileHandle.standardError.write(Data("The export could not be read: \(error is ExportError ? "\(error)" : "the file can't be opened")\n".utf8))
    exit(1)
}
