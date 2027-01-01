import Foundation

public struct PrintRecovery: Equatable, Sendable {
    public let title: String
    public let confirmed: String
    public let unknown: String
    public let steps: [String]
    public let canReviewResume: Bool

    public static func guidance(_ record: PrintRecord, status: PrinterStatus, connected: Bool, fresh: Bool) -> Self {
        let matching = !status.jobName.isEmpty && status.jobName == record.title
        let confirmed = record.started == nil ? "No printer confirmation that this job started." :
            "Printer confirmed this job started. Last recorded progress: \(record.progress)%\(record.lastLayer > 0 ? ", layer \(record.lastLayer)\(record.lastTotalLayers > 0 ? " of \(record.lastTotalLayers)" : "")" : "")."
        if !connected || !fresh {
            return .init(title: "Connection interrupted", confirmed: confirmed,
                         unknown: "The current printer state and final outcome are unknown until fresh telemetry returns.",
                         steps: ["Check that the printer is powered and reachable.", "Inspect the touchscreen before deciding whether to resume or retry.",
                                 "LANtern will not resume or start a job automatically."], canReviewResume: false)
        }
        if matching && status.isPaused {
            return .init(title: "Printer reports paused", confirmed: confirmed,
                         unknown: "LANtern cannot determine whether the model is still attached or safe to continue.",
                         steps: ["Check the printer screen and any HMS alert.", "Inspect adhesion, filament path and obstructions without reaching into a hot printer.",
                                 "Use Resume only after confirming the printer’s recovery prompt and physical state."], canReviewResume: true)
        }
        if matching && status.gcodeState == "FAILED" {
            return .init(title: "Printer reports failed", confirmed: confirmed,
                         unknown: "The physical cause and any usable filament amount are not known.",
                         steps: ["Read the printer’s error and check the model.", "Record actual usage in History if the estimate is wrong.",
                                 "Review saved settings before deliberately retrying."], canReviewResume: false)
        }
        if matching && status.isPrinting {
            return .init(title: "Printer reports this job active", confirmed: confirmed,
                         unknown: "Any gap in earlier telemetry is still unknown.",
                         steps: ["Verify the current job on the printer screen.", "Do not send a second start request."], canReviewResume: false)
        }
        if !status.jobName.isEmpty && !matching && (status.isPrinting || status.isPaused) {
            return .init(title: "A different job is active", confirmed: confirmed,
                         unknown: "The previous job’s outcome could not be confirmed.",
                         steps: ["Check the printer screen for the current job.", "Review History before retrying the previous job."], canReviewResume: false)
        }
        return .init(title: "Outcome not confirmed", confirmed: confirmed,
                     unknown: "An idle printer or an old job name does not prove how the print ended.",
                     steps: ["Check the printer screen and model.", "If a power-loss recovery prompt is present, follow the printer’s instructions.",
                             "LANtern does not implement automatic power-loss resume."], canReviewResume: false)
    }
}
