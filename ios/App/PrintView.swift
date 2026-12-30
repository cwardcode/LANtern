import LANternKit
import SwiftUI

/// Pick a file, assign each filament to an AMS slot, slice on the proxy, upload and start.
struct PrintView: View {
    @EnvironmentObject var store: AppStore
    let model: ModelSummary
    @State private var files: [ModelFile] = []
    @State private var file: ModelFile?
    @State private var slot = 0            // global AMS slot, or 254 for external spool
    @State private var progress = ""
    @State private var busy = false

    var slots: [AMSTray] { store.status.ams.flatMap(\.trays).filter { !$0.type.isEmpty } }

    var body: some View {
        Form {
            Section("File") {
                Picker("Model file", selection: $file) {
                    ForEach(files) { Text($0.name).tag(Optional($0)) }
                }
            }
            Section("Filament (AMS slot)") {
                Picker("Slot", selection: $slot) {
                    ForEach(slots) { Text("AMS \($0.amsId + 1) · slot \($0.trayId + 1) · \($0.type)").tag($0.id) }
                    Text("External spool").tag(PrinterCommand.externalSpool)
                }
            }
            Section {
                Button(busy ? progress : "Slice & Print") { Task { await run() } }.disabled(busy || file == nil)
            }
        }
        .navigationTitle(model.title)
        .task {
            files = ((try? await store.proxy?.files(provider: model.provider, modelId: model.id)) ?? [])
                .filter { ["stl", "3mf", "gcode.3mf", "step", "stp"].contains($0.kind) }
            file = files.first
            slot = slots.first?.id ?? PrinterCommand.externalSpool
        }
    }

    func run() async {
        guard let proxy = store.proxy, let file else { return }
        busy = true
        defer { busy = false }
        do {
            let tray = slots.first { $0.id == slot }
            let filament = Self.profile(for: tray?.type ?? "PLA")
            progress = "Starting…"
            var job = try await proxy.createJob(model: model, file: file, filaments: [filament])
            while !["done", "failed"].contains(job.state) {
                progress = job.state.capitalized + "…"
                try await Task.sleep(for: .seconds(2))
                job = try await proxy.job(job.id)
            }
            if job.state == "failed" { progress = job.error ?? "Failed"; return }
            progress = "Uploading to printer…"
            let up = try await proxy.upload(jobId: job.id, printerIP: store.printerIP, accessCode: store.accessCode)
            store.send(PrinterCommand.startPrint(remoteName: up.remoteName, md5: up.md5, subtask: up.subtaskName,
                                                 amsMapping: [slot == PrinterCommand.externalSpool ? -1 : slot]))
            progress = "Print started"
        } catch {
            progress = error.localizedDescription
        }
    }

    static func profile(for type: String) -> String {
        switch type.uppercased() {
        case "PETG": return "Bambu PETG Basic @BBL X1C"
        case "ABS": return "Bambu ABS @BBL X1C"
        case "ASA": return "Bambu ASA @BBL X1C"
        case "TPU": return "Bambu TPU 95A @BBL X1C"
        default: return "Bambu PLA Basic @BBL X1C"
        }
    }
}
