import SwiftUI
import UniformTypeIdentifiers

struct StartView: View {
    @Environment(ImportModel.self) private var model
    @State private var isChoosing = false
    @State private var isAskingToRemove = false

    private let steps: [LocalizedStringKey] = [
        "On the iPhone that has your data, open Health and tap your picture.",
        "Tap Export All Health Data.",
        "Save the file to Files, or send it here with AirDrop.",
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Reads an Apple Health export and writes it into Health on this device.")
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                        .listRowInsets(.init(top: 0, leading: 4, bottom: 0, trailing: 4))
                }
                if let session = model.session, session.isFinished, session.isBeingRemoved != true {
                    Section("Last import") {
                        Button { model.showResult() } label: {
                            CountRow(name: session.fileName, count: session.progress.saved, note: session.choices.month?.name)
                        }
                        .tint(.primary)
                    }
                }
                Section {
                    ForEach(steps.indices, id: \.self) { index in
                        Label {
                            Text(steps[index])
                        } icon: {
                            Image(systemName: "\(index + 1).circle.fill").foregroundStyle(.tint)
                        }
                    }
                } header: {
                    Text("Get an export")
                } footer: {
                    Text("Everything stays on this device. Nothing is written until you have seen the list.")
                }
                if !model.isHealthAvailable {
                    Section { Text("This device has no Health data, so nothing can be imported here.") }
                }
            }
            .navigationTitle("Health Import")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                Menu("More", systemImage: "ellipsis") {
                    Button("Remove Everything Imported", systemImage: "trash", role: .destructive) { isAskingToRemove = true }
                }
                .disabled(!model.isHealthAvailable)
            }
            .confirmationDialog("Remove everything this app has written to Health?", isPresented: $isAskingToRemove, titleVisibility: .visible) {
                Button("Remove from Health", role: .destructive) { model.removeEverything() }
            } message: {
                Text("Records of other apps and devices stay.")
            }
            .safeAreaInset(edge: .bottom) {
                ActionBar {
                    MainButton("Choose Export") {
                        if let sample = model.sample { model.open(sample) } else { isChoosing = true }
                    }
                    .disabled(!model.isHealthAvailable)
                }
            }
            .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.zip]) { result in
                if case .success(let url) = result { model.open(url) }
            }
        }
    }
}
