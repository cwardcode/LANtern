import LANternKit
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var store: AppStore
    @State private var confirmStop = false
    @State private var tempEdit: TempTarget?
    @State private var showTools = false
    @State private var skipping = false
    @State private var retry: PrintRecord?
    @State private var usage: PrintRecord?
    @State private var setup = false
    @State private var recovery: PrintRecord?
    @State private var firstLayer: PrintRecord?
    @State private var hmsHistory = false
    @State private var timeline = false
    @State private var dashboardSettings = false

    enum TempTarget: String, Identifiable {
        case nozzle, bed
        var id: String { rawValue }
    }

    var telemetryAge: String? {
        let now = store.heartbeat
        guard let id = store.selectedPrinter, let received = store.snapshots[id]?.received else { return nil }
        let age = max(0, Int(now.timeIntervalSince(received)))
        return age < 60 ? "Updated \(age)s ago" : "Last update \(age / 60)m ago"
    }

    var s: PrinterStatus { store.status }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let error = store.saveError {
                        Card(title: "Saved data needs attention", icon: "exclamationmark.triangle") {
                            Text(error).font(.footnote).foregroundStyle(.orange)
                        }
                    }
                    if !store.connected { connectionBanner }
                    if store.connected, let age = telemetryAge {
                        Text(age).font(.caption).foregroundStyle(store.selectedPrinter.flatMap { store.snapshots[$0]?.fresh } == true ? Color.secondary : .orange)
                    }
                    if store.printers.count > 1 {
                        Card(title: "Printers", icon: "printer.fill") {
                            ForEach(store.printers) { p in
                                Button { store.select(p) } label: {
                                    HStack {
                                        Text(p.display)
                                        Spacer()
                                        Text(store.health(p.id)).font(.caption)
                                        if p.id == store.selectedPrinter { Image(systemName: "checkmark") }
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    ForEach(store.dashboardCards) { card in
                        switch card {
                        case .job: jobCard
                        case .camera: CameraCard().id(store.selectedPrinter)
                        case .temperatures: temperatureCard
                        case .controls: controlsCard
                        case .activeSpool:
                            if let tray = store.status.ams.flatMap(\.trays).first(where: { $0.id == store.status.activeTray }) {
                                Card(title: "Active spool", icon: "square.stack.3d.up") { Text("\(tray.type) · slot \(tray.trayId + 1)") }
                            }
                            if let active = s.ams.flatMap(\.trays).first(where: { $0.id == s.activeTray }),
                               let spool = store.scopedInventory.spool(inSlot: active.id) {
                                Text("Spool: \(spool.name) · \(spool.weightConfidence)").font(.caption).foregroundStyle(.secondary)
                            }
                        case .alerts: if !s.hms.isEmpty { alertsCard }
                        }
                    }
                    if let record = store.pendingFirstLayer {
                        Card(title: "First layer ready to review", icon: "camera") {
                            Text(record.title)
                            Button("Review first layer") { firstLayer = record }.buttonStyle(.borderedProminent)
                        }
                    }
                    if let id = store.selectedPrinter, let reading = store.sensorReadings[id] {
                        Card(title: "Room sensor", icon: "thermometer") {
                            if let value = reading.temperature { Text("Temperature: \(value, specifier: "%.1f")°") }
                            if let value = reading.humidity { Text("Humidity: \(value, specifier: "%.0f")%") }
                        }
                    }
                    if let record = store.recoveryRecord {
                        Card(title: "Interrupted print", icon: "exclamationmark.triangle") {
                            Text(record.title).font(.subheadline.weight(.semibold))
                            Text("Review what was confirmed and what to check before retrying.").font(.footnote)
                            Button("Review recovery") { recovery = record }.buttonStyle(.bordered).accessibilityHint("Opens guidance; does not send printer commands")
                        }
                    }
                    if let hint = store.status.recoveryHint, store.status.isPaused || store.status.gcodeState == "FAILED" {
                        Card(title: "What to check", icon: "exclamationmark.triangle") {
                            Text(hint).font(.subheadline)
                            if let record = store.history.first(where: { ($0.title == s.jobName || s.jobName.isEmpty) && $0.state == .failed }) {
                                Button("Review filament usage") { usage = record }.buttonStyle(.bordered)
                                Button("Retry with saved settings") { retry = record }.buttonStyle(.borderedProminent)
                            }
                            if s.isPaused && s.stage == 6 {
                                Card(title: "Filament runout", icon: "exclamationmark.triangle") {
                                    let alternatives = Runout.alternatives(s.activeTray, status: s)
                                    if alternatives.isEmpty { Text("No matching loaded AMS slot found. Inspect the spool and filament path before resuming.") }
                                    ForEach(alternatives) { tray in
                                        Text("AMS \(tray.amsId + 1) · slot \(tray.trayId + 1): \(tray.type) \(tray.colorHex) \(tray.remain >= 0 ? "(\(tray.remain)%)" : "")")
                                            .font(.footnote)
                                    }
                                    Text("LANtern does not change the running job’s filament mapping automatically. Check the printer’s refill prompt before resuming.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    optionsLink
                }
                .padding()
            }
            .screenBackground()
            .navigationTitle(store.activePrinter?.display ?? "Printer")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showTools = true } label: { Image(systemName: "wrench.and.screwdriver") }.accessibilityLabel("Printer tools")
                }
                ToolbarItem(placement: .topBarTrailing) { StatusPill(text: stateLabel, color: stateColor) }
                ToolbarItem(placement: .topBarTrailing) { Menu {
                    Button("Printer timeline") { timeline = true }
                    Button("Customize dashboard") { dashboardSettings = true }
                } label: { Label("Dashboard options", systemImage: "ellipsis.circle") } }
            }
            .sheet(isPresented: $showTools) { ToolsView() }
            .sheet(isPresented: $skipping) { SkipObjectsSheet() }
            .sheet(item: $retry) { ReprintSheet(record: $0) }
            .sheet(item: $usage) { UsageSheet(record: $0) }
            .sheet(isPresented: $setup) { SettingsView() }
            .sheet(item: $recovery) { record in NavigationStack { RecoveryView(record: record) } }
            .sheet(item: $firstLayer) { record in NavigationStack { FirstLayerView(record: record) } }
            .sheet(isPresented: $hmsHistory) { NavigationStack { HMSHistoryView() } }
            .sheet(isPresented: $timeline) { NavigationStack { TimelineViewScreen() } }
            .sheet(isPresented: $dashboardSettings) { NavigationStack { DashboardSettingsView() } }
            .task {
                if !store.connected { store.connect() }; store.connectAll()
                #if DEBUG
                if ProcessInfo.processInfo.environment["LANTERN_DOCS_RECOVERY"] == "1" { recovery = store.recoveryRecord }
                #endif
            }
            .confirmationDialog("Stop this print?", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("Stop print", role: .destructive) { store.send(PrinterCommand.stop()) }
            }
            .sheet(item: $tempEdit) { TempSheet(target: $0) }
        }
    }

    var stateLabel: String {
        guard store.connected else { return "Offline" }
        if !store.hasPrinterStatus { return "Waiting" }
        if let id = store.selectedPrinter, store.snapshots[id]?.fresh == false { return "Stale" }
        switch s.gcodeState {
        case "RUNNING": return "Printing"
        case "PAUSE": return "Paused"
        case "PREPARE": return "Preparing"
        case "FINISH": return "Finished"
        case "FAILED": return "Failed"
        default: return "Idle"
        }
    }

    var stateColor: Color {
        guard store.connected else { return .gray }
        switch s.gcodeState {
        case "RUNNING", "PREPARE": return .accentGreen
        case "PAUSE": return .orange
        case "FAILED": return .red
        default: return .blue
        }
    }

    var connectionBanner: some View {
        Card {
            HStack {
                Image(systemName: "wifi.exclamationmark").font(.title2).foregroundStyle(.orange)
                VStack(alignment: .leading) {
                    Text(store.printerIP.isEmpty ? "No printer set up" : "Can't reach printer").font(.headline)
                    Text(store.lastError ?? "Open Settings to add your printer's IP, serial and access code.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let id = store.selectedPrinter, let telemetry = store.proxyTelemetry[id] {
                        Text("Proxy monitor: \(telemetry.state) · \(telemetry.job.isEmpty ? "No job name" : telemetry.job)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if !store.printerIP.isEmpty { Button("Retry") { store.connect() }.buttonStyle(.borderedProminent) }
                else { Button("Set up") { setup = true }.buttonStyle(.borderedProminent) }
            }
        }
    }

    var jobCard: some View {
        Card {
            HStack(spacing: 20) {
                ProgressRing(value: s.displayedPercent.map { Double($0) / 100 }, tint: stateColor).frame(width: 130, height: 130)
                VStack(alignment: .leading, spacing: 8) {
                    Text(s.jobName.isEmpty ? "No active job" : s.jobName).font(.headline).lineLimit(2)
                    if let stage = s.stageName { Text(stage).font(.subheadline.weight(.semibold)).foregroundStyle(stateColor) }
                    if s.jobDetailsAvailable {
                        if s.displayedRemainingMinutes != nil { Label(remaining, systemImage: "clock").font(.subheadline).foregroundStyle(.secondary) }
                        if let layers = s.displayedLayers {
                            Label(layers, systemImage: "square.3.layers.3d")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } else if !s.jobName.isEmpty {
                        Text("No active job").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            if s.isPrinting || s.isPaused {
                HStack(spacing: 12) {
                    if s.isPaused {
                        actionButton("Resume", "play.fill", .accentGreen) { store.send(PrinterCommand.resume()) }
                    } else {
                        actionButton("Pause", "pause.fill", .orange) { store.send(PrinterCommand.pause()) }
                    }
                    actionButton("Stop", "stop.fill", .red) { confirmStop = true }
                }
                Button { skipping = true } label: {
                    Label("Skip objects", systemImage: "square.slash").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    var remaining: String {
        let m = s.remainingMinutes
        guard s.jobDetailsAvailable, m > 0 else { return "—" }
        let eta = Date().addingTimeInterval(Double(m) * 60).formatted(date: .omitted, time: .shortened)
        return "\(m / 60)h \(m % 60)m · done \(eta)"
    }

    func actionButton(_ title: String, _ icon: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).frame(maxWidth: .infinity).padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent).tint(tint)
        .comfortableTap()
        .accessibilityLabel(title)
        .accessibilityHint(title == "Stop" ? "Opens a confirmation before stopping" : "Sends a printer command")
    }

    var temperatureCard: some View {
        Card(title: "Temperatures", icon: "thermometer.medium") {
            HStack(spacing: 12) {
                tempTile("Nozzle", s.nozzle, s.nozzleTarget, "flame.fill", .orange) { tempEdit = .nozzle }
                tempTile("Bed", s.bed, s.bedTarget, "square.fill", .red) { tempEdit = .bed }
                tempTile("Chamber", s.chamber, nil, "cube.transparent", .teal, nil)
            }
        }
    }

    func tempTile(_ name: String, _ cur: Double, _ target: Double?, _ icon: String, _ tint: Color,
                  _ tap: (() -> Void)?) -> some View {
        Button { tap?() } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).foregroundStyle(tint)
                Text(String(format: "%.0f°", cur)).font(.title3.weight(.bold).monospacedDigit())
                Text(target.map { $0 > 0 ? String(format: "→ %.0f°", $0) : name } ?? name)
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain).disabled(tap == nil)
    }

    var controlsCard: some View {
        Card(title: "Controls", icon: "slider.horizontal.3") {
            Picker("Speed", selection: Binding(get: { s.speedLevel }, set: { store.send(PrinterCommand.speed(level: $0)) })) {
                Text("Silent").tag(1); Text("Standard").tag(2); Text("Sport").tag(3); Text("Ludicrous").tag(4)
            }
            .pickerStyle(.segmented)

            Toggle(isOn: Binding(get: { s.chamberLight }, set: { store.send(PrinterCommand.chamberLight(on: $0)) })) {
                Label("Chamber light", systemImage: "lightbulb.fill")
            }

            Divider()
            fanRow("Part cooling", "fanblades.fill", 1, s.partFan)
            fanRow("Auxiliary", "wind", 2, s.auxFan)
            fanRow("Chamber", "fan.fill", 3, s.chamberFan)
            Divider()
            Button { store.send(PrinterCommand.home()) } label: {
                Label("Home all axes", systemImage: "house.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).disabled(s.isPrinting)
        }
    }

    func fanRow(_ name: String, _ icon: String, _ fan: Int, _ value: Int) -> some View {
        HStack {
            Label(name, systemImage: icon)
            Spacer()
            Text("\(value)%").foregroundStyle(.secondary).monospacedDigit()
            Menu {
                ForEach([0, 25, 50, 75, 100], id: \.self) { p in
                    Button("\(p)%") { store.send(PrinterCommand.fan(fan, percent: p)) }
                }
            } label: { Image(systemName: "chevron.up.chevron.down").font(.footnote) }
        }
    }

    var optionsLink: some View {
        NavigationLink { PrinterOptionsView() } label: {
            Card {
                HStack {
                    Label("Printer options", systemImage: "switch.2").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    var alertsCard: some View {
        Card(title: "Alerts", icon: "exclamationmark.triangle.fill") {
            ForEach(s.hms.indices, id: \.self) { i in HMSRow(entry: s.hms[i]) }
            Button("Alert history") { hmsHistory = true }.buttonStyle(.bordered)
        }
    }
}

/// One HMS error with a plain-English explanation fetched from the proxy.
private struct HMSRow: View {
    @EnvironmentObject var store: AppStore
    let entry: HMSEntry
    @State private var info: ProxyClient.HMSInfo?
    @State private var lookupFailed = false
    @State private var guidance = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(info?.message ?? (lookupFailed ? "No description available. Open the Bambu guide for this code." : "Looking up…")).font(.subheadline)
            if let info, let url = URL(string: info.wiki) {
                Link(info.ecode, destination: url).font(.caption.monospaced())
            } else {
                let e = String(format: "%08X%08X", entry.attr, entry.code)
                let parts = stride(from: 0, to: e.count, by: 4).map { i in
                    let start = e.index(e.startIndex, offsetBy: i); return String(e[start..<e.index(start, offsetBy: 4)])
                }.joined(separator: "_")
                if let url = URL(string: "https://wiki.bambulab.com/en/x1/troubleshooting/hmscode/\(parts)") {
                    Link(String(format: "HMS %08X_%08X", entry.attr, entry.code), destination: url).font(.caption.monospaced())
                }
            }
            Button("What to check") { guidance = true }.font(.caption)
        }
        .sheet(isPresented: $guidance) { NavigationStack {
            List {
                Section("Guidance") {
                    ForEach(info?.steps ?? ["Read the printer touchscreen and exact HMS code.", "Check the Bambu guide before taking action.", "Wait for a safe state before inspection."], id: \.self) { Text($0) }
                }
                Section("Notes") {
                    if let record = store.hmsHistory.first(where: { $0.printer == store.selectedPrinter && $0.attr == entry.attr && $0.code == entry.code }) {
                        TextField("What did you check?", text: Binding(get: { record.notes }, set: { value in
                            if let i = store.hmsHistory.firstIndex(where: { $0.id == record.id }) { store.hmsHistory[i].notes = value }
                        }))
                    }
                }
            }.navigationTitle("HMS guidance")
        } }
        .task {
            do { info = try await store.proxy?.hms(attr: entry.attr, code: entry.code); lookupFailed = info == nil }
            catch where error.isCancellation {}
            catch { lookupFailed = true }
        }
    }
}

private struct TempSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let target: DashboardView.TempTarget
    @State private var value = 200.0

    var isNozzle: Bool { target == .nozzle }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Text("\(Int(value))°C").font(.system(size: 56, weight: .bold, design: .rounded)).monospacedDigit()
                Slider(value: $value, in: 0...(isNozzle ? 300 : 120), step: 5)
                HStack {
                    ForEach(isNozzle ? [0, 200, 220, 250] : [0, 55, 70, 100], id: \.self) { p in
                        Button("\(p)°") { value = Double(p) }.buttonStyle(.bordered)
                    }
                }
                Spacer()
            }
            .padding()
            .navigationTitle(isNozzle ? "Nozzle target" : "Bed target")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set") {
                        store.send(isNozzle ? PrinterCommand.nozzleTemp(Int(value)) : PrinterCommand.bedTemp(Int(value)))
                        dismiss()
                    }
                }
            }
            .onAppear { value = isNozzle ? store.status.nozzleTarget : store.status.bedTarget }
        }
        .presentationDetents([.medium])
    }
}
