import SwiftUI

@main
struct HealthImportApp: App {
    @State private var model = ImportModel(place: .forThisLaunch())
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onOpenURL { model.open($0) }
                .onChange(of: scenePhase) {
                    if scenePhase == .active { model.didBecomeActive() }
                }
        }
    }
}

struct RootView: View {
    @Environment(ImportModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.phase {
            case .start: StartView()
            case .reading(let reading): ReadingView(reading: reading)
            case .review: ReviewView()
            case .importing, .paused: ImportingView()
            case .finished: FinishedView()
            }
        }
        .disabled(model.isRemoving)
        .overlay {
            if model.isRemoving {
                ProgressView {
                    // A progress view puts the parts of its label side by side.
                    VStack(spacing: 4) {
                        Text(model.removed > 0 ? "\(model.removed.formatted()) records removed" : "Removing").monospacedDigit()
                        // Health removes a year of heart rate in one go, and the number stands still meanwhile.
                        Text("This can take several minutes. Keep the app open.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.center)
                .padding(24)
                .background(.regularMaterial, in: .rect(cornerRadius: 16))
                .padding(24)
            }
        }
        .alert(model.message?.title ?? "", isPresented: $model.showsMessage, presenting: model.message) { _ in
            Button("OK") {}
        } message: { message in
            Text(message.text)
        }
    }
}
