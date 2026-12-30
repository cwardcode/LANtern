import CocoaMQTT
import Foundation
import LANternKit
import Security

/// Holds connection settings and the live printer state.
@MainActor
final class AppStore: ObservableObject {
    @Published var status = PrinterStatus()
    @Published var connected = false
    @Published var lastError: String?

    @Published var printerIP = UserDefaults.standard.string(forKey: "ip") ?? ""
    @Published var serial = UserDefaults.standard.string(forKey: "serial") ?? ""
    @Published var proxyURL = UserDefaults.standard.string(forKey: "proxy") ?? "http://homeassistant.local:8787"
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
        guard !printerIP.isEmpty, !serial.isEmpty else { return }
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
                    client.subscribe("device/\(self.serial)/report")
                    self.send(PrinterCommand.pushAll())
                } else {
                    self.lastError = "Connection refused: check the access code"
                }
            }
        }
        c.didDisconnect = { [weak self] _, _ in Task { @MainActor in self?.connected = false } }
        c.didReceiveMessage = { [weak self] _, msg, _ in
            guard let obj = try? JSONSerialization.jsonObject(with: Data(msg.payload)) as? [String: Any] else { return }
            Task { @MainActor in self?.status.apply(report: obj) }
        }
        mqtt = c
        _ = c.connect()
    }

    func send(_ message: [String: Any]) {
        let data = PrinterCommand.data(message)
        guard let s = String(data: data, encoding: .utf8) else { return }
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
