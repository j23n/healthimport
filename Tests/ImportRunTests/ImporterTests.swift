import Coverage
import Foundation
import HealthExport
import ImportPlan
@testable import ImportRun
import TestExports
import Testing

/// Health in memory: all or nothing, and one record for each identifier.
private actor TestStore: RecordStore {
    var saved: [String: PlannedItem] = [:]
    var batches: [Int] = []
    var refusedValue: Double?
    var refusesGroups = false
    var savesLeft = Int.max
    var forbidden: Set<String> = []
    var others: [String: [StoredRecord]] = [:]

    func set(refusesGroups: Bool = false, refusedValue: Double? = nil, savesLeft: Int = .max, forbidden: Set<String> = [], others: [String: [StoredRecord]] = [:]) {
        self.refusesGroups = refusesGroups
        self.refusedValue = refusedValue
        self.savesLeft = savesLeft
        self.forbidden = forbidden
        self.others = others
    }

    func canSave(_ type: String) -> Bool { !forbidden.contains(type) }

    func others(_ type: String, unit: String?, from start: Date, to end: Date) -> [StoredRecord] {
        (others[type] ?? []).filter { $0.start >= start && $0.start <= end }
    }

    func save(_ items: [PlannedItem]) throws(SaveError) {
        guard savesLeft > 0 else { throw .unavailable(reason: "locked") }
        var new: [String: PlannedItem] = [:]
        for item in items {
            switch item {
            case .record(let record):
                if let refusedValue, record.value == .quantity(refusedValue, unit: "count/min") { throw .refused(reason: "too much") }
                new[record.identifier] = item
            case .group(let group):
                if refusesGroups { throw .refused(reason: "no groups") }
                new[group.identifier] = item
            case .hearingTest(let test): new[test.identifier] = item
            case .prescription(let prescription): new[prescription.identifier] = item
            case .workout: throw .refused(reason: "unexpected")
            }
        }
        savesLeft -= 1
        batches.append(items.count)
        saved.merge(new) { $1 }
    }

    var workouts: [String: (routes: [String: Int], recordsBefore: Int)] = [:]
    var refusesWorkouts = false
    var workoutOutcome = WorkoutOutcome.saved

    func setWorkouts(refused: Bool = false, outcome: WorkoutOutcome = .saved) {
        refusesWorkouts = refused
        workoutOutcome = outcome
    }

    func save(_ workout: PlannedWorkout) throws(SaveError) -> WorkoutOutcome {
        if refusesWorkouts { throw .refused(reason: "no workouts") }
        if workoutOutcome == .saved, workouts[workout.identifier] == nil { workouts[workout.identifier] = ([:], saved.count) }
        return workoutOutcome
    }

    func save(_ route: PlannedRoute, points: [RoutePoint], of workout: PlannedWorkout) throws(SaveError) {
        guard workouts[workout.identifier] != nil else { throw .refused(reason: "no workout") }
        workouts[workout.identifier]?.routes[route.identifier] = points.count
    }

    func removeAll(_ didRemove: @Sendable (Int) async -> Void) -> Int {
        defer { saved = [:] }
        return saved.count
    }
}

private actor Journal {
    var entries: [ImportProgress] = []
    func add(_ progress: ImportProgress) { entries.append(progress) }
}

@Suite struct ImporterTests {
    private let file: TestExport
    private let plan: ImportPlan
    private let store = TestStore()
    private let journal = Journal()

    /// Ten heart rates of 60 to 69, one a minute after noon, a blood pressure and a workout with two routes, one of which is missing.
    init() throws {
        func record(_ type: String, _ minute: Int, _ value: Int, _ unit: String) -> String {
            let time = "2026-01-01 12:0\(minute):00 +0000"
            return "<Record type=\"HKQuantityTypeIdentifier\(type)\" unit=\"\(unit)\" startDate=\"\(time)\" endDate=\"\(time)\" value=\"\(value)\"/>"
        }
        let pressure = record("BloodPressureSystolic", 0, 118, "mmHg") + record("BloodPressureDiastolic", 0, 76, "mmHg")
        let times = #"startDate="2026-01-01 12:00:00 +0000" endDate="2026-01-01 12:00:00 +0000""#
        let entries = (0..<10).map { record("HeartRate", $0, 60 + $0, "count/min") }.joined()
            // The workout comes first, and still has to wait for the records.
            + "<Workout workoutActivityType=\"HKWorkoutActivityTypeRunning\" \(times)><WorkoutRoute><FileReference path=\"/workout-routes/a.gpx\"/></WorkoutRoute>"
            + "<WorkoutRoute><FileReference path=\"/workout-routes/b.gpx\"/></WorkoutRoute></Workout>" + pressure
            + "<Correlation type=\"HKCorrelationTypeIdentifierBloodPressure\" \(times)>\(pressure)</Correlation>"
        let route = #"<gpx><trk><trkseg><trkpt lat="50" lon="10"><time>2026-01-01T12:00:00Z</time></trkpt></trkseg></trk></gpx>"#
        file = try TestExport(files: [("export/export.xml", TestExport.xml(entries)), ("export/workout-routes/a.gpx", route)])
        plan = try ImportPlan(export: HealthExport(url: file.url), coverage: .bundled())
    }

    private var start: ImportProgress { ImportProgress(export: plan.export.fingerprint) }

    private func run(from progress: ImportProgress? = nil, batchSize: Int = 4) async throws -> ImportProgress {
        try await Importer(store: store, batchSize: batchSize).run(plan, from: progress ?? start) { await journal.add($0) }
    }

    @Test func writesInBatchesAndNotesItsPlace() async throws {
        let end = try await run()
        #expect(await store.batches == [4, 4, 3])
        #expect(await journal.entries.map(\.position) == [4, 8, 14, 14])
        #expect(await journal.entries.last == end)
        #expect(end.saved == 12)
        #expect(end.type == "HKQuantityTypeIdentifierHeartRate", "The last full batch ends with one")
        #expect(end.setAside.isEmpty)
        #expect(end.incomplete.isEmpty)
    }

    @Test func workoutsComeLastWithTheirRoutes() async throws {
        let end = try await run()
        let workout = try #require(await store.workouts.values.first)
        #expect(workout.recordsBefore == 11)
        #expect(Array(workout.routes.values) == [1])
        #expect(end.workouts == 1)
        #expect(end.routesSaved == 1)
        #expect(end.routesLost == 1)
        #expect(try await run(from: end) == end, "Nothing is left to do")
    }

    @Test func aRefusedWorkoutIsSetAside() async throws {
        await store.setWorkouts(refused: true)
        let end = try await run()
        #expect(end.setAside.map(\.type) == ["Workout"])
        #expect(end.saved == 11)
        #expect(end.refused == 1)
        #expect(end.routesSaved == 0)
    }

    @Test func aWorkoutThatIsThereKeepsItsRoute() async throws {
        await store.setWorkouts(outcome: .alreadyThere)
        let end = try await run()
        #expect(end.saved == 11)
        #expect(end.alreadyThere == 1)
        #expect(end.routesSaved == 0)
        #expect(end.routesLost == 0)
    }

    @Test func importingTwiceChangesNothing() async throws {
        _ = try await run()
        let first = await store.saved
        #expect(try await run(batchSize: 3).saved == 12)
        #expect(await store.saved == first)
        #expect(await store.removeAll { _ in } == 11)
    }

    @Test func oneBadRecordIsSetAside() async throws {
        await store.set(refusedValue: 65)
        let end = try await run()
        #expect(end.saved == 11)
        #expect(end.refused == 1)
        #expect(end.setAside == [.init(type: "HKQuantityTypeIdentifierHeartRate", start: Date(timeIntervalSince1970: 1_767_269_100), reason: "too much")])
        #expect(end.incomplete == ["HKQuantityTypeIdentifierHeartRate"])
    }

    @Test func aRefusedGroupsPartsAreSavedOnTheirOwn() async throws {
        await store.set(refusesGroups: true)
        let end = try await run()
        #expect(end.saved == 13)
        #expect(end.refused == 0)
    }

    @Test func continuesAfterAStop() async throws {
        await store.set(savesLeft: 2)
        await #expect(throws: SaveError.unavailable(reason: "locked")) { try await run() }
        let place = try #require(await journal.entries.last)
        #expect(place.position == 8)
        #expect(place.refused == 0)

        await store.set()
        let copy = try JSONDecoder().decode(ImportProgress.self, from: JSONEncoder().encode(place))
        let end = try await run(from: copy)
        #expect(end.saved == 12)
        #expect(await store.saved.count == 11)
        #expect(await store.batches == [4, 4, 3])
    }

    @Test func refusesAnotherExportsPlace() async {
        await #expect(throws: ImportError.anotherExport) { try await run(from: ImportProgress(export: "other")) }
    }

    @Test func leavesOutWhatThePersonDoesNotAllow() async throws {
        await store.set(forbidden: ["HKQuantityTypeIdentifierBloodPressureDiastolic"])
        let end = try await run()
        #expect(end.saved == 12, "The other half of the blood pressure is saved on its own")
        #expect(end.notAllowed == 1)
        #expect(end.incomplete == ["HKQuantityTypeIdentifierBloodPressureDiastolic"])
    }

    @Test func leavesOutWhatIsAlreadyThere() async throws {
        func stored(_ seconds: Double, _ value: Double) -> StoredRecord {
            let time = Date(timeIntervalSince1970: 1_767_268_800 + seconds)
            return StoredRecord(start: time, end: time, value: value)
        }
        await store.set(others: [
            // The first two are the same up to rounding. The third has another value, the fourth another time.
            "HKQuantityTypeIdentifierHeartRate": [stored(0.4, 60), stored(60.9, 61.0001), stored(120, 90), stored(182, 63)],
            "HKQuantityTypeIdentifierBloodPressureSystolic": [stored(0, 118)],
        ])
        let end = try await run()
        #expect(end.alreadyThere == 2)
        #expect(end.saved == 10, "Half a blood pressure doesn't count as one")
        #expect(end.incomplete == ["HKQuantityTypeIdentifierHeartRate"])
    }

    @Test func aHearingTestThatIsThereIsSkippedAndAPrescriptionIsWritten() async throws {
        let times = #"startDate="2026-01-01 12:00:00 +0000" endDate="2026-01-01 12:00:00 +0000""#
        let file = try TestExport(
            "<Audiogram \(times)><SensitivityPoint frequencyValue=\"500\" frequencyUnit=\"Hz\" leftEarValue=\"10\" leftEarUnit=\"dBHL\"/></Audiogram>"
                + #"<VisionPrescription dateIssued="2026-01-01"><LeftEye sphere="1" sphereUnit="D"/></VisionPrescription>"#
        )
        let plan = try ImportPlan(export: HealthExport(url: file.url), coverage: .bundled())
        let start = ImportProgress(export: plan.export.fingerprint), importer = Importer(store: store)
        #expect(try await importer.run(plan, from: start) { _ in }.saved == 2)

        let time = Date(timeIntervalSince1970: 1_767_268_800)
        await store.set(others: ["Audiogram": [StoredRecord(start: time, end: time, value: 1)]])
        let end = try await importer.run(plan, from: start) { _ in }
        #expect(end.saved == 1)
        #expect(end.alreadyThere == 1)
        #expect(end.incomplete == ["Audiogram"])
    }

    @Test func aMonthAndThenEverything() async throws {
        func rate(_ day: Int) -> String {
            let time = "2026-\(day < 100 ? "01" : "02")-01 12:\(10 + day / 60):\(10 + day % 50) +0000"
            return "<Record type=\"HKQuantityTypeIdentifierHeartRate\" unit=\"count/min\" startDate=\"\(time)\" endDate=\"\(time)\" value=\"\(day)\"/>"
        }
        let file = try TestExport((0..<103).map(rate).joined())
        var plan = try ImportPlan(export: HealthExport(url: file.url), coverage: .bundled())
        plan.choices.month = Month(year: 2026, month: 2)
        let start = ImportProgress(export: plan.export.fingerprint), importer = Importer(store: store, batchSize: 2)
        let month = try await importer.run(plan, from: start) { await journal.add($0) }
        #expect(month.saved == 3)
        #expect(await store.batches == [2, 1])
        #expect(await journal.entries.map(\.position) == [80, 102, 103], "Its place moves on where nothing is chosen")
        #expect(await journal.entries.first?.type == nil)

        plan.choices.month = nil
        #expect(try await importer.run(plan, from: start) { _ in }.saved == 103)
        #expect(await store.saved.count == 103)
    }

    @Test func aSessionSurvivesTheAppBeingStopped() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = SessionFile(folder: folder)
        #expect(file.load() == nil)

        var session = ImportSession(fileName: "export.zip", summary: try Summary(plan), choices: plan.choices, progress: start)
        #expect(session.fraction == 0)
        await store.set(savesLeft: 2)
        _ = try? await run()
        session.progress = try #require(await journal.entries.last)
        #expect(abs(session.fraction - 0.9 * 8 / 14) < 0.0001)
        try file.save(session)
        #expect(file.load() == session)

        await store.set()
        session.progress = try await run(from: session.progress)
        #expect(session.fraction == 1)

        session.isBeingRemoved = true
        try file.save(session)
        #expect(file.load()?.isBeingRemoved == true)
        try file.remove()
        #expect(file.load() == nil)
    }
}
