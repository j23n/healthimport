import Foundation

/// How far an import is. The app saves it after every batch, so an import can continue after the app was stopped.
public struct ImportProgress: Codable, Sendable, Equatable {
    /// A record that HealthKit refused.
    public struct SetAside: Codable, Sendable, Equatable {
        public let type: String
        public let start: Date
        public let reason: String
    }

    /// `HealthExport.fingerprint` of the export that is being imported.
    public let export: String
    /// How many entries of the export are dealt with.
    public internal(set) var position = 0
    /// The plan's records and groups, by what happened to them. The parts of a group count when they're saved without it.
    public internal(set) var saved = 0
    public internal(set) var alreadyThere = 0
    public internal(set) var notAllowed = 0
    public internal(set) var refused = 0
    /// Workouts, hearing tests and glasses prescriptions, which the importer doesn't write yet.
    public internal(set) var notWritten = 0
    /// The first refused records. `refused` counts them all.
    public internal(set) var setAside: [SetAside] = []

    static let longestList = 1000

    public init(export: String) {
        self.export = export
    }
}
