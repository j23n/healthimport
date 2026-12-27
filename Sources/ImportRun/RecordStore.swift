import Foundation
import HealthExport
import ImportPlan

/// Where the importer writes: Health, or a stand-in in tests.
public protocol RecordStore: Sendable {
    /// Whether the person lets the importer save this type.
    func canSave(_ type: String) async -> Bool

    /// Records of a type that other apps and devices saved, whose start lies in this time. A hearing test's value is its number of tones.
    func others(_ type: String, unit: String?, from start: Date, to end: Date) async throws -> [StoredRecord]

    /// Saves all of the items or none. Saving an item again, by its identifier, changes nothing.
    func save(_ items: [PlannedItem]) async throws(SaveError)

    /// Saves a workout with the measurements of its time that the importer has saved before. Changes nothing when it's there already.
    func save(_ workout: PlannedWorkout) async throws(SaveError) -> WorkoutOutcome

    /// Adds a route to a workout that `save` has saved. Changes nothing when it's there already.
    func save(_ route: PlannedRoute, points: [RoutePoint], of workout: PlannedWorkout) async throws(SaveError)

    /// Removes everything the importer ever saved, and nothing else. Returns the number of records, and calls `didRemove` with it on the way.
    /// When it throws, some of it can be gone. Calling it again goes on.
    func removeAll(_ didRemove: @Sendable (Int) async -> Void) async throws -> Int
}

public enum WorkoutOutcome: Sendable {
    case saved
    /// Another app or device saved the same workout.
    case alreadyThere
}

public enum SaveError: Error, Equatable {
    /// At least one of the items can't be saved.
    case refused(reason: String)
    /// Nothing can be saved right now, such as while the iPhone is locked.
    case unavailable(reason: String)
}

/// A record that was in Health already.
public struct StoredRecord: Sendable, Equatable {
    public var start, end: Date
    /// In the unit that was asked for, or a category's number.
    public var value: Double

    public init(start: Date, end: Date, value: Double) {
        self.start = start
        self.end = end
        self.value = value
    }
}
