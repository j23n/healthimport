import Foundation

/// What the importer handles: `coverage.json`, which the export check reads too.
public struct Coverage: Decodable, Sendable {
    public enum Kind: String, Decodable, Sendable {
        case quantity, category, correlation
    }

    /// Whether HealthKit lets an app save a type.
    public enum Write: String, Decodable, Sendable {
        case yes, no
        /// Not documented: only a try on a device or in the Simulator tells.
        case test
    }

    public struct DataType: Decodable, Sendable {
        public let kind: Kind
        public let write: Write
        /// A quantity's usual unit, as HealthKit spells it.
        public let unit: String?
        /// A category's values: the name in an export, and HealthKit's number for it.
        public let values: [String: Int]?
        /// The export check never names a sensitive type in the report meant for sharing.
        public let sensitive: Bool?
    }

    /// By Apple's identifier, such as `HKQuantityTypeIdentifierStepCount`.
    public let types: [String: DataType]
    public let exportVersions: [Int]
    public let workoutTypes: [String: Int]
    public let workoutEvents: [String: Int]

    public static func bundled() throws -> Coverage {
        guard let url = Bundle.module.url(forResource: "coverage", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(Coverage.self, from: Data(contentsOf: url))
    }
}
