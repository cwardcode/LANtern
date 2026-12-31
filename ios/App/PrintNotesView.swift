import LANternKit
import SwiftUI

struct PrintNotesView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let record: PrintRecord
    @State private var notes = ""
    var body: some View {
        NavigationStack {
            Form { TextField("What worked, what failed, or what to change", text: $notes, axis: .vertical) }
                .navigationTitle("Print notes")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Save") {
                    var copy = record; copy.notes = notes; store.library.update(copy); dismiss()
                } } }
                .onAppear { notes = record.notes }
        }
    }
}
