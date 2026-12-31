import LANternKit
import SwiftUI

/// Render, time and material estimate, and slicer warnings for a sliced plate.
struct PreviewCard: View {
    let image: Data?
    let prediction: Int?
    let weight: Double?
    let warnings: [String]

    var body: some View {
        if image != nil || prediction != nil || weight != nil || !warnings.isEmpty {
            Card(title: "Preview", icon: "eye") {
                if let image, let ui = UIImage(data: image) {
                    Image(uiImage: ui).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 220)
                        .accessibilityLabel("Plate preview")
                }
                HStack(spacing: 20) {
                    if let prediction, prediction > 0 { Label(duration(prediction), systemImage: "clock") }
                    if let weight, weight > 0 { Label(String(format: "%.1f g", weight), systemImage: "scalemass") }
                }
                .font(.subheadline.weight(.semibold))
                ForEach(warnings, id: \.self) {
                    Label($0, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
                        .accessibilityLabel($0)
                }
                if !warnings.isEmpty { Text("Warnings come from the sliced file, not live printer readings.").font(.caption2).foregroundStyle(.secondary) }
            }
        }
    }

    private func duration(_ seconds: Int) -> String {
        let minutes = max(1, (seconds + 30) / 60)
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

/// Horizontal thumbnail strip for projects with more than one plate.
struct PlatePicker: View {
    let plates: [ModelInspection.Plate]
    @Binding var selection: Int

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(plates) { plate in
                    Button { selection = plate.index } label: {
                        VStack(spacing: 4) {
                            Group {
                                if let data = plate.thumbnail, let ui = UIImage(data: data) {
                                    Image(uiImage: ui).resizable().scaledToFit()
                                } else {
                                    Image(systemName: "square.stack.3d.up").font(.title).foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 84, height: 84)
                            Text(plate.name.isEmpty ? "Plate \(plate.index)" : plate.name).font(.caption).lineLimit(1)
                            Text("\(plate.objects.count) object\(plate.objects.count == 1 ? "" : "s")")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(width: 96).padding(6)
                        .overlay(RoundedRectangle(cornerRadius: 12)
                            .stroke(selection == plate.index ? Color.accentGreen : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == plate.index ? .isSelected : [])
                }
            }
        }
    }
}

/// Pick objects to stop printing, e.g. one that came loose from the bed.
struct SkipObjectsSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State private var objects: [PrintObject] = []
    @State private var selected: Set<Int> = []
    @State private var loading = true
    @State private var confirming = false
    @State private var error: String?

    var skipped: Set<Int> { Set(store.status.skippedObjects) }
    var remaining: Int { objects.filter { !skipped.contains($0.id) && !selected.contains($0.id) }.count }

    var body: some View {
        NavigationStack {
            List {
                if loading { HStack { ProgressView(); Text("Reading the file from the printer…") } }
                if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
                if objects.contains(where: { $0.x != nil }) {
                    bed.listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                }
                ForEach(Array(objects.enumerated()), id: \.element.id) { i, object in
                    Button { toggle(object.id) } label: {
                        HStack {
                            Text("\(i + 1)").font(.subheadline.weight(.bold).monospacedDigit()).frame(width: 28)
                            Text(object.name).lineLimit(2)
                            Spacer()
                            if skipped.contains(object.id) {
                                Text("Skipped").font(.caption).foregroundStyle(.secondary)
                            } else {
                                Image(systemName: selected.contains(object.id) ? "xmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(object.id) ? .red : .secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain).disabled(skipped.contains(object.id))
                }
                if objects.count == 1 {
                    Text("This plate has a single object. Use Stop to cancel it.").font(.footnote).foregroundStyle(.secondary)
                } else if remaining == 0 && !selected.isEmpty {
                    Text("Leave at least one object, or use Stop instead.").font(.footnote).foregroundStyle(.orange)
                }
            }
            .navigationTitle("Skip objects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Skip") { confirming = true }
                        .disabled(selected.isEmpty || remaining == 0 || !(store.status.isPrinting || store.status.isPaused))
                }
            }
            .confirmationDialog("Stop printing \(selected.count) object\(selected.count == 1 ? "" : "s")?",
                                isPresented: $confirming, titleVisibility: .visible) {
                Button("Skip", role: .destructive) {
                    if store.send(PrinterCommand.skipObjects(selected.sorted())) { dismiss() }
                    else { error = store.lastError }
                }
            } message: { Text("This can't be undone for the current print.") }
            .task { await load() }
        }
    }

    /// Top-down view of the 256 mm bed; the front of the printer is at the bottom.
    var bed: some View {
        GeometryReader { geo in
            let side = geo.size.width
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 10).fill(Color.gray.opacity(0.15))
                ForEach(Array(objects.enumerated()), id: \.element.id) { i, object in
                    if let x = object.x, let y = object.y, let w = object.w, let h = object.h {
                        let state: Color = skipped.contains(object.id) ? .gray
                            : selected.contains(object.id) ? .red : .accentGreen
                        Button { toggle(object.id) } label: {
                            ZStack {
                                RoundedRectangle(cornerRadius: 4).fill(state.opacity(0.35))
                                    .frame(width: w * side, height: h * side)
                                Text("\(i + 1)").font(.caption.weight(.bold)).foregroundStyle(.white)
                                    .frame(width: 24, height: 24).background(state, in: Circle())
                            }
                        }
                        .buttonStyle(.borderless).disabled(skipped.contains(object.id))
                        .position(x: (x + w / 2) * side, y: (y + h / 2) * side)
                        .accessibilityLabel("Object \(i + 1), \(object.name)")
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    func toggle(_ id: Int) {
        if selected.remove(id) == nil { selected.insert(id) }
    }

    func load() async {
        defer { loading = false }
        guard let print = store.currentPrint, let proxy = store.proxy else {
            error = "Skipping is only available for prints started from LANtern."
            return
        }
        do {
            objects = try await proxy.printObjects(printerIP: store.printerIP, accessCode: store.accessCode,
                                                   path: print.sdPath, plate: print.plate)
            if objects.isEmpty { error = "This file has no object labels, so single objects can't be skipped." }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
