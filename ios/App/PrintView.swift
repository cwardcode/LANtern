import LANternKit
import SwiftUI

/// A search result. No site offers the app a direct download, so the file comes from the model's
/// own web page and is then sliced and printed on the Import screen.
struct PrintView: View {
    @EnvironmentObject var store: AppStore
    let model: ModelSummary
    @State private var browsing = false
    @State private var reprint: PrintRecord?

    static let materials = ["PLA", "PETG", "ABS", "ASA", "TPU"]
    var link: URL? { model.url.flatMap(URL.init) }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                if let good = store.lastSuccessful(model: model) {
                    Card(title: "Known-good print", icon: "checkmark.seal") {
                        Text(good.date.formatted(date: .abbreviated, time: .omitted)).font(.caption)
                        if let recipe = store.bundle(for: good)?.recipe, !recipe.isEmpty { Text(recipe) }
                        Button("Print again") { reprint = good }.buttonStyle(.borderedProminent)
                    }
                }
                if link != nil {
                    Button { browsing = true } label: {
                        Label("Download from website", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    Text("Tap the site's download button. Slicing and printing options appear once the file arrives.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                } else {
                    Text("This result has no web page to download from.").foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .screenBackground()
        .navigationTitle("Model")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { store.library.toggleFavorite(model) } label: {
                    Image(systemName: store.library.isFavorite(model) ? "heart.fill" : "heart")
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $browsing) {
            if let link { ModelBrowserView(start: link, model: model) }
        }
        .sheet(item: $reprint) { ReprintSheet(record: $0) }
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
                }
            }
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
    @EnvironmentObject var store: AppStore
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
                    ForEach(trays.sorted { a, b in
                        let aFit = a.type.caseInsensitiveCompare(use.type) == .orderedSame
                        let bFit = b.type.caseInsensitiveCompare(use.type) == .orderedSame
                        if aFit != bFit { return aFit }
                        return a.id < b.id
                    }) { tray in
                        let spool = store.scopedInventory.spool(inSlot: tray.id)
                        Text("AMS \(tray.amsId + 1)·\(tray.trayId + 1) \(spool?.name ?? tray.type)\(spool.map { " · \(Int($0.remainingGrams))g" } ?? (tray.remain >= 0 ? " · \(tray.remain)%" : ""))")
                            .tag(tray.id)
                    }
                    Text("External").tag(PrinterCommand.externalSpool)
                }
                .labelsHidden()
            }
        }
        if duplicate {
            Label("Two filaments share a slot", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote).foregroundStyle(.orange)
        }
        ForEach(MappingSafety.issues(usage, mapping: mapping, status: store.status), id: \.self) { warning in
            Label(warning, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
        }
    }
}
