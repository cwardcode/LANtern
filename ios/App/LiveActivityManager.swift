import ActivityKit
import Foundation
import LANternKit
import WidgetKit

/// Keeps a Live Activity and the home-screen widget in sync with the printer. The app updates them while it runs;
/// with an APNs key configured, the proxy keeps the Live Activity current after that using the registered tokens.
@MainActor
final class LiveActivityManager {
    private typealias PrintActivity = Activity<PrintActivityAttributes>

    var register: ((_ kind: String, _ token: String) async -> Void)?
    private var tokens: [String: String] = [:]
    private var watched = Set<String>()

    func observe() {
        PrintActivity.activities.forEach(watch)
        Task { [weak self] in
            for await activity in PrintActivity.activityUpdates { self?.watch(activity) }
        }
        if #available(iOS 17.2, *) {
            Task { [weak self] in
                for await token in PrintActivity.pushToStartTokenUpdates { await self?.send("start", token) }
            }
        }
    }

    func resendTokens() {
        for (kind, token) in tokens { Task { await register?(kind, token) } }
    }

    private func watch(_ activity: PrintActivity) {
        guard watched.insert(activity.id).inserted else { return }
        Task { [weak self] in
            for await token in activity.pushTokenUpdates { await self?.send("update", token) }
        }
    }

    private func send(_ kind: String, _ data: Data) async {
        let token = data.map { String(format: "%02x", $0) }.joined()
        tokens[kind] = token
        await register?(kind, token)
    }

    func update(_ s: PrinterStatus) {
        writeSnapshot(s)
        let state = PrintActivityAttributes.ContentState(percent: s.percent, remainingMinutes: s.remainingMinutes,
                                                         state: s.gcodeState, layer: s.layer, totalLayers: s.totalLayers)
        let live = PrintActivity.activities.filter { $0.activityState == .active || $0.activityState == .stale }
        if s.isPrinting || s.isPaused {
            if let activity = live.first {
                Task { await activity.update(.init(state: state, staleDate: nil)) }
                for extra in live.dropFirst() { Task { await extra.end(nil, dismissalPolicy: .immediate) } }
            } else if ActivityAuthorizationInfo().areActivitiesEnabled {
                let attributes = PrintActivityAttributes(jobName: s.jobName.isEmpty ? "Print" : s.jobName)
                let content = ActivityContent(state: state, staleDate: nil)
                // Without the push entitlement (free developer accounts) fall back to app-only updates.
                let activity = (try? PrintActivity.request(attributes: attributes, content: content, pushType: .token))
                    ?? (try? PrintActivity.request(attributes: attributes, content: content))
                if let activity { watch(activity) }
            }
        } else {
            for activity in live {
                Task { await activity.end(.init(state: state, staleDate: nil), dismissalPolicy: .after(.now + 600)) }
            }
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
