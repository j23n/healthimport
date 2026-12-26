import Coverage
import Foundation
import HealthExport

/// A workout as the importer will save it.
///
/// The export doesn't say which records belong to a workout, so the plan names the types, and the importer
/// takes the records of that time that it has already saved.
public struct PlannedWorkout: Sendable, Equatable {
    /// The name that stands for workouts where a type is asked for, such as for permissions.
    public static let typeName = "Workout"

    public struct Event: Sendable, Equatable {
        /// HealthKit's number for a pause, a lap or a segment.
        public var kind: Int
        public var start, end: Date
        public var details: [String: DetailValue]
    }

    /// One sport of a workout with several.
    public struct Activity: Sendable, Equatable {
        public var activityType: Int
        public var start, end: Date
        public var details: [String: DetailValue]
    }

    /// A type of record that belongs to the workout.
    public struct Measurement: Sendable, Hashable {
        public var type: String
        /// One device was chosen for each moment, so the records of all devices together are right.
        public var isSettled: Bool
    }

    /// A sum that the export has for the whole workout, such as its distance.
    public struct Total: Sendable, Equatable {
        public var type: String
        public var value: Double
        public var unit: String
    }

    /// HealthKit's number for the sport.
    public var activityType: Int
    public var start, end: Date
    public var identifier: String
    public var source: String
    public var device: Device?
    public var details: [String: DetailValue]
    public var events: [Event]
    /// Empty for a workout with a single sport.
    public var activities: [Activity]
    public var measurements: Set<Measurement>
    public var totals: [Total]
    public var routes: [PlannedRoute]
}

public struct PlannedRoute: Sendable, Equatable {
    /// The name that stands for routes where a type is asked for.
    public static let typeName = "WorkoutRoute"

    public var identifier: String
    /// The file in the export, for `HealthExport.route(at:)`.
    public var path: String
    public var details: [String: DetailValue]
}

extension ImportPlan {
    /// Nil when the dates can't be read.
    static func workout(_ element: Element, activityType: Int, _ coverage: Coverage) -> PlannedWorkout? {
        guard let span = span(element) else { return nil }
        let start = Date(timeIntervalSince1970: TimeInterval(span.lowerBound)), end = Date(timeIntervalSince1970: TimeInterval(span.upperBound))
        let identifier = Fingerprint(element).text
        let totals = totals(element)

        // What a workout has even when the export has no statistics for it, as before iOS 16.
        var types: Set<String> = ["HKQuantityTypeIdentifierHeartRate", "HKQuantityTypeIdentifierActiveEnergyBurned", "HKQuantityTypeIdentifierBasalEnergyBurned"]
        types.formUnion(totals.map(\.type))
        types.formUnion(element.children.filter { $0.name == "WorkoutStatistics" }.compactMap { $0["type"] })
        let measurements = types.compactMap { name -> PlannedWorkout.Measurement? in
            guard let type = coverage.types[name], type.write == .yes, type.kind == .quantity else { return nil }
            return .init(type: name, isSettled: type.overlaps == true)
        }

        var details = details(element, coverage)
        details[OriginKey.duration] = seconds(element["duration"], element["durationUnit"]).map { .quantity($0, unit: "s") }
        let statistics = element.children.filter { $0.name == "WorkoutStatistics" }.map { statistic in
            statistic.attributes.filter { !$0.name.hasSuffix("Date") }.map(\.value).joined(separator: " ")
        }
        let sums = totals.map { "\($0.type) \($0.value) \($0.unit)" }
        let summary = (statistics.isEmpty ? sums : statistics).joined(separator: "; ")
        details[OriginKey.statistics] = summary.isEmpty ? nil : .text(summary)

        return PlannedWorkout(
            activityType: activityType, start: start, end: end, identifier: identifier, source: element["sourceName"] ?? "",
            device: element["device"].map { Device($0) }, details: details,
            events: element.children.compactMap { event($0, within: start...end, coverage) },
            activities: activities(element, activityType: activityType, within: start...end, coverage),
            measurements: Set(measurements), totals: totals, routes: routes(element, identifier, coverage)
        )
    }

    private static func event(_ element: Element, within time: ClosedRange<Date>, _ coverage: Coverage) -> PlannedWorkout.Event? {
        guard element.name == "WorkoutEvent", let kind = element["type"].flatMap({ coverage.workoutEvents[$0] }), let start = date(element["date"]) else { return nil }
        // The dates are cut to whole seconds and the duration isn't, so an event can end a little after its workout.
        let end = start.addingTimeInterval(seconds(element["duration"], element["durationUnit"]) ?? 0)
        guard start <= time.upperBound, end >= time.lowerBound else { return nil }
        return .init(kind: kind, start: max(start, time.lowerBound), end: min(end, time.upperBound), details: healthKitDetails(element, coverage))
    }

    private static func activities(_ element: Element, activityType: Int, within time: ClosedRange<Date>, _ coverage: Coverage) -> [PlannedWorkout.Activity] {
        let found = element.children.filter { $0.name == "WorkoutActivity" }.compactMap { child -> PlannedWorkout.Activity? in
            guard let start = date(child["startDate"]) else { return nil }
            let end = date(child["endDate"]) ?? seconds(child["duration"], child["durationUnit"]).map { start.addingTimeInterval($0) } ?? time.upperBound
            guard start <= end, start <= time.upperBound, end >= time.lowerBound else { return nil }
            let type = child["workoutActivityType"].flatMap { coverage.workoutTypes[$0] } ?? activityType
            return .init(activityType: type, start: max(start, time.lowerBound), end: min(end, time.upperBound), details: healthKitDetails(child, coverage))
        }
        // HealthKit makes a single one by itself.
        return found.count > 1 ? found : []
    }

    private static func routes(_ element: Element, _ identifier: String, _ coverage: Coverage) -> [PlannedRoute] {
        var routes: [PlannedRoute] = []
        for route in element.children where route.name == "WorkoutRoute" {
            for file in route.children where file.name == "FileReference" {
                guard let path = file["path"] else { continue }
                routes.append(PlannedRoute(identifier: "\(identifier)-route-\(routes.count)", path: path, details: details(route, coverage)))
            }
        }
        return routes
    }

    /// The sums of the statistics, or those that exports had before iOS 16.
    private static func totals(_ element: Element) -> [PlannedWorkout.Total] {
        var totals = element.children.filter { $0.name == "WorkoutStatistics" }.compactMap { statistic -> PlannedWorkout.Total? in
            guard let type = statistic["type"], let value = number(statistic["sum"]), let unit = statistic["unit"] else { return nil }
            return .init(type: type, value: value, unit: unit)
        }
        for (name, type) in [("totalDistance", distanceType(element["workoutActivityType"])), ("totalEnergyBurned", "HKQuantityTypeIdentifierActiveEnergyBurned")] {
            guard let value = number(element[name]), let unit = element[name + "Unit"], !totals.contains(where: { $0.type == type }) else { continue }
            totals.append(.init(type: type, value: value, unit: unit))
        }
        return totals.filter { $0.value > 0 }
    }

    /// The distance that Health counts for a sport.
    private static func distanceType(_ activityType: String?) -> String {
        let sport = activityType.map { String($0.dropFirst("HKWorkoutActivityType".count)) } ?? ""
        let distance = switch sport {
        case "Cycling", "HandCycling": "Cycling"
        case "Swimming": "Swimming"
        case "WheelchairWalkPace", "WheelchairRunPace": "Wheelchair"
        case "DownhillSkiing", "Snowboarding", "SnowSports": "DownhillSnowSports"
        case "CrossCountrySkiing": "CrossCountrySkiing"
        case "Rowing": "Rowing"
        case "PaddleSports": "PaddleSports"
        case "SkatingSports": "SkatingSports"
        default: "WalkingRunning"
        }
        return "HKQuantityTypeIdentifierDistance" + distance
    }

    private static func seconds(_ text: String?, _ unit: String?) -> Double? {
        guard let value = number(text), value >= 0 else { return nil }
        switch unit {
        case "s": return value
        case "min": return value * 60
        case "hr": return value * 3600
        default: return nil
        }
    }
}
