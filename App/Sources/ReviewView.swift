import ImportPlan
// Objective-C has a Category too.
import enum ImportPlan.Category
import SwiftUI

struct ReviewView: View {
    @Environment(ImportModel.self) private var model

    var body: some View {
        NavigationStack {
            if let summary = model.summary {
                ReviewList(summary: summary)
            }
        }
    }
}

private struct ReviewList: View {
    @Environment(ImportModel.self) private var model
    let summary: Summary

    private var lost: Int { NotRestoredView.reasons.flatMap { summary.leftOut(for: $0.omission) }.reduce(0) { $0 + $1.count } }
    private var total: Int { summary.restored(model.choices) }

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                NavigationLink { DatesView() } label: {
                    LabeledContent("Dates", value: model.choices.month?.name ?? "All")
                }
            }
            Section {
                ForEach(summary.groups(model.choices)) { group in
                    Toggle(isOn: isIncluded(group.category)) {
                        Text(group.category.name)
                        Text(note(group)).monospacedDigit()
                    }
                }
            } header: {
                Text("Will be written to Health")
            }
            Section {
                if summary.overlapped > 0 {
                    NavigationLink { OverlapsView(summary: summary) } label: {
                        CountRow(name: "Same time on two devices", count: summary.overlapped)
                    }
                }
                if lost > 0 {
                    NavigationLink { NotRestoredView(summary: summary) } label: {
                        CountRow(name: "Can't be restored", count: lost)
                    }
                }
            } footer: {
                Text("What another app or device already has in Health is skipped.")
            }
        }
        .tint(Color("Button"))
        .fittingTitle("\(total.formatted()) records")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { model.startOver() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            ActionBar {
                if model.undecided.isEmpty {
                    MainButton("Continue") { model.confirm() }.disabled(total == 0 || model.isAsking)
                } else {
                    // Not an alert: iOS 26.5 opens an empty sheet that closes by itself, and an alert at that moment never shows.
                    Text("Health didn't ask about \(undecided). To allow it first, open Health, tap your picture, then Apps.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 4)
                        // At the largest sizes the note would leave no room for the list.
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    MainButton("Import Without It") { model.start() }.disabled(total == 0)
                }
            }
        }
    }

    private var undecided: String {
        let names = model.undecided
        return names.count > 3 ? "\(names.count) kinds of data" : names.map { $0.lowercased() }.formatted(.list(type: .and))
    }

    private func isIncluded(_ category: Category) -> Binding<Bool> {
        Binding {
            !model.choices.leftOut.contains(category)
        } set: { isIncluded in
            if isIncluded { model.choices.leftOut.remove(category) } else { model.choices.leftOut.insert(category) }
        }
    }

    private func note(_ group: Summary.Group) -> String {
        let count = group.restored.formatted()
        guard group.category == .workouts, summary.routes > 0 else { return count }
        return summary.routes == group.restored ? "\(count), all with a route" : "\(count), \(summary.routes.formatted()) of them with a route"
    }
}

/// All dates, or one month.
struct DatesView: View {
    @Environment(ImportModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let overview = model.overview {
            let months = overview.months(model.choices)
            List {
                Section {
                    row(nil, count: overview.everything.restored(model.choices))
                } footer: {
                    Text("Try one month first and look at it in Health. When you import all dates later, that month isn't doubled.")
                }
                ForEach(Set(months.map(\.month.year)).sorted(by: >), id: \.self) { year in
                    Section(String(year)) {
                        ForEach(months.filter { $0.month.year == year }, id: \.month) { row($0.month, count: $0.restored) }
                    }
                }
            }
            .navigationTitle("Dates")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func row(_ month: Month?, count: Int) -> some View {
        let isChosen = model.choices.month == month
        return Button {
            model.choices.month = month
            dismiss()
        } label: {
            HStack(spacing: 12) {
                CountRow(name: month?.name ?? "All dates", count: count)
                Image(systemName: "checkmark").foregroundStyle(Color.accentColor).opacity(isChosen ? 1 : 0).accessibilityHidden(true)
            }
        }
        .tint(.primary)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

struct OverlapsView: View {
    @Environment(ImportModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let summary: Summary

    var body: some View {
        @Bindable var model = model
        // Another choice would write the records of an earlier import again.
        let isFixed = model.session != nil
        List {
            Section {
                Picker("Which records to keep", selection: $model.choices.keepsEveryDevice) {
                    VStack(alignment: .leading) {
                        Text("Keep one device").fontWeight(.semibold)
                        Text("The Watch first, then the iPhone. Shortens or leaves out \(summary.overlapped.formatted()) records. Totals stay right.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .tag(false)
                    VStack(alignment: .leading) {
                        Text("Keep both").fontWeight(.semibold)
                        Text("Every record comes back, but daily totals may be too high.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .tag(true)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .disabled(isFixed)
            } header: {
                Text("Both counted the same walks. After the import both belong to this app, so Health would add them up.").textCase(nil)
            } footer: {
                if isFixed { Text("To change this, remove the earlier import first.") }
            }
            if let steps = summary.types["HKQuantityTypeIdentifierStepCount"], let all = steps.total["count"] {
                Section("Steps") {
                    CountRow(name: "In the export, all devices", count: Int(all))
                    CountRow(name: "In Health after the import", count: Int(model.choices.keepsEveryDevice ? all : steps.restoredTotal["count"] ?? 0))
                }
            }
        }
        .navigationTitle("Same time on two devices")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct NotRestoredView: View {
    /// In the order of the screen, with what the person needs to know.
    static let reasons: [(omission: Omission, title: String, note: String)] = [
        (.closedToApps, "Closed to every app", "Apple doesn't let any app write these. They stay in your export file. Enter your birth date, sex and blood type in Health yourself, under your picture."),
        (.notYet, "Not supported yet", "Health would take these, but this app can't write them yet."),
        (.untried, "Not supported yet", "Nobody has tried whether Health takes these."),
        (.unknownType, "Unknown", "This app doesn't know these kinds of data."),
        (.unreadable, "Unreadable", "Their value, unit or dates can't be read."),
    ]

    let summary: Summary

    var body: some View {
        List {
            ForEach(Self.reasons, id: \.omission) { reason in
                let types = summary.leftOut(for: reason.omission)
                if !types.isEmpty {
                    Section {
                        ForEach(types, id: \.type) { CountRow(name: TypeName.readable($0.type), count: $0.count) }
                    } header: {
                        Text(reason.title)
                    } footer: {
                        Text(reason.note)
                    }
                }
            }
        }
        .navigationTitle("Can't be restored")
        .navigationBarTitleDisplayMode(.inline)
    }
}
