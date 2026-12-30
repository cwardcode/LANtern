import ActivityKit
import Foundation
import LANternKit
import WidgetKit

/// Keeps a Live Activity and the home-screen widget in sync with the printer. Updates happen while the app is running.
@MainActor
final class LiveActivityManager {
    private var activity: Activity<PrintActivityAttributes>?

    func update(_ s: PrinterStatus) {
        writeSnapshot(s)
        let state = PrintActivityAttributes.ContentState(percent: s.percent, remainingMinutes: s.remainingMinutes,
                                                         state: s.gcodeState, layer: s.layer, totalLayers: s.totalLayers)
        if s.isPrinting || s.isPaused {
            if let activity {
                Task { await activity.update(.init(state: state, staleDate: nil)) }
            } else if ActivityAuthorizationInfo().areActivitiesEnabled {
                activity = try? Activity.request(attributes: .init(jobName: s.jobName.isEmpty ? "Print" : s.jobName),
                                                 content: .init(state: state, staleDate: nil))
            }
        } else if let activity {
            self.activity = nil
            Task { await activity.end(.init(state: state, staleDate: nil), dismissalPolicy: .after(.now + 600)) }
        }
    }

    private func writeSnapshot(_ s: PrinterStatus) {
        let snap = WidgetSnapshot(state: s.gcodeState, jobName: s.jobName, percent: s.percent,
                                  remainingMinutes: s.remainingMinutes, nozzle: s.nozzle, bed: s.bed, updated: Date())
        guard let d = UserDefaults(suiteName: WidgetSnapshot.groupID()),
              let data = try? JSONEncoder().encode(snap) else { return }
        d.set(data, forKey: WidgetSnapshot.groupKey)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
