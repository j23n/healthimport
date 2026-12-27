import Foundation
import HealthExport
import ImportPlan

public enum ImportError: Error, Equatable {
    /// The progress belongs to another export.
    case anotherExport
}

/// Writes a plan into a store, batch by batch.
public struct Importer<Store: RecordStore>: Sendable {
    private let store: Store
    private let batchSize: Int

    public init(store: Store, batchSize: Int = 500) {
        self.store = store
        self.batchSize = max(1, batchSize)
    }

    /// Goes on from `progress` to the end of the export, and calls `didSave` after every batch.
    ///
    /// Throws when Health isn't available, when the task is canceled, or when the export can't be read.
    /// Everything up to the last `didSave` is then in Health. Going on from there, or from the start, doesn't double anything.
    public func run(_ plan: ImportPlan, from progress: ImportProgress, didSave: @Sendable (ImportProgress) async throws -> Void) async throws -> ImportProgress {
        guard progress.export == plan.export.fingerprint else { throw ImportError.anotherExport }
        var progress = progress
        var decisions = try plan.decisions()
        var position = 0
        var batch: [PlannedItem] = []
        var allowed: [String: Bool] = [:]
        var workouts: [PlannedWorkout] = []

        while let (_, decision) = try decisions.next() {
            position += 1
            if position.isMultiple(of: 1000) { try Task.checkCancellation() }
            let items: [PlannedItem] = if case .restore(let items) = decision { items } else { [] }
            if case .workout(let workout)? = items.first { workouts.append(workout) }
            // The decisions before the place are made again, because later ones can depend on them.
            guard position > progress.position else { continue }
            for item in items {
                guard let types = item.types else { continue }
                for type in types where allowed[type] == nil {
                    allowed[type] = await store.canSave(type)
                }
                if types.allSatisfy({ allowed[$0] == true }) {
                    batch.append(item)
                } else {
                    // What's allowed of a group is saved on its own.
                    let parts = item.partsAsRecords.filter { part in part.types?.allSatisfy { allowed[$0] == true } == true }
                    batch += parts
                    progress.notAllowed += max(1, item.partsAsRecords.count) - parts.count
                    progress.incomplete.formUnion(types.filter { allowed[$0] != true })
                }
            }
            // Its place moves on even while there's nothing to write, such as before the month the person chose.
            if batch.count >= batchSize || position - progress.position >= batchSize * 40 {
                progress.type = batch.last?.name ?? progress.type
                try await write(batch, &progress)
                batch = []
                progress.position = position
                try await didSave(progress)
            }
        }
        try await write(batch, &progress)
        progress.position = position
        try await didSave(progress)
        try await write(workouts, plan.export, &progress, didSave)
        return progress
    }

    /// Writes the workouts one by one, once their measurements are in Health.
    private func write(
        _ workouts: [PlannedWorkout], _ export: HealthExport, _ progress: inout ImportProgress, _ didSave: @Sendable (ImportProgress) async throws -> Void
    ) async throws {
        guard progress.workouts < workouts.count else { return }
        progress.allWorkouts = workouts.count
        let isAllowed = await store.canSave(PlannedWorkout.typeName), areRoutesAllowed = await store.canSave(PlannedRoute.typeName)
        for workout in workouts[progress.workouts...] {
            try Task.checkCancellation()
            if isAllowed {
                do {
                    switch try await store.save(workout) {
                    case .saved:
                        progress.saved += 1
                        for route in workout.routes {
                            // One damaged route doesn't stop the others.
                            let points = areRoutesAllowed ? (try? export.route(at: route.path)) ?? [] : []
                            try await write(route, points, of: workout, &progress)
                        }
                    case .alreadyThere:
                        progress.alreadyThere += 1
                    }
                } catch SaveError.refused(let reason) {
                    progress.setAside(PlannedWorkout.typeName, workout.start, reason)
                    progress.refused += 1
                }
            } else {
                progress.notAllowed += 1
            }
            progress.workouts += 1
            try await didSave(progress)
        }
    }

    private func write(_ route: PlannedRoute, _ points: [RoutePoint], of workout: PlannedWorkout, _ progress: inout ImportProgress) async throws {
        guard !points.isEmpty else {
            progress.routesLost += 1
            return
        }
        do {
            try await store.save(route, points: points, of: workout)
            progress.routesSaved += 1
        } catch .refused(let reason) {
            progress.routesLost += 1
            progress.setAside(PlannedRoute.typeName, workout.start, reason)
        } catch {
            throw error
        }
    }

    private func write(_ batch: [PlannedItem], _ progress: inout ImportProgress) async throws {
        try Task.checkCancellation()
        let existing = try await existing(batch)
        var new: [PlannedItem] = []
        for item in batch {
            // What leaves no trace can't be found, such as a prescription.
            if !item.traces.isEmpty, item.traces.allSatisfy({ trace in existing[trace.kind]?[trace.start.second]?.contains { trace.matches($0) } == true }) {
                progress.alreadyThere += 1
                progress.incomplete.formUnion(item.types ?? [])
            } else {
                new.append(item)
            }
        }
        try await save(new[...], &progress)
    }

    /// Halves a batch that's refused until it finds the records to blame. A refused group's parts are saved on their own.
    private func save(_ items: ArraySlice<PlannedItem>, _ progress: inout ImportProgress) async throws {
        guard let first = items.first else { return }
        do {
            try await store.save(Array(items))
            progress.saved += items.count
        } catch .refused(let reason) {
            if items.count > 1 {
                let middle = items.startIndex + items.count / 2
                try await save(items[..<middle], &progress)
                try await save(items[middle...], &progress)
            } else if !first.partsAsRecords.isEmpty {
                try await save(first.partsAsRecords[...], &progress)
            } else {
                progress.refused += 1
                progress.setAside(first.name, first.start ?? .distantPast, reason)
                progress.incomplete.insert(first.name)
            }
        } catch {
            throw error
        }
    }

    // MARK: What's already in Health

    /// What other apps and devices saved around the time of these items, by the second it starts in.
    private func existing(_ items: [PlannedItem]) async throws -> [Trace.Kind: [Int: [StoredRecord]]] {
        var times: [Trace.Kind: ClosedRange<Date>] = [:]
        for trace in items.flatMap(\.traces) {
            let known = times[trace.kind] ?? trace.start...trace.start
            times[trace.kind] = min(known.lowerBound, trace.start)...max(known.upperBound, trace.start)
        }
        var existing: [Trace.Kind: [Int: [StoredRecord]]] = [:]
        for (kind, time) in times {
            // An export leaves out fractions of a second, so the original can start up to a second later.
            let found = try await store.others(kind.type, unit: kind.unit, from: time.lowerBound, to: time.upperBound.addingTimeInterval(1))
            existing[kind] = Dictionary(grouping: found) { $0.start.second }
        }
        return existing
    }
}

/// What an item looks like in Health when another app or device has saved it too.
private struct Trace {
    /// A type and the unit its values are compared in.
    struct Kind: Hashable {
        let type: String
        let unit: String?
    }

    let kind: Kind
    let start, end: Date
    let value: Double

    /// An export rounds its values, so they only have to be close.
    func matches(_ stored: StoredRecord) -> Bool {
        start.second == stored.start.second && end.second == stored.end.second && abs(value - stored.value) <= abs(value) * 0.0001
    }
}

private extension ImportProgress {
    mutating func setAside(_ type: String, _ start: Date, _ reason: String) {
        if setAside.count < Self.longestList {
            setAside.append(.init(type: type, start: start, reason: reason))
        }
    }
}

private extension Date {
    var second: Int { Int(timeIntervalSince1970.rounded(.down)) }
}

private extension PlannedItem {
    var traces: [Trace] {
        switch self {
        case .record(let record): [record.trace]
        case .group(let group): group.parts.map(\.trace)
        case .hearingTest(let test): [Trace(kind: .init(type: name, unit: nil), start: test.start, end: test.end, value: Double(test.points.count))]
        // The store looks for workouts itself, and HealthKit doesn't show an app the prescriptions of others.
        case .workout, .prescription: []
        }
    }

    /// A group's parts, to be saved without their group.
    var partsAsRecords: [PlannedItem] {
        if case .group(let group) = self { group.parts.map { .record($0) } } else { [] }
    }

    /// The types it takes permission for, or nil for a workout, which isn't written with the records.
    var types: Set<String>? {
        switch self {
        case .record(let record): [record.type]
        case .group(let group): Set(group.parts.map(\.type))
        case .hearingTest, .prescription: [name]
        case .workout: nil
        }
    }

    var name: String {
        switch self {
        case .record(let record): record.type
        case .group(let group): group.type
        case .workout: PlannedWorkout.typeName
        case .hearingTest: PlannedHearingTest.typeName
        case .prescription: PlannedPrescription.typeName
        }
    }

    var start: Date? {
        switch self {
        case .record(let record): record.start
        case .group(let group): group.start
        case .workout(let workout): workout.start
        case .hearingTest(let test): test.start
        case .prescription(let prescription): prescription.issued
        }
    }
}

private extension PlannedRecord {
    var trace: Trace {
        switch value {
        case .quantity(let number, let unit): Trace(kind: .init(type: type, unit: unit), start: start, end: end, value: number)
        case .category(let number): Trace(kind: .init(type: type, unit: nil), start: start, end: end, value: Double(number))
        }
    }
}
