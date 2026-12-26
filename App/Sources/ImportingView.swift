import ImportPlan
import ImportRun
import SwiftUI

/// Writing to Health, or stopped on the way.
struct ImportingView: View {
    @Environment(ImportModel.self) private var model

    private var isRunning: Bool { model.phase == .importing }

    var body: some View {
        NavigationStack {
            List {
                if let session = model.session {
                    Section {
                        if let preparing = model.preparing {
                            ProgressRow(fraction: preparing, text: Text("Reading the export again"))
                        } else {
                            ProgressRow(fraction: session.fraction, text: Text("\(session.progress.saved.formatted()) records written"))
                        }
                    } footer: {
                        Text(explanation)
                    }
                    Section {
                        if let type = session.progress.type, session.progress.allWorkouts == nil {
                            LabeledContent("Last written", value: TypeName.readable(type))
                        }
                        if let all = session.progress.allWorkouts {
                            LabeledContent("Workouts", value: "\(session.progress.workouts.formatted()) of \(all.formatted())")
                        }
                        if session.progress.alreadyThere > 0 { CountRow(name: "Already in Health, skipped", count: session.progress.alreadyThere) }
                        CountRow(name: "Set aside", count: session.progress.refused, note: "Health refused it. The rest goes on.")
                    }
                }
            }
            .navigationTitle(isRunning ? "Writing to Health" : "Import paused")
            .safeAreaInset(edge: .bottom) {
                ActionBar {
                    if isRunning {
                        QuietButton("Pause") { model.pause() }
                    } else {
                        MainButton("Continue") { model.goOn() }
                        RemoveButton()
                    }
                }
            }
        }
    }

    private var explanation: LocalizedStringKey {
        switch model.phase {
        case .paused(.byHealth): "Health can't be reached while the iPhone is locked. The import goes on when you come back."
        case .paused: "Everything written so far is in Health. The import goes on where it stopped."
        default: "Keep the app open. If it stops, it continues where it left off."
        }
    }
}
