import SwiftUI

@main
struct ProbeApp: App {
    @State private var probe = Probe()

    var body: some Scene {
        WindowGroup {
            ProbeView().environment(probe)
        }
    }
}

struct ProbeView: View {
    @Environment(Probe.self) private var probe

    var body: some View {
        NavigationStack {
            List {
                Section {
                    switch probe.state {
                    case .ready:
                        Text("Saves one made-up record of each type in Health, then removes them again.")
                        Button("Start") { Task { await probe.run() } }
                    case .running(let step):
                        LabeledContent(step) { ProgressView() }
                    case .finished:
                        Text("Finished")
                        ShareLink("Share the Report", item: probe.reportText)
                    case .failed(let reason):
                        Text("Failed: \(reason)")
                    }
                } footer: {
                    Text("Use the Simulator, or an iPhone whose Health data doesn't matter.")
                }
                if !probe.report.checks.isEmpty {
                    Section("Checks") {
                        ForEach(probe.report.checks, id: \.name) { check in
                            VStack(alignment: .leading) {
                                Text(check.name)
                                Text(check.result).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !probe.report.types.isEmpty {
                    Section("Types") {
                        ForEach(probe.report.types, id: \.name) { type in
                            VStack(alignment: .leading) {
                                Text(type.name).font(.footnote)
                                Text([type.outcome.rawValue, type.detail].compactMap(\.self).joined(separator: ": "))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Health Probe")
        }
    }
}
