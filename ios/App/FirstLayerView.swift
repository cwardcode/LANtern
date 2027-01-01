import LANternKit
import SwiftUI

struct FirstLayerView: View {
    @EnvironmentObject var store: AppStore
    let record: PrintRecord
    @Environment(\.dismiss) private var dismiss
    @State private var capture = false
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text("Inspect the first layer on the printer and camera. This is a manual review, not automatic failure detection. Nothing is paused or stopped by this screen.")
                if let item = store.library.history.first(where: { $0.id == record.id })?.captures.first(where: { $0.stage == "First layer" }),
                   let url = store.journalPhoto(item.photo), let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
                    Text("Saved \(item.date.formatted(date: .omitted, time: .shortened))").font(.caption)
                } else {
                    Text("No saved snapshot. The live camera is available below.").font(.caption)
                    Button("Capture snapshot") { capture = true; store.captureTimeline(record.id, stage: "First layer", printer: record.printerID) }
                        .buttonStyle(.bordered).disabled(capture)
                }
                CameraCard().id(store.selectedPrinter)
                ForEach(["Good","Needs attention"], id: \.self) { value in
                    Button(value) {
                        if let i = store.library.history.firstIndex(where: { $0.id == record.id }) {
                            store.library.history[i].firstLayerReview = value
                        }
                        dismiss()
                    }.buttonStyle(.bordered)
                }
                Text("If it needs attention, inspect the printer before deciding what to do.").font(.footnote)
            }.padding()
        }.navigationTitle("First-layer review")
    }
}
