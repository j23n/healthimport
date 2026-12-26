import Coverage
import Foundation
import HealthExport
import ImportPlan

/// Reads an export away from the main actor.
enum ExportReader {
    enum Step: Sendable {
        /// From 0 to 1, with what was found so far.
        case progress(Double, Summary?)
        case done(ImportPlan, Summary)
    }

    /// Reads it twice: for the plan and for the summary. Once is enough when the summary is known.
    static func read(_ url: URL, _ coverage: Coverage, summary known: Summary? = nil) -> AsyncThrowingStream<Step, any Error> {
        // Only the newest step matters, and the last one is always kept.
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task.detached(priority: .userInitiated) {
                do {
                    let share = known == nil ? 0.5 : 1
                    let plan = try ImportPlan(export: HealthExport(url: url), coverage: coverage) { fraction in
                        try Task.checkCancellation()
                        continuation.yield(.progress(fraction * share, nil))
                    }
                    let summary = try known ?? Summary(plan) { fraction, found in
                        try Task.checkCancellation()
                        continuation.yield(.progress(0.5 + fraction / 2, found))
                    }
                    continuation.yield(.done(plan, summary))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
