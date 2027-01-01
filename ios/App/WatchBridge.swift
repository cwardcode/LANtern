import Foundation
import WatchConnectivity

final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()
    private override init() { super.init(); if WCSession.isSupported() { WCSession.default.delegate = self; WCSession.default.activate() } }
    func send(name: String, state: String, percent: Int) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isPaired else { return }
        let value: [String: Any] = ["name": name, "state": state, "percent": percent]
        try? session.updateApplicationContext(value)
    }
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
