import ImportPlan
import SwiftUI

struct ReadingView: View {
    @Environment(ImportModel.self) private var model
    let reading: ImportModel.Reading

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ProgressRow(fraction: reading.fraction, text: Text(reading.name))
                } footer: {
                    Text("Nothing is being written to Health yet.")
                }
                if let found = reading.found, found.entries > 0 {
                    Section("Found so far") {
                        CountRow(name: "Entries", count: found.entries)
                        if let years = found.years {
                            LabeledContent("Years", value: years.count == 1 ? "\(years.lowerBound)" : "\(years.lowerBound) to \(years.upperBound)")
                        }
                        CountRow(name: "Kinds of data", count: found.types.count)
                    }
                }
            }
            .navigationTitle("Reading the export")
            .safeAreaInset(edge: .bottom) {
                ActionBar { QuietButton("Cancel") { model.startOver() } }
            }
        }
    }
}
