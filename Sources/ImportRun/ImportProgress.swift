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
    /// How many of the workouts are dealt with. They come last, because they need their measurements.
    public internal(set) var workouts = 0
    /// How many workouts there are, once all of the entries are dealt with.
    public internal(set) var allWorkouts: Int?
    /// The type of the last record that was dealt with.
    public internal(set) var type: String?
    /// The plan's records, groups and workouts, by what happened to them. The parts of a group count when they're saved without it.
    public internal(set) var saved = 0
    public internal(set) var alreadyThere = 0
    public internal(set) var notAllowed = 0
    public internal(set) var refused = 0
    /// The types of which something was already there, not allowed or refused, so Health has other totals from this app than the plan.
    public internal(set) var incomplete: Set<String> = []
    public internal(set) var routesSaved = 0
    /// Routes whose file is missing or damaged, that weren't allowed, or that HealthKit refused.
    public internal(set) var routesLost = 0
    /// The first refused records. `refused` counts them all.
    public internal(set) var setAside: [SetAside] = []

    static let longestList = 1000

    public init(export: String) {
        self.export = export
    }
}
