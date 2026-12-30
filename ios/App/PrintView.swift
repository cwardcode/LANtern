import LANternKit
import SwiftUI

/// Guided flow: choose file and material, slice on the proxy, map each filament to an AMS slot, print.
struct PrintView: View {
    @EnvironmentObject var store: AppStore
    let model: ModelSummary

    enum Phase: Equatable {
        case setup
        case working(String)
        case mapping
        case started
        case failed(String)
    }

    @State private var files: [ModelFile] = []
    @State private var file: ModelFile?
    @State private var material = "PLA"
    @State private var phase = Phase.setup
    @State private var job: SliceJob?
    @State private var mapping: [Int] = []
    @State private var loadError: String?
    @State private var layerHeight = 0.0          // 0 = profile default
    @State private var infill = 0.0               // 0 = profile default
    @State private var supports = false
    @State private var supportsOn = false
    @State private var options = PrinterCommand.PrintOptions()
    @State private var browsing = false

    static let materials = ["PLA", "PETG", "ABS", "ASA", "TPU"]
    var trays: [AMSTray] { store.status.ams.flatMap(\.trays).filter { $0.supportsLegacyMapping && !$0.type.isEmpty } }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                switch phase {
                case .setup: setupCard
                case .working(let text): workingCard(text)
                case .mapping: mappingCard
                case .started: doneCard
                case .failed(let msg): failedCard(msg)
                }
            }
            .padding()
        }
        .screenBackground()
        .navigationTitle("Print")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { store.library.toggleFavorite(model) } label: {
                    Image(systemName: store.library.isFavorite(model) ? "heart.fill" : "heart")
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadFiles() }
        .sheet(isPresented: $browsing) {
            if let link = model.url.flatMap(URL.init) { ModelBrowserView(start: link, title: model.title) }
        }
    }

    var header: some View {
        Card {
            HStack(spacing: 14) {
                AsyncImage(url: model.thumbnail.flatMap(URL.init)) { $0.resizable().scaledToFill() } placeholder: {
                    Color.gray.opacity(0.2)
                }
                .frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.title).font(.headline).lineLimit(2)
                    Text("\(model.provider.capitalized) · \(model.author ?? "unknown")")
                        .font(.footnote).foregroundStyle(.secondary)
                    if model.url.flatMap(URL.init) != nil {
                        Button("Download from website") { browsing = true }.font(.footnote.weight(.semibold))
                    }
                }
            }
        }
    }

    var setupCard: some View {
        Card(title: "Setup", icon: "slider.horizontal.3") {
            if let loadError { Text(loadError).foregroundStyle(.red).font(.footnote) }
            Picker("File", selection: $file) {
                ForEach(files) { Text($0.name).tag(Optional($0)) }
            }
            .pickerStyle(.menu)
            Picker("Material", selection: $material) {
                ForEach(Self.materials, id: \.self) { Text($0) }
            }
            .pickerStyle(.segmented)
            SliceOptionsEditor(layerHeight: $layerHeight, infill: $infill, supportsOn: $supportsOn, supports: $supports)
            Button { Task { await sliceAndPrepare() } } label: {
                Label("Slice model", systemImage: "wand.and.stars").frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent).disabled(file == nil)
        }
    }

    func workingCard(_ text: String) -> some View {
        Card {
            HStack(spacing: 12) { ProgressView(); Text(text).font(.headline) }
        }
    }

    var mappingCard: some View {
        VStack(spacing: 16) {
            Card(title: "Assign filaments", icon: "square.stack.3d.up.fill") {
                MappingEditor(usage: job?.filamentInfo ?? [], mapping: $mapping, trays: trays)
                if job?.cached == true {
                    Label("Reused a cached slice", systemImage: "bolt.fill").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(store.inventory.shortfalls(usage: job?.filamentInfo ?? [], mapping: mapping)) { sp in
                    Label("\(sp.name) may run out (\(Int(sp.remainingGrams)) g left)", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            Card(title: "Before printing", icon: "checklist") {
                PrintOptionsEditor(options: $options)
                Button { Task { await upload() } } label: {
                    Label("Start print", systemImage: "play.fill").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent).tint(.accentGreen).disabled(hasDuplicateSlots)
            }
        }
    }

    var hasDuplicateSlots: Bool {
        let real = mapping.filter { $0 != PrinterCommand.externalSpool }
        return Set(real).count != real.count
    }

    var doneCard: some View {
        Card {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(Color.accentGreen)
                Text("Print request sent").font(.headline)
                Text("Check the Printer tab to confirm it started.").font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
    }

    func failedCard(_ msg: String) -> some View {
        Card {
            Label(msg, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            Button("Try again") { phase = .setup }.buttonStyle(.bordered)
        }
    }

    func loadFiles() async {
        guard let proxy = store.proxy else { return }
        do {
            files = try await proxy.files(provider: model.provider, modelId: model.id)
                .filter { ["stl", "3mf", "gcode.3mf", "step", "stp"].contains($0.kind) }
            file = files.first
            loadError = files.isEmpty ? "This model has no printable files." : nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    func sliceAndPrepare() async {
        guard let proxy = store.proxy, let file else { return }
        do {
            phase = .working("Starting…")
            let opts = ProxyClient.SliceOptions(layerHeight: layerHeight > 0 ? layerHeight : nil,
                                                infill: infill > 0 ? Int(infill) : nil,
                                                supports: supportsOn ? supports : nil,
                                                bedType: SliceOptionsEditor.selectedPlate)
            var j = try await proxy.createJob(model: model, file: file, filaments: [Self.profile(for: material)],
                                              options: opts)
            while !["done", "failed"].contains(j.state) {
                phase = .working(j.state == "slicing" ? "Slicing…" : "Downloading model…")
                try await Task.sleep(for: .seconds(2))
                j = try await proxy.job(j.id)
            }
            if j.state == "failed" { phase = .failed(j.error ?? "Slicing failed"); return }
            job = j
            mapping = FilamentMapper.suggest(needed: j.filamentInfo, trays: trays)
            if mapping.isEmpty { mapping = [trays.first?.id ?? PrinterCommand.externalSpool] }
            phase = .mapping
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func upload() async {
        guard let proxy = store.proxy, let job else { return }
        do {
            phase = .working("Uploading to printer…")
            let up = try await proxy.upload(jobId: job.id, printerIP: store.printerIP, accessCode: store.accessCode)
            let record = PrintRecord(title: model.title, source: model.provider, sdPath: up.remoteName,
                                     md5: up.md5, thumbnail: model.thumbnail, filaments: job.filamentInfo)
            guard store.launch(record, mapping: mapping, options: options) else {
                phase = .failed(store.lastError ?? "Unable to send the print request")
                return
            }
            phase = .started
        } catch {
            phase = .failed(error.localizedDescription)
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

// MARK: Shared editors

struct SliceOptionsEditor: View {
    @Binding var layerHeight: Double
    @Binding var infill: Double
    @Binding var supportsOn: Bool
    @Binding var supports: Bool
    @AppStorage(SliceOptionsEditor.plateKey) private var plate = SliceOptionsEditor.defaultPlate

    static let plateKey = "buildPlate"
    static let defaultPlate = "Textured PEI Plate"
    static var selectedPlate: String { UserDefaults.standard.string(forKey: plateKey) ?? defaultPlate }

    var body: some View {
        Picker("Build plate", selection: $plate) {
            Text("Textured PEI").tag("Textured PEI Plate")
            Text("Cool plate").tag("Cool Plate")
            Text("High temp / smooth PEI").tag("High Temp Plate")
            Text("Engineering").tag("Engineering Plate")
        }
        DisclosureGroup("Slicing options") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Layer height", selection: $layerHeight) {
                    Text("Default").tag(0.0)
                    ForEach([0.12, 0.16, 0.20, 0.28], id: \.self) { Text(String(format: "%.2f", $0)).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(infill > 0 ? "Infill \(Int(infill))%" : "Infill: default").font(.footnote)
                Slider(value: $infill, in: 0...100, step: 5)
                Toggle("Override supports", isOn: $supportsOn)
                if supportsOn { Toggle("Generate supports", isOn: $supports) }
            }
            .padding(.top, 6)
        }
    }
}

struct PrintOptionsEditor: View {
    @Binding var options: PrinterCommand.PrintOptions

    var body: some View {
        Toggle("Auto bed leveling", isOn: $options.bedLeveling)
        Toggle("Flow calibration", isOn: $options.flowCalibration)
        Toggle("Vibration calibration", isOn: $options.vibrationCalibration)
        Toggle("First-layer inspection", isOn: $options.layerInspect)
        Toggle("Timelapse", isOn: $options.timelapse)
    }
}

/// Picks the AMS slot for each filament a sliced file needs.
struct MappingEditor: View {
    let usage: [FilamentUse]
    @Binding var mapping: [Int]
    let trays: [AMSTray]

    var duplicate: Bool {
        let real = mapping.filter { $0 != PrinterCommand.externalSpool }
        return Set(real).count != real.count
    }

    var body: some View {
        ForEach(Array(usage.enumerated()), id: \.offset) { i, use in
            HStack {
                SpoolView(colorHex: use.color).frame(width: 32, height: 32)
                VStack(alignment: .leading) {
                    Text("\(use.type) · \(String(format: "%.1f", use.usedG)) g").font(.subheadline.weight(.semibold))
                    Text("Filament \(i + 1)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Slot", selection: Binding(get: { mapping.indices.contains(i) ? mapping[i] : 254 },
                                                  set: { if mapping.indices.contains(i) { mapping[i] = $0 } })) {
                    ForEach(trays) { Text("AMS \($0.amsId + 1)·\($0.trayId + 1) \($0.type)").tag($0.id) }
                    Text("External").tag(PrinterCommand.externalSpool)
                }
                .labelsHidden()
            }
        }
        if duplicate {
            Label("Two filaments share a slot", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote).foregroundStyle(.orange)
        }
    }
}
