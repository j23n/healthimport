import Foundation
import ImportPlan

/// An import from the moment it starts, as the app keeps it, so it can go on after the app was stopped.
public struct ImportSession: Codable, Sendable, Equatable {
    /// The name of the file the person chose.
    public let fileName: String
    public let summary: Summary
    public let choices: ImportPlan.Choices
    public var progress: ImportProgress
    public var isFinished = false
    /// While its records are being removed. An import can't go on once some of them are gone. Nil in sessions of older versions.
    public var isBeingRemoved: Bool?

    public init(fileName: String, summary: Summary, choices: ImportPlan.Choices, progress: ImportProgress) {
        self.fileName = fileName
        self.summary = summary
        self.choices = choices
        self.progress = progress
    }

    /// How much is done, from 0 to 1. The workouts come last and take longer each, so the last tenth is theirs.
    public var fraction: Double {
        if isFinished { return 1 }
        let entries = summary.entries > 0 ? Double(progress.position) / Double(summary.entries) : 0
        guard !choices.leftOut.contains(.workouts), summary.types[PlannedWorkout.typeName]?.restored ?? 0 > 0 else { return entries }
        let workouts = progress.allWorkouts.map { Double(progress.workouts) / Double(max(1, $0)) } ?? 0
        return entries * 0.9 + workouts * 0.1
    }
}

/// Keeps one session in a folder.
public struct SessionFile: Sendable {
    private let url: URL

    public init(folder: URL) {
        url = folder.appendingPathComponent("import.json")
    }

    /// Nil when there is none, or when an older version of the app wrote one that can't be read any more.
    public func load() -> ImportSession? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(ImportSession.self, from: $0) }
    }

    public func save(_ session: ImportSession) throws {
        try JSONEncoder().encode(session).write(to: url, options: .atomic)
    }

    public func remove() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
