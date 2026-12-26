import Foundation

/// What HealthKit did with the made-up records. `tools/probe-report.py` compares it with coverage.json.
struct Report: Codable, Sendable {
    struct TypeResult: Codable, Sendable {
        enum Outcome: String, Codable, Sendable {
            /// The type doesn't exist on this iOS version.
            case missing
            /// HealthKit raised an exception when the app asked to write it.
            case disallowed
            /// The permission sheet didn't grant it.
            case notGranted
            case refused
            case saved
        }

        let name: String
        let outcome: Outcome
        var detail: String?
        /// The longest record HealthKit takes, in seconds, for the types that have a limit.
        var longestSeconds: Double?
    }

    struct Check: Codable, Sendable {
        let name: String
        let result: String
    }

    var system = ""
    var types: [TypeResult] = []
    var checks: [Check] = []
}
