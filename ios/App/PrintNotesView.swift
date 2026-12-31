import LANternKit
import SwiftUI
import PhotosUI

struct PrintNotesView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let record: PrintRecord
    @State private var notes = ""
    @State private var photo: PhotosPickerItem?
    @State private var photos: [String] = []
    @State private var quality: PrintRecord.Quality?
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Picker("Print outcome", selection: $quality) {
                    Text("Not rated").tag(Optional<PrintRecord.Quality>.none)
                    ForEach(PrintRecord.Quality.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                if let preset = record.preset {
                    Section("Settings used") {
                        LabeledContent("Filament", value: preset.filament)
                        LabeledContent("Build plate", value: preset.bedType)
                        if preset.layerHeight > 0 { LabeledContent("Layer height", value: String(preset.layerHeight)) }
                        if preset.infill > 0 { LabeledContent("Infill", value: "\(Int(preset.infill))%") }
                    }
                }
                if !record.filaments.isEmpty {
                    Section("Filaments / spools") {
                        ForEach(record.filaments) { f in
                            let index = record.filaments.firstIndex(of: f) ?? 0
                            let id = record.spoolIDs.indices.contains(index) ? record.spoolIDs[index] : nil
                            let spool = id.flatMap { id in store.inventory.spools.first { $0.id == id } }
                            LabeledContent(f.type, value: spool?.name ?? "Untracked spool")
                        }
                    }
                }
                TextField("What worked, what failed, or what to change", text: $notes, axis: .vertical)
                if let latest = store.library.history.first(where: { $0.id == record.id }) {
                    Section("Camera timeline") {
                        if latest.captures.isEmpty { Text("No automatic captures. Use the Camera card to add a manual capture.").font(.caption) }
                        ForEach(latest.captures) { capture in
                            VStack(alignment: .leading) {
                                Text("\(capture.stage) · \(capture.date.formatted(date: .omitted, time: .shortened))").font(.caption)
                                if let url = store.journalPhoto(capture.photo), let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 160)
                                }
                            }
                        }
                    }
                }
                PhotosPicker("Add photo", selection: $photo, matching: .images)
                ForEach(photos, id: \.self) { name in
                    if let url = store.journalPhoto(name), let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 180)
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
                .navigationTitle("Print notes")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Save") {
                    var copy = store.library.history.first(where: { $0.id == record.id }) ?? record
                    copy.notes = notes; copy.photos = photos; copy.quality = quality; store.library.update(copy); dismiss()
                } } }
                .onAppear { notes = record.notes; photos = record.photos; quality = record.quality }
                .onChange(of: photo) { if let photo { Task {
                    do { if let data = try await photo.loadTransferable(type: Data.self) { photos.append(try store.saveJournalPhoto(data)) } }
                    catch { self.error = error.localizedDescription }
                } } }
        }
    }
}
