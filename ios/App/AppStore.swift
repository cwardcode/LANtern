import CocoaMQTT
import Foundation
import LANternKit
import Security
import UserNotifications

/// Holds connection settings and the live printer state.
@MainActor
final class AppStore: ObservableObject {
    @Published var status = PrinterStatus()
    @Published var connected = false
    @Published var lastError: String?

    @Published var printerIP = UserDefaults.standard.string(forKey: "ip") ?? ""
    @Published var serial = UserDefaults.standard.string(forKey: "serial") ?? ""
    @Published var proxyURL = UserDefaults.standard.string(forKey: "proxy") ?? "http://homeassistant.local:8787"
    @Published var showNSFW = UserDefaults.standard.bool(forKey: "nsfw") {
        didSet { UserDefaults.standard.set(showNSFW, forKey: "nsfw") }
    }
    @Published var accessCode = Keychain.get("accessCode") ?? ""
    @Published var proxyToken = Keychain.get("proxyToken") ?? ""

    private var mqtt: CocoaMQTT?

    var proxy: ProxyClient? {
        URL(string: proxyURL).map { ProxyClient(baseURL: $0, token: proxyToken) }
    }

    func saveSettings() {
        UserDefaults.standard.set(printerIP, forKey: "ip")
        UserDefaults.standard.set(serial, forKey: "serial")
        UserDefaults.standard.set(proxyURL, forKey: "proxy")
        Keychain.set("accessCode", accessCode)
        Keychain.set("proxyToken", proxyToken)
    }

    func connect() {
        mqtt?.disconnect()
        guard !printerIP.isEmpty, !accessCode.isEmpty else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        let c = CocoaMQTT(clientID: "lantern-\(UUID().uuidString.prefix(8))", host: printerIP, port: 8883)
        c.username = "bblp"
        c.password = accessCode
        c.enableSSL = true
        c.allowUntrustCACertificate = true  // printer presents a self-signed certificate
        c.keepAlive = 30
        c.autoReconnect = true
        c.didReceiveTrust = { _, _, completion in completion(true) }
        c.didConnectAck = { [weak self] client, ack in
            Task { @MainActor in
                guard let self else { return }
                self.connected = ack == .accept
                if ack == .accept {
                    client.subscribe(self.serial.isEmpty ? "device/+/report" : "device/\(self.serial)/report")
                    self.send(PrinterCommand.pushAll())
                } else {
                    self.lastError = "Connection refused: check the access code"
                }
            }
        }
        c.didDisconnect = { [weak self] _, _ in Task { @MainActor in self?.connected = false } }
        c.didReceiveMessage = { [weak self] _, msg, _ in
            guard let obj = try? JSONSerialization.jsonObject(with: Data(msg.payload)) as? [String: Any] else { return }
            let topicSerial = msg.topic.split(separator: "/").dropFirst().first.map(String.init)
            Task { @MainActor in
                guard let self else { return }
                if self.serial.isEmpty, let topicSerial {
                    // Learned from the wildcard subscription; persist it and request a full status push.
                    self.serial = topicSerial
                    UserDefaults.standard.set(topicSerial, forKey: "serial")
                    self.send(PrinterCommand.pushAll())
                }
                let before = self.status.gcodeState
                self.status.apply(report: obj)
                self.notifyIfNeeded(from: before, to: self.status.gcodeState)
            }
        }
        mqtt = c
        _ = c.connect()
    }

    private func notifyIfNeeded(from old: String, to new: String) {
        guard old != new else { return }
        let text: (String, String)?
        switch (old, new) {
        case ("RUNNING", "FINISH"): text = ("Print finished", status.jobName)
        case (_, "FAILED"): text = ("Print failed", status.jobName)
        case ("RUNNING", "PAUSE"): text = ("Print paused", "Your printer needs attention.")
        default: text = nil
        }
        guard let (title, body) = text else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func send(_ message: [String: Any]) {
        let data = PrinterCommand.data(message)
        guard let s = String(data: data, encoding: .utf8) else { return }
        guard !serial.isEmpty else { return }
        mqtt?.publish("device/\(serial)/request", withString: s, qos: .qos1)
    }
}

enum Keychain {
    static func set(_ key: String, _ value: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
        guard !value.isEmpty else { return }
        SecItemAdd(q.merging([kSecValueData as String: Data(value.utf8)]) { $1 } as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key,
                                kSecReturnData as String: true]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}
