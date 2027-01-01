import SwiftUI
import WatchConnectivity
import WidgetKit

@main struct LANternWatchApp: App {
    @StateObject private var state = WatchState()
    var body: some Scene { WindowGroup { WatchView().environmentObject(state) } }
}

final class WatchState: NSObject, ObservableObject, WCSessionDelegate {
    @Published var name = "LANtern"
    @Published var state = "Open LANtern on iPhone"
    @Published var percent = 0
    override init() { super.init(); if WCSession.isSupported() { WCSession.default.delegate = self; WCSession.default.activate() } }
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) { update(applicationContext) }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) { update(userInfo) }
    private func update(_ values: [String: Any]) {
        DispatchQueue.main.async {
            self.name = values["name"] as? String ?? self.name
            self.state = values["state"] as? String ?? self.state
            self.percent = values["percent"] as? Int ?? self.percent
            UserDefaults(suiteName: "group.com.cwardcode.lantern")?.set(values, forKey: "watch")
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}

struct WatchView: View {
    @EnvironmentObject var state: WatchState
    var body: some View {
        VStack(spacing: 8) {
            Text(state.name).font(.headline).lineLimit(2)
            Text(state.state).font(.caption)
            Text("\(state.percent)%").font(.title2.weight(.bold))
            Text("Read-only · use iPhone for controls").font(.caption2).foregroundStyle(.secondary)
        }
    }
}
