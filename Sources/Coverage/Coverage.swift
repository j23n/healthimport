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
        /// Whether several devices measure the same thing at the same time, such as steps. Health adds
        /// up everything one app saved, so the importer keeps one device's data for each moment.
        public let overlaps: Bool?
    }

    /// What a detail (metadata) holds. The export writes them all as text.
    public struct Detail: Decodable, Sendable {
        public enum Kind: String, Decodable, Sendable {
            case quantity, number, boolean, date, string
            case choice = "enum"
        }

        public let kind: Kind
        /// The numbers a choice can have.
        public let values: [Int]?
    }

    /// By Apple's identifier, such as `HKQuantityTypeIdentifierStepCount`.
    public let types: [String: DataType]
    public let exportVersions: [Int]
    public let workoutTypes: [String: Int]
    public let workoutEvents: [String: Int]
    /// By HealthKit's key without "MetadataKey", which only some keys have in an export.
    private let metadata: [String: Detail]

    public func detail(_ key: String) -> Detail? {
        metadata[key] ?? (key.hasPrefix("HKMetadataKey") ? metadata["HK" + key.dropFirst("HKMetadataKey".count)] : nil)
    }

    public static func bundled() throws -> Coverage {
        guard let url = Bundle.module.url(forResource: "coverage", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(Coverage.self, from: Data(contentsOf: url))
    }
}
