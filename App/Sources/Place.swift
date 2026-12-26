import Foundation

/// Where the app keeps the export and its place in the import, and what "Choose Export" opens.
struct Place: Sendable {
    let folder: URL
    /// A made-up export to use instead of asking for a file.
    var sample: URL?

    var export: URL { folder.appendingPathComponent("export.zip") }

    /// `-demo` starts from nothing with a made-up export, in Debug builds in the Simulator only, because it writes into Health.
    static func forThisLaunch() -> Place {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Demo")
            try? FileManager.default.removeItem(at: folder)
            return Place(folder: folder, sample: Bundle.main.url(forResource: "sample", withExtension: "zip"))
        }
        #endif
        return Place(folder: URL.applicationSupportDirectory.appendingPathComponent("Import"))
    }

    /// Makes the folder. iOS encrypts what's in it while the iPhone is locked, and backups leave it out.
    func prepare() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        var folder = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    /// Copies the export here, so the import can go on when the app was stopped. Files on the same disk share their space.
    func copy(_ url: URL) async throws {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        try prepare()
        var problem: NSError?, result = Result<Void, any Error>.success(())
        // Waits for a file that is still in iCloud.
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &problem) { url in
            result = Result {
                try? FileManager.default.removeItem(at: export)
                try FileManager.default.copyItem(at: url, to: export)
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: export.path)
            }
        }
        if let problem { throw problem }
        try result.get()
    }

    func removeExport() {
        try? FileManager.default.removeItem(at: export)
    }
}
