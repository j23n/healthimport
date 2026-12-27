import Coverage
import Foundation
import HealthKit
import ImportPlan
import ImportRun

/// Health on this device.
public struct HealthKitStore: RecordStore {
    let store = HKHealthStore()
    /// The types the importer writes and this version of iOS has, by Apple's identifier.
    let types: [String: HKSampleType]

    public init(coverage: Coverage) {
        var types: [String: HKSampleType] = [:]
        for (name, type) in coverage.types where type.write == .yes {
            types[name] = sampleType(name)
        }
        for name in [PlannedWorkout.typeName, PlannedRoute.typeName, PlannedHearingTest.typeName, PlannedPrescription.typeName] {
            types[name] = sampleType(name)
        }
        self.types = types
    }

    public static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    // MARK: Permission

    /// Asks to write these types, and to read them to find what's already there. Apple's sheet lists only what wasn't decided before.
    ///
    /// iOS 26.5 leaves blood pressure off the sheet and still reports success, so check `undecided` afterwards.
    public func requestPermission(for names: Set<String>) async throws {
        // A group's permission is that of its parts.
        let wanted = Set(types.filter { names.contains($0.key) && !($0.value is HKCorrelationType) }.values)
        guard !wanted.isEmpty else { return }
        // HealthKit raises an exception for prescriptions here: a person allows reading each of them on its own.
        try await store.requestAuthorization(toShare: wanted, read: wanted.filter { !($0 is HKPrescriptionType) })
    }

    /// The types nobody has allowed or refused yet.
    public func undecided(of names: Set<String>) -> Set<String> {
        names.filter { name in
            types[name].map { !($0 is HKCorrelationType) && store.authorizationStatus(for: $0) == .notDetermined } ?? false
        }
    }

    public func canSave(_ type: String) async -> Bool {
        types[type].map { store.authorizationStatus(for: $0) == .sharingAuthorized } ?? false
    }

    // MARK: Records

    public func others(_ type: String, unit: String?, from start: Date, to end: Date) async throws -> [StoredRecord] {
        guard let sampleType = types[type] else { return [] }
        // A unit that HealthKit can't read shows up when the record is saved.
        let healthKitUnit = try? unit.map { unit in try catching { HKUnit(from: unit) } }
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate),
            NSCompoundPredicate(notPredicateWithSubpredicate: HKQuery.predicateForObjects(from: HKSource.default())),
        ])
        let query = HKSampleQueryDescriptor(predicates: [.sample(type: sampleType, predicate: predicate)], sortDescriptors: [])
        let samples: [HKSample]
        do {
            samples = try await query.result(for: store)
        } catch let error as HKError where error.code == .errorAuthorizationNotDetermined {
            return []
        }
        return samples.compactMap { sample in
            if let sample = sample as? HKQuantitySample {
                guard let healthKitUnit, sample.quantity.is(compatibleWith: healthKitUnit) else { return nil }
                return StoredRecord(start: sample.startDate, end: sample.endDate, value: sample.quantity.doubleValue(for: healthKitUnit))
            }
            if let test = sample as? HKAudiogramSample {
                return StoredRecord(start: test.startDate, end: test.endDate, value: Double(test.sensitivityPoints.count))
            }
            return (sample as? HKCategorySample).map { StoredRecord(start: $0.startDate, end: $0.endDate, value: Double($0.value)) }
        }
    }

    public func save(_ items: [PlannedItem]) async throws(SaveError) {
        do {
            try await store.save(items.map { try $0.healthKitObject() })
        } catch {
            throw saveError(error)
        }
    }

    func saveError(_ error: any Error) -> SaveError {
        if let error = error as? SaveError { return error }
        if let error = error as? Unusable { return .refused(reason: error.description) }
        guard let error = error as? HKError else { return .unavailable(reason: error.localizedDescription) }
        switch error.code {
        case .errorHealthDataUnavailable, .errorHealthDataRestricted, .errorDatabaseInaccessible, .errorUserCanceled:
            return .unavailable(reason: error.localizedDescription)
        default:
            return .refused(reason: error.localizedDescription)
        }
    }

    /// The sum of what the importer has saved of a type that adds up, such as steps, and that starts in this time. Nil when Health can't tell.
    public func total(of name: String, unit: String, startingIn time: ClosedRange<Date>? = nil) async -> Double? {
        guard let type = types[name] as? HKQuantityType, let unit = try? catching({ HKUnit(from: unit) }), type.is(compatibleWith: unit) else { return nil }
        var mine = mine
        if let time {
            let starts = NSPredicate(
                format: "%K >= %@ AND %K <= %@", HKPredicateKeyPathStartDate, time.lowerBound as NSDate, HKPredicateKeyPathStartDate, time.upperBound as NSDate
            )
            mine = NSCompoundPredicate(andPredicateWithSubpredicates: [mine, starts])
        }
        let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: type, predicate: mine), options: .cumulativeSum)
        return try? await query.result(for: store)?.sumQuantity()?.doubleValue(for: unit)
    }

    // MARK: Undo

    public func removeAll(_ didRemove: @Sendable (Int) async -> Void) async throws -> Int {
        // Routes, workouts and groups first, because they hold records of the other types.
        let holders = [PlannedRoute.typeName, PlannedWorkout.typeName].compactMap { types[$0] }.filter { store.authorizationStatus(for: $0) == .sharingAuthorized }
        let groups = holders + types.values.filter { $0 is HKCorrelationType }
        let allowed = types.values.filter { !($0 is HKCorrelationType) && !holders.contains($0) && store.authorizationStatus(for: $0) == .sharingAuthorized }
        var removed = 0
        var problem: (any Error)?
        for type in groups + allowed {
            do {
                if type is HKPrescriptionType {
                    removed += try await removePrescriptions(type)
                } else {
                    for predicate in await pieces(of: type) {
                        removed += try await remove(type, predicate)
                        await didRemove(removed)
                    }
                }
            } catch let error as HKError where type is HKCorrelationType && [.errorAuthorizationNotDetermined, .errorAuthorizationDenied].contains(error.code) {
                continue
            } catch let error as HKError where [.errorDatabaseInaccessible, .errorHealthDataUnavailable].contains(error.code) {
                // The iPhone is locked, so the other types would fail too.
                throw error
            } catch {
                problem = problem ?? error
            }
        }
        if let problem { throw problem }
        return removed
    }

    private var mine: NSPredicate { HKQuery.predicateForObjects(from: HKSource.default()) }

    private func remove(_ type: HKSampleType, _ predicate: NSPredicate) async throws -> Int {
        do {
            return try await store.deleteObjects(of: type, predicate: predicate)
        } catch let error as HKError where error.code == .errorNoData {
            return 0
        }
    }

    /// A predicate for each year, so an interrupted removal keeps what it has done. The last one takes everything that's left.
    private func pieces(of type: HKSampleType) async -> [NSPredicate] {
        func first(_ order: SortOrder) async -> Date? {
            let query = HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: mine)], sortDescriptors: [SortDescriptor(\.startDate, order: order)], limit: 1)
            return try? await query.result(for: store).first?.startDate
        }
        guard var from = await first(.forward), let last = await first(.reverse) else { return [mine] }
        var pieces: [NSPredicate] = []
        let year: TimeInterval = 365 * 86400
        while last.timeIntervalSince(from) > year {
            let to = from.addingTimeInterval(year)
            let time = NSPredicate(format: "%K < %@", HKPredicateKeyPathStartDate, to as NSDate)
            pieces.append(NSCompoundPredicate(andPredicateWithSubpredicates: [mine, time]))
            from = to
        }
        return pieces + [mine]
    }

    /// HealthKit doesn't delete these by type, only one by one.
    private func removePrescriptions(_ type: HKSampleType) async throws -> Int {
        let found: [HKSample]
        do {
            found = try await HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: mine)], sortDescriptors: []).result(for: store)
        } catch let error as HKError where error.code == .errorNoData {
            return 0
        }
        if !found.isEmpty { try await store.delete(found) }
        return found.count
    }
}
