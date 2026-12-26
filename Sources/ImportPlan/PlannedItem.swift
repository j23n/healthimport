import Foundation
import HealthExport

/// A detail (metadata) in the form HealthKit wants.
public enum DetailValue: Sendable, Equatable {
    case quantity(Double, unit: String)
    case number(Double)
    case integer(Int)
    case boolean(Bool)
    case date(Date)
    case text(String)
}

/// A record as the importer will save it.
public struct PlannedRecord: Sendable, Equatable {
    public enum Value: Sendable, Equatable {
        case quantity(Double, unit: String)
        case category(Int)
    }

    /// Apple's identifier, such as `HKQuantityTypeIdentifierStepCount`.
    public var type: String
    public var value: Value
    public var start, end: Date
    /// The same for the same record in every export, so importing twice changes nothing.
    public var identifier: String
    public var device: Device?
    public var details: [String: DetailValue]

    public init(type: String, value: Value, start: Date, end: Date, identifier: String, device: Device?, details: [String: DetailValue]) {
        self.type = type
        self.value = value
        self.start = start
        self.end = end
        self.identifier = identifier
        self.device = device
        self.details = details
    }
}

/// Blood pressure or food: records that belong together.
public struct PlannedGroup: Sendable, Equatable {
    public var type: String
    public var start, end: Date
    public var identifier: String
    public var device: Device?
    public var details: [String: DetailValue]
    public var parts: [PlannedRecord]

    public init(type: String, start: Date, end: Date, identifier: String, device: Device?, details: [String: DetailValue], parts: [PlannedRecord]) {
        self.type = type
        self.start = start
        self.end = end
        self.identifier = identifier
        self.device = device
        self.details = details
        self.parts = parts
    }
}

public enum PlannedItem: Sendable, Equatable {
    case record(PlannedRecord)
    case group(PlannedGroup)
    case workout(PlannedWorkout)
}

/// Why an entry isn't restored.
public enum Omission: String, Codable, Sendable, CaseIterable {
    /// HealthKit doesn't let apps save it.
    case closedToApps
    /// Nobody has tried whether HealthKit saves it.
    case untried
    case unknownType
    /// Its value, unit or dates can't be read.
    case unreadable
    /// Another device measured the same time.
    case overlapped
    /// Hearing tests and glasses prescriptions, which HealthKit takes and the importer can't write yet.
    case notYet
    /// The person left out its kind of data.
    case notChosen
}

/// The details in which the importer keeps what HealthKit replaces with the importer's own.
public enum OriginKey {
    public static let source = "com.j23n.healthimport.source"
    public static let sourceVersion = "com.j23n.healthimport.sourceVersion"
    public static let creationDate = "com.j23n.healthimport.creationDate"
    /// The record's value before the time another device covers was taken out.
    public static let fullValue = "com.j23n.healthimport.fullValue"
    /// A workout's duration without its pauses, and its statistics. HealthKit works them out again from what the workout has.
    public static let duration = "com.j23n.healthimport.duration"
    public static let statistics = "com.j23n.healthimport.statistics"
}
