import CoreLocation
import Foundation
import HealthExport
import HealthKit
import ImportPlan
import ImportRun

/// Workouts and their routes. HealthKit has builders for both, which take what was saved before.
extension HealthKitStore {
    /// How many records or places a builder gets at once.
    private static let pieceSize = 1000

    public func save(_ workout: PlannedWorkout) async throws(SaveError) -> WorkoutOutcome {
        do {
            if try await saved(workout) != nil { return .saved }
            if try await othersHave(workout) { return .alreadyThere }
            let configuration = try workout.healthKitConfiguration(), events = try workout.healthKitEvents(), activities = try workout.healthKitActivities()
            let details = try workout.healthKitDetails()
            let measurements = try await measurements(of: workout)

            let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: workout.device?.healthKitDevice)
            do {
                try await builder.beginCollection(at: workout.start)
                if !events.isEmpty { try await builder.addWorkoutEvents(events) }
                for activity in activities { try await builder.addWorkoutActivity(activity) }
                try await builder.addMetadata(details)
                // Last, because HealthKit adds up all measurements again for every event and activity that comes after them.
                for piece in measurements.pieces(of: Self.pieceSize) { try await builder.addSamples(piece) }
                try await builder.endCollection(at: workout.end)
                guard try await builder.finishWorkout() != nil else { throw SaveError.unavailable(reason: "Health didn't return the workout") }
            } catch {
                // The records stay in Health without the workout.
                builder.discardWorkout()
                throw error
            }
            return .saved
        } catch {
            throw saveError(error)
        }
    }

    public func save(_ route: PlannedRoute, points: [RoutePoint], of workout: PlannedWorkout) async throws(SaveError) {
        do {
            guard let saved = try await saved(workout) else { throw Unusable(description: "Its workout isn't in Health") }
            let known = HKQuery.predicateForObjects(from: saved)
            let routes = try await samples(HKSeriesType.workoutRoute(), known)
            guard !routes.contains(where: { $0.metadata?[HKMetadataKeySyncIdentifier] as? String == route.identifier }) else { return }

            let details = try route.healthKitDetails()
            let builder = HKWorkoutRouteBuilder(healthStore: store, device: workout.device?.healthKitDevice)
            do {
                for piece in points.sorted(by: { $0.time < $1.time }).pieces(of: Self.pieceSize) {
                    try await builder.insertRouteData(piece.map(\.location))
                }
                _ = try await builder.finishRoute(with: saved, metadata: details)
            } catch {
                builder.discard()
                throw error
            }
        } catch {
            throw saveError(error)
        }
    }

    // MARK: What's in Health

    /// The workout as an earlier import saved it.
    private func saved(_ workout: PlannedWorkout) async throws -> HKWorkout? {
        try await samples(.workoutType(), NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [workout.identifier]),
        ])).first as? HKWorkout
    }

    /// Whether another app or device has saved the same sport at the same time.
    private func othersHave(_ workout: PlannedWorkout) async throws -> Bool {
        let found = try await samples(.workoutType(), NSCompoundPredicate(andPredicateWithSubpredicates: [
            // An export leaves out fractions of a second, so the original can start up to a second later.
            HKQuery.predicateForSamples(withStart: workout.start, end: workout.start.addingTimeInterval(1), options: .strictStartDate),
            NSCompoundPredicate(notPredicateWithSubpredicate: HKQuery.predicateForObjects(from: HKSource.default())),
        ]))
        return found.contains { sample in
            guard let other = sample as? HKWorkout else { return false }
            return Int(other.workoutActivityType.rawValue) == workout.activityType && abs(other.endDate.timeIntervalSince(workout.end) - 0.5) <= 0.5
        }
    }

    /// The importer's own records that belong to the workout.
    private func measurements(of workout: PlannedWorkout) async throws -> [HKSample] {
        let time = NSPredicate(
            format: "%K >= %@ AND %K <= %@", HKPredicateKeyPathStartDate, workout.start as NSDate, HKPredicateKeyPathEndDate, workout.end as NSDate
        )
        let mine = NSCompoundPredicate(andPredicateWithSubpredicates: [time, HKQuery.predicateForObjects(from: HKSource.default())])
        var all: [HKSample] = []
        for measurement in workout.measurements {
            guard let type = types[measurement.type], store.authorizationStatus(for: type) == .sharingAuthorized else { continue }
            let found = try await samples(type, mine)
            let own = measurement.isSettled ? [] : found.filter { $0.metadata?[OriginKey.source] as? String == workout.source }
            all += own.isEmpty ? found : own
        }
        return all
    }

    private func samples(_ type: HKSampleType, _ predicate: NSPredicate) async throws -> [HKSample] {
        do {
            return try await HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: predicate)], sortDescriptors: []).result(for: store)
        } catch let error as HKError where error.code == .errorAuthorizationNotDetermined || error.code == .errorNoData {
            return []
        }
    }
}

private extension Array {
    func pieces(of size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
