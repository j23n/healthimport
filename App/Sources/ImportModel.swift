import Coverage
import Foundation
import HealthExport
import HealthWriter
import ImportPlan
import ImportRun
import Observation
import OSLog
import UIKit

/// The way of an import, from choosing the export to removing everything again.
@MainActor @Observable
final class ImportModel {
    struct Reading: Equatable {
        var name: String
        var fraction = 0.0
        var found: Summary?
    }

    enum Pause: Equatable {
        case byPerson
        /// Health can't be reached, mostly because the iPhone is locked.
        case byHealth
    }

    enum Phase: Equatable {
        case start
        case reading(Reading)
        case review
        case importing
        case paused(Pause)
        case finished
    }

    struct Message: Equatable {
        var title: String
        var text: String
    }

    /// A total as the plan has it and as Health has it.
    struct Comparison: Identifiable, Equatable {
        let type: String
        let unit: String
        let planned, inHealth: Double
        var id: String { type }
        /// An export rounds its values, so small differences are normal.
        var isClose: Bool { abs(planned - inHealth) <= max(1, planned * 0.005) }
    }

    private(set) var phase = Phase.start { didSet { keepAwake() } }
    /// What the export at hand holds.
    private(set) var overview: Overview?
    /// What it holds in the chosen month, or all of it.
    var summary: Summary? { overview?[choices.month] }
    /// The import that is running, stopped or finished.
    private(set) var session: ImportSession?
    var choices = ImportPlan.Choices() { didSet { undecided = [] } }
    /// How far the export is read again before a stopped import goes on.
    private(set) var preparing: Double?
    private(set) var comparisons: [Comparison] = []
    private(set) var isRemoving = false { didSet { keepAwake() } }
    /// How many records are gone, while they are being removed.
    private(set) var removed = 0
    /// While Health's permission sheet is open or on its way.
    private(set) var isAsking = false
    /// Types that Health didn't ask about. The person decides whether to go on without them.
    private(set) var undecided: [String] = []
    private(set) var message: Message?
    var showsMessage: Bool {
        get { message != nil }
        set { if !newValue { message = nil } }
    }

    let sample: URL?
    private let place: Place
    private let file: SessionFile
    private let coverage: Coverage?
    private let health: HealthKitStore?
    private var plan: ImportPlan?
    private var task: Task<Void, Never>?
    private let log = Logger(subsystem: "com.j23n.healthimport", category: "import")

    init(place: Place) {
        self.place = place
        sample = place.sample
        file = SessionFile(folder: place.folder)
        coverage = try? Coverage.bundled()
        health = HealthKitStore.isAvailable ? coverage.map { HealthKitStore(coverage: $0) } : nil
        session = file.load()
        if session?.isBeingRemoved == true {
            message = Message(title: "Not everything was removed", text: "The app was stopped on the way. Tap the three dots at the top, then remove everything again.")
        } else if let session, !session.isFinished {
            phase = .paused(.byPerson)
        }
    }

    var isHealthAvailable: Bool { health != nil }

    /// Health can't be reached once the iPhone locks itself.
    private func keepAwake() {
        UIApplication.shared.isIdleTimerDisabled = phase == .importing || isRemoving
    }

    // MARK: Reading

    func open(_ url: URL) {
        guard let coverage, isHealthAvailable, phase == .start || phase == .review else { return }
        let name = url.lastPathComponent
        phase = .reading(Reading(name: name))
        task = Task {
            do {
                try await place.copy(url)
                for try await step in ExportReader.read(place.export, coverage) {
                    switch step {
                    case .progress(let fraction, let found):
                        phase = .reading(Reading(name: name, fraction: fraction, found: found))
                    case .done(let plan, let overview):
                        self.plan = plan
                        self.overview = overview
                        fileName = name
                        choices = .init()
                        // The same record has another identifier under the other choice, so a second import would double it.
                        choices.keepsEveryDevice = session?.choices.keepsEveryDevice ?? false
                        phase = .review
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                log.error("Reading failed: \(String(describing: type(of: error)), privacy: .public)")
                startOver()
                message = Self.message(for: error)
            }
        }
    }

    private var fileName = "export.zip"

    /// Forgets the export. A finished import stays known.
    func startOver() {
        task?.cancel()
        isAsking = false
        undecided = []
        plan = nil
        place.removeExport()
        overview = nil
        phase = .start
    }

    private static func message(for error: any Error) -> Message {
        switch error {
        case ExportError.notAnExport:
            Message(title: "This isn't a Health export", text: "Choose the zip file that Health made with Export All Health Data.")
        case is ExportError:
            Message(title: "The export can't be read", text: "The file is damaged or incomplete. Export it again on the iPhone that has your data.")
        default:
            Message(title: "The file can't be opened", text: error.localizedDescription)
        }
    }

    // MARK: Writing

    /// Asks for permission, then starts. Stops at the review when Health left something out.
    func confirm() {
        guard let health, let summary, phase == .review, !isAsking else { return }
        let types = summary.restoredTypes(choices)
        isAsking = true
        task = Task {
            defer { isAsking = false }
            do {
                try await health.requestPermission(for: types)
            } catch {
                message = Message(title: "Health didn't ask for permission", text: error.localizedDescription)
                return
            }
            guard phase == .review else { return }
            var isAnyAllowed = false
            for type in types {
                if await health.canSave(type) { isAnyAllowed = true }
            }
            let undecided = health.undecided(of: types)
            if !isAnyAllowed {
                message = Message(title: "Nothing is allowed", text: "Health Import may not write to Health. To change that, open Health, tap your picture, then Apps.")
            } else if undecided.isEmpty {
                start()
            } else {
                self.undecided = undecided.map(TypeName.readable).sorted()
            }
        }
    }

    func start() {
        guard let plan, let summary, phase == .review else { return }
        self.plan?.choices = choices
        undecided = []
        session = ImportSession(fileName: fileName, summary: summary, choices: choices, progress: ImportProgress(export: plan.export.fingerprint))
        goOn()
    }

    /// Starts writing, or goes on where it stopped.
    func goOn() {
        guard let health, let coverage, let session, !session.isFinished, phase != .importing else { return }
        phase = .importing
        task = Task {
            do {
                if plan == nil {
                    preparing = 0
                    defer { preparing = nil }
                    for try await step in ExportReader.read(place.export, coverage, withOverview: false) {
                        switch step {
                        case .progress(let fraction, _): preparing = fraction
                        case .done(let plan, _):
                            self.plan = plan
                            self.plan?.choices = session.choices
                        }
                    }
                }
                guard let plan else { throw CancellationError() }
                let progress = try await Importer(store: health).run(plan, from: session.progress) { try await self.note($0) }
                try finish(progress)
            } catch SaveError.unavailable {
                phase = .paused(.byHealth)
            } catch is CancellationError {
                phase = .paused(.byPerson)
            } catch {
                log.error("Import stopped: \(String(describing: type(of: error)), privacy: .public)")
                phase = .paused(.byPerson)
                message = Self.message(for: error)
            }
        }
    }

    func pause() {
        task?.cancel()
    }

    func didBecomeActive() {
        if phase == .paused(.byHealth) { goOn() }
    }

    private func note(_ progress: ImportProgress) throws {
        session?.progress = progress
        if let session { try file.save(session) }
    }

    private func finish(_ progress: ImportProgress) throws {
        session?.progress = progress
        session?.isFinished = true
        if let session { try file.save(session) }
        plan = nil
        overview = nil
        place.removeExport()
        phase = .finished
    }

    // MARK: Afterwards

    func showResult() {
        if session?.isFinished == true { phase = .finished }
    }

    func close() {
        phase = .start
    }

    /// Adds up what Health has from this app, for the types a person knows best. Only for those that were written in full.
    func compare() async {
        comparisons = []
        guard let health, let session, session.isFinished, !session.choices.leftOut.contains(.activity) else { return }
        for type in ["HKQuantityTypeIdentifierStepCount", "HKQuantityTypeIdentifierDistanceWalkingRunning", "HKQuantityTypeIdentifierActiveEnergyBurned"] {
            guard !session.progress.incomplete.contains(type), let count = session.summary.types[type] else { continue }
            let totals = session.choices.keepsEveryDevice ? count.total : count.restoredTotal
            // An export has one unit for each type.
            guard totals.count == 1, let (unit, planned) = totals.first, let inHealth = await health.total(of: type, unit: unit, startingIn: session.choices.month == nil ? nil : session.summary.starts) else { continue }
            comparisons.append(Comparison(type: type, unit: unit, planned: planned, inHealth: inHealth))
        }
    }

    func removeEverything() {
        guard let health, !isRemoving else { return }
        let running = task
        running?.cancel()
        isRemoving = true
        removed = 0
        Task {
            defer { isRemoving = false }
            // A batch that is being saved has to be in Health before it can be removed.
            await running?.value
            do {
                // The import can't go on from here, not even when the app is stopped before everything is gone.
                session?.isBeingRemoved = true
                if let session { try file.save(session) }
                startOver()
                let removed = try await health.removeAll { count in await MainActor.run { self.removed = count } }
                try file.remove()
                session = nil
                message = removed == 0
                    ? Message(title: "Nothing to remove", text: "Health has no records from this app.")
                    : Message(title: "Removed", text: "\(removed.formatted()) records are gone from Health. Everything else is as it was.")
            } catch {
                message = Message(
                    title: "Not everything was removed",
                    text: "\(removed.formatted()) records are gone. Keep the iPhone unlocked with the app open, then remove everything again. \(error.localizedDescription)"
                )
            }
        }
    }
}
