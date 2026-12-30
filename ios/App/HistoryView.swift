import AVKit
import LANternKit
import SwiftUI
import UniformTypeIdentifiers

/// Print history with thumbnails and one-tap reprint.
struct HistoryView: View {
    @EnvironmentObject var store: AppStore
    @State private var reprinting: PrintRecord?

    var body: some View {
        List {
            ForEach(store.library.history) { r in
                Button { reprinting = r } label: {
                    HStack(spacing: 12) {
                        thumb(r).frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                            Text("\(r.source.capitalized) · \(r.date.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.clockwise").foregroundStyle(Color.accentGreen)
                    }
                }
                .buttonStyle(.plain)
            }
            .onDelete { store.library.history.remove(atOffsets: $0) }
        }
        .overlay {
            if store.library.history.isEmpty {
                ContentUnavailableView("No prints yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Prints you start from LANtern appear here for easy reprinting."))
            }
        }
        .sheet(item: $reprinting) { ReprintSheet(record: $0) }
    }

    @ViewBuilder func thumb(_ r: PrintRecord) -> some View {
        let url = store.proxy?.thumbnailURL(printerIP: store.printerIP, accessCode: store.accessCode, path: r.sdPath)
        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: {
            AsyncImage(url: r.thumbnail.flatMap(URL.init)) { $0.resizable().scaledToFill() } placeholder: {
                Color.gray.opacity(0.2)
            }
        }
    }
}

struct ReprintSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let record: PrintRecord
    @State private var usage: [FilamentUse] = []
    @State private var md5 = ""
    @State private var mapping: [Int] = []
    @State private var options = PrinterCommand.PrintOptions()
    @State private var error: String?
    @State private var loading = true

    var trays: [AMSTray] { store.status.ams.flatMap(\.trays).filter { $0.supportsLegacyMapping && !$0.type.isEmpty } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if loading { ProgressView() }
                    if let error { Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
                    if !usage.isEmpty {
                        Card(title: "Assign filaments", icon: "square.stack.3d.up.fill") {
                            MappingEditor(usage: usage, mapping: $mapping, trays: trays)
                            ForEach(store.inventory.shortfalls(usage: usage, mapping: mapping)) { sp in
                                Label("\(sp.name) may run out", systemImage: "exclamationmark.triangle.fill")
                                    .font(.footnote).foregroundStyle(.orange)
                            }
                        }
                        Card(title: "Before printing", icon: "checklist") {
                            PrintOptionsEditor(options: $options)
                            Button {
                                var r = record
                                r.md5 = md5
                                r.filaments = usage
                                if store.launch(r, mapping: mapping, options: options) {
                                    dismiss()
                                } else {
                                    error = store.lastError ?? "Unable to send the print request"
                                }
                            } label: {
                                Label("Reprint", systemImage: "play.fill").frame(maxWidth: .infinity).padding(.vertical, 6)
                            }
                            .buttonStyle(.borderedProminent).tint(.accentGreen)
                        }
                    }
                }
                .padding()
            }
            .screenBackground()
            .navigationTitle(record.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { await load() }
        }
    }

    func load() async {
        defer { loading = false }
        do {
            let info = try await store.proxy?.printerFileInfo(printerIP: store.printerIP, accessCode: store.accessCode,
                                                              path: record.sdPath)
            guard let info else { return }
            usage = info.filamentInfo
            md5 = info.md5
            mapping = FilamentMapper.suggest(needed: usage, trays: trays)
            if mapping.isEmpty { mapping = usage.map { _ in PrinterCommand.externalSpool } }
        } catch {
            self.error = "The file is no longer on the printer. \(error.localizedDescription)"
        }
    }
}

/// Plays a timelapse video from the printer's SD card via the proxy.
struct VideoSheet: View {
    let url: URL
    var body: some View {
        VideoPlayer(player: AVPlayer(url: url)).ignoresSafeArea()
    }
}

/// Pick a model file from Files (e.g. downloaded from MakerWorld), slice it, and print.
struct ImportView: View {
    @EnvironmentObject var store: AppStore
    /// Set when the file was downloaded from a search result.
    var model: ModelSummary?
    @State var file: URL?
    var downloaded = false
    @State private var zipNames: [String] = []
    @State private var picking = false
    @State private var material = "PLA"
    @State private var layerHeight = 0.0
    @State private var infill = 0.0
    @State private var supportsOn = false
    @State private var supports = false
    @State private var options = PrinterCommand.PrintOptions()
    @State private var status: String?
    @State private var job: SliceJob?
    @State private var name = ""
    @State private var mapping: [Int] = []
    @State private var done = false

    var trays: [AMSTray] { store.status.ams.flatMap(\.trays).filter { $0.supportsLegacyMapping && !$0.type.isEmpty } }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Card(title: "Import a model", icon: "square.and.arrow.down") {
                    if !downloaded {
                        Text("Choose an .stl, .3mf, .step or .zip file, or download one with the browser on the Models tab.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Picker("Material", selection: $material) {
                        ForEach(PrintView.materials, id: \.self) { Text($0) }
                    }
                    .pickerStyle(.segmented)
                    SliceOptionsEditor(layerHeight: $layerHeight, infill: $infill, supportsOn: $supportsOn, supports: $supports)
                    if let file {
                        Label(file.lastPathComponent, systemImage: "doc").font(.footnote).lineLimit(2)
                        Button { Task { await slice(file) } } label: {
                            Label("Slice", systemImage: "wand.and.stars").frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    if !downloaded {
                        Button { picking = true } label: {
                            Label("Choose file…", systemImage: "doc.badge.plus").frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                if let status { Card { HStack { if !done { ProgressView() }; Text(status) } } }
                if let job, !done {
                    Card(title: "Assign filaments", icon: "square.stack.3d.up.fill") {
                        MappingEditor(usage: job.filamentInfo, mapping: $mapping, trays: trays)
                        ForEach(store.inventory.shortfalls(usage: job.filamentInfo, mapping: mapping)) { sp in
                            Label("\(sp.name) may run out (\(Int(sp.remainingGrams)) g left)", systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote).foregroundStyle(.orange)
                        }
                        PrintOptionsEditor(options: $options)
                        Button { Task { await start(job) } } label: {
                            Label("Start print", systemImage: "play.fill").frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent).tint(.accentGreen).disabled(hasDuplicateSlots)
                    }
                }
            }
            .padding()
        }
        .screenBackground()
        .navigationTitle(downloaded ? "Print" : "Import")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                file = url
                job = nil; status = nil
            }
        }
        .confirmationDialog("Which file?", isPresented: Binding(get: { !zipNames.isEmpty }, set: { if !$0 { zipNames = [] } }),
                            titleVisibility: .visible) {
            ForEach(zipNames, id: \.self) { member in
                Button(member) { if let file { Task { await slice(file, member: member) } } }
            }
        }
    }

    var hasDuplicateSlots: Bool {
        let real = mapping.filter { $0 != PrinterCommand.externalSpool }
        return Set(real).count != real.count
    }

    func slice(_ url: URL, member: String = "") async {
        guard let proxy = store.proxy else { return }
        done = false; job = nil
        do {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            name = url.lastPathComponent
            status = "Uploading and slicing…"
            let opts = ProxyClient.SliceOptions(layerHeight: layerHeight > 0 ? layerHeight : nil,
                                                infill: infill > 0 ? Int(infill) : nil,
                                                supports: supportsOn ? supports : nil,
                                                bedType: SliceOptionsEditor.selectedPlate)
            var j = try await proxy.importFile(name: name, data: data, filaments: [PrintView.profile(for: material)],
                                               options: opts, title: model?.title ?? "", member: member)
            while !["done", "failed"].contains(j.state) {
                try await Task.sleep(for: .seconds(2))
                j = try await proxy.job(j.id)
            }
            if j.state == "failed" { status = j.error ?? "Slicing failed"; return }
            job = j
            mapping = FilamentMapper.suggest(needed: j.filamentInfo, trays: trays)
            if mapping.isEmpty { mapping = [trays.first?.id ?? PrinterCommand.externalSpool] }
            status = "Sliced \(member.isEmpty ? name : member)"
            done = false
        } catch let ProxyClient.ProxyError.chooseFile(names) {
            status = nil
            zipNames = names
        } catch {
            status = error.localizedDescription
        }
    }

    func start(_ job: SliceJob) async {
        guard let proxy = store.proxy else { return }
        do {
            status = "Uploading to printer…"
            let up = try await proxy.upload(jobId: job.id, printerIP: store.printerIP, accessCode: store.accessCode)
            guard store.launch(PrintRecord(title: job.title, source: model?.provider ?? "import", sdPath: up.remoteName,
                                           md5: up.md5, thumbnail: model?.thumbnail, filaments: job.filamentInfo), mapping: mapping, options: options) else {
                status = store.lastError ?? "Unable to send the print request"
                return
            }
            status = "Print request sent. Check the Printer tab to confirm it started."
            done = true
        } catch {
            status = error.localizedDescription
        }
    }
}
