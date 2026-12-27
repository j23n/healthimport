import ImportPlan
import ImportRun
import SwiftUI

struct FinishedView: View {
    @Environment(ImportModel.self) private var model

    var body: some View {
        NavigationStack {
            List {
                if let progress = model.session?.progress {
                    if model.session?.choices.month != nil {
                        Section {
                            Text("Look at this month in Health. To import the rest, choose the same export again. This month isn't doubled.")
                        }
                    }
                    Section {
                        CountRow(name: "Written", count: progress.saved)
                        if progress.routesSaved > 0 { CountRow(name: "Workout routes", count: progress.routesSaved) }
                        if progress.alreadyThere > 0 { CountRow(name: "Already in Health, skipped", count: progress.alreadyThere) }
                        if progress.notAllowed > 0 { CountRow(name: "Not allowed by you", count: progress.notAllowed) }
                        if progress.routesLost > 0 { CountRow(name: "Workout routes left out", count: progress.routesLost, note: "The file is missing or damaged, or Health refused it") }
                        CountRow(name: "Set aside", count: progress.refused)
                    } footer: {
                        Text("In Health, these records show this app as their source. The original source is in each record's details.")
                    }
                    if !model.comparisons.isEmpty { comparisons }
                    if !progress.setAside.isEmpty { setAside(progress.setAside) }
                }
            }
            // "September 2026 is back" doesn't fit as a large title.
            .fittingTitle(model.session?.choices.month.map { "\($0.name) is back" } ?? "Your data is back", isLong: model.session?.choices.month != nil)
            .task { await model.compare() }
            .safeAreaInset(edge: .bottom) {
                ActionBar {
                    MainButton("Done") { model.close() }
                    RemoveButton()
                }
            }
        }
    }

    private var comparisons: some View {
        Section {
            ForEach(model.comparisons) { comparison in
                LabeledContent {
                    Text("\(comparison.inHealth, format: .number.precision(.fractionLength(0)))\(unit(comparison.unit))").monospacedDigit()
                } label: {
                    Text(TypeName.readable(comparison.type))
                    Text("Planned: \(comparison.planned, format: .number.precision(.fractionLength(0)))").monospacedDigit()
                    if !comparison.isClose { Label("Differs from the plan", systemImage: "exclamationmark.triangle") }
                }
            }
        } header: {
            Text("Read back from Health")
        }
    }

    private func unit(_ unit: String) -> String { unit == "count" ? "" : " \(unit)" }

    private func setAside(_ records: [ImportProgress.SetAside]) -> some View {
        Section("Set aside") {
            // A long list says nothing new.
            ForEach(Array(records.prefix(50).enumerated()), id: \.offset) { _, record in
                VStack(alignment: .leading) {
                    Text("\(TypeName.readable(record.type)), \(record.start, format: .dateTime.day().month(.wide).year())")
                    Text(record.reason).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }
}
