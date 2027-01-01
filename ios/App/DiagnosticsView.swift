import LANternKit
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import ActivityKit

struct DiagnosticsView: View {
    @EnvironmentObject var store: AppStore
    @State private var results: [String] = []
    @State private var busy = false
    @State private var bundle = false
    @State private var document: BackupFile?
    @State private var connectionHint = ""
    @State private var notificationPermission = "Not checked"
    @State private var push: ProxyClient.Diagnostics.Push?

    var body: some View {
        Form {
            Section("Read-only checks") {
                Text("Checks proxy reachability and authentication, printer MQTT, SD card, camera, and APNs setup. No print or motion commands are sent.")
                Button("Run checks") { Task { await run() } }.disabled(busy)
                if busy { ProgressView() }
                Button("Export support bundle") {
                    var data: [String: Any] = ["app": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
                                                "firmware": store.status.firmwareVersion, "printer": store.activePrinter?.display ?? "", "results": results,
                                                "filament": store.status.ams.flatMap(\.trays).map(\.type)]
                    if let job = store.lastSlice { data["slicerFilaments"] = job.filaments; data["slicerPlate"] = job.plate ?? 1 }
                    if let url = URL(string: store.proxyURL) { data["proxyHost"] = url.host ?? "" }
                    if let encoded = try? JSONSerialization.data(withJSONObject: data, options: .prettyPrinted) { document = BackupFile(data: encoded); bundle = true }
                }
            }
            Section("Connection paths") {
                    LabeledContent("Phone → printer MQTT", value: store.connected ? (store.selectedPrinter.flatMap { store.snapshots[$0]?.fresh } == true ? "Connected, fresh" : "Connected, stale") : "Offline")
                    LabeledContent("Phone → proxy", value: store.serviceFailures["Proxy"] ?? (store.serviceChecks["Proxy"] != nil ? "Reachable" : "Not checked"))
                    LabeledContent("Proxy → camera", value: store.serviceFailures["Camera"] ?? (store.serviceChecks["Camera"] != nil ? "Frame received" : "Not checked"))
                    Text("Camera checks read a frame only. No movement, heating or print command is sent.").font(.caption).foregroundStyle(.secondary)
                    if !connectionHint.isEmpty { Text(connectionHint).font(.footnote).foregroundStyle(.orange) }
            }
            Section("Closed-app notifications") {
                LabeledContent("iPhone notifications", value: notificationPermission)
                LabeledContent("Live Activities", value: ActivityAuthorizationInfo().areActivitiesEnabled ? "Enabled" : "Disabled or unavailable")
                if let push {
                    LabeledContent("Proxy APNs", value: push.enabled ? (push.sandbox ? "Configured (sandbox)" : "Configured (production)") : "Not configured")
                    ForEach(["start","update"], id: \.self) { kind in
                        let value = push.kinds[kind]
                        VStack(alignment: .leading) {
                            Text("\(kind.capitalized): \(push.tokens[kind] ?? 0) tokens").font(.headline)
                            if let date = value?.success { Text("Apple last accepted: \(Date(timeIntervalSince1970: date).formatted())").font(.caption) }
                            if let date = value?.failure { Text("Last failure: \(Date(timeIntervalSince1970: date).formatted())").font(.caption).foregroundStyle(.orange) }
                            if let count = value?.invalidatedCount, count > 0 { Text("Invalidated tokens: \(count)").font(.caption).foregroundStyle(.orange) }
                            if let detail = value?.detail { Text(detail).font(.caption).foregroundStyle(.orange) }
                        }
                    }
                    Text(push.guidance).font(.caption).foregroundStyle(.secondary)
                }
                Button("Check iPhone permissions") { Task { await permissions() } }
                Button("Open iPhone settings") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                Text("Apple acceptance does not prove an alert appeared. Reopen LANtern after a token is invalidated; it registers a fresh token when iOS provides one.").font(.caption)
            }
            Section("Hardware verification") {
                NavigationLink("Supervised hardware checklist") { HardwareChecklistView() }
            }
            Section("Service timeline") {
                ForEach(Array(store.serviceChecks.keys).sorted(), id: \.self) { key in
                    if let date = store.serviceChecks[key] { Text("\(key): \(date.formatted(date: .abbreviated, time: .shortened))") }
                }
                ForEach(Array(store.serviceFailures.keys).sorted(), id: \.self) { key in
                    if let error = store.serviceFailures[key] { Text("\(key): \(error)").foregroundStyle(.orange) }
                }
            }
            if !results.isEmpty {
                Section("Results") {
                    ForEach(results, id: \.self) { Text($0).font(.footnote) }
                    Button("Copy diagnostics") { UIPasteboard.general.string = results.joined(separator: "\n") }
                }
            }
        }.navigationTitle("Diagnostics")
            .fileExporter(isPresented: $bundle, document: document, contentType: .json, defaultFilename: "LANtern-support") { _ in }
            .task { await permissions() }
    }

    func permissions() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized: notificationPermission = "Allowed"
        case .provisional, .ephemeral: notificationPermission = "Provisional"
        case .denied: notificationPermission = "Denied"
        case .notDetermined: notificationPermission = "Not requested"
        @unknown default: notificationPermission = "Unknown"
        }
    }

    func run() async {
        busy = true; results = []; defer { busy = false }
        let printer = store.activePrinter?.display ?? "Printer"
        let proxy = store.proxy
        let ip = store.printerIP, code = store.accessCode, serial = store.serial
        results.append("LANtern diagnostics · \(printer)")
        guard let proxy else { results.append("Proxy: no valid URL; set it in Settings."); return }
        do {
            let ok = try await proxy.health(); store.checkService("Proxy", success: ok)
            results.append("Proxy: \(ok ? "reachable" : "unhealthy")")
        } catch { store.checkService("Proxy", success: false, message: safe(error)); results.append("Proxy: \(safe(error))") }
        do {
            _ = try await proxy.profiles()
            results.append("Proxy authentication: OK")
        } catch { results.append("Proxy authentication: \(safe(error))") }
        let snapshot = store.selectedPrinter.flatMap { store.snapshots[$0] }
        if snapshot?.connected == true && snapshot?.fresh == true { results.append("Printer MQTT: connected, recent status") }
        else if snapshot?.connected == true { results.append("Printer MQTT: connected, but status is stale; check printer reports") }
        else { results.append("Printer MQTT: offline; check IP, access code and LAN-only/Developer Mode") }
        connectionHint = snapshot?.connected != true ? "Phone cannot reach printer MQTT. Check local network, IP and access code." :
            snapshot?.fresh != true ? "Printer MQTT connected but stale. Check printer reports; no command is sent by this screen." : ""
        do {
            _ = try await proxy.printerFiles(printerIP: ip, accessCode: code)
            store.checkService("SD card", success: true)
            results.append("SD card: reachable")
        } catch { store.checkService("SD card", success: false, message: safe(error)); results.append("SD card: \(safe(error))") }
        do {
            let ok = try await proxy.cameraCheck(printerIP: ip, accessCode: code)
            store.checkService("Camera", success: ok)
            results.append("Camera: \(ok ? "first frame received" : "no frame")")
        } catch {
            let detail = safe(error)
            let hint = detail.contains("401") || detail.contains("403") ? "Check printer LAN live-view access and the access code." :
                detail.contains("timed out") || detail.contains("timeout") ? "Check proxy-to-printer port 322 and LAN live view." : detail
            store.checkService("Camera", success: false, message: hint); results.append("Camera: \(hint)")
        }
        do {
            let d = try await proxy.diagnostics(serial: serial)
            push = d.push
            results.append("APNs: \(d.apns ? "configured" : "not configured"); \(d.sandbox ? "sandbox" : "production"); tokens start=\(d.startTokens), update=\(d.updateTokens)")
            let detail = d.monitorConnected == true ? "connected" : (d.monitorError.flatMap { $0.isEmpty ? nil : $0 } ?? "configured, waiting for printer")
            results.append("Proxy printer monitor: \(d.monitor ? detail : "not configured; set PRINTER_* on the proxy")")
        } catch { results.append("APNs: \(safe(error))") }
    }

    func safe(_ error: Error) -> String {
        var s = error.localizedDescription
        for secret in [store.accessCode, store.proxyToken] where !secret.isEmpty { s = s.replacingOccurrences(of: secret, with: "[redacted]") }
        return s
    }
}
