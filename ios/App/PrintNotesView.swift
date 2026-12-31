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
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                TextField("What worked, what failed, or what to change", text: $notes, axis: .vertical)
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
                    var copy = record; copy.notes = notes; copy.photos = photos; store.library.update(copy); dismiss()
                } } }
                .onAppear { notes = record.notes; photos = record.photos }
                .onChange(of: photo) { if let photo { Task {
                    do { if let data = try await photo.loadTransferable(type: Data.self) { photos.append(try store.saveJournalPhoto(data)) } }
                    catch { self.error = error.localizedDescription }
                } } }
        }
    }
}
