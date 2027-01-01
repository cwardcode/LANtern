import LANternKit
import SwiftUI

struct FirstLayerView: View {
    @EnvironmentObject var store: AppStore
    let record: PrintRecord
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text("Inspect the first layer on the printer and camera. This is a manual review, not automatic failure detection.")
                CameraCard().id(store.selectedPrinter)
                ForEach(["Good","Needs attention","Stop and inspect"], id: \.self) { value in
                    Button(value) {
                        if let i = store.library.history.firstIndex(where: { $0.id == record.id }) {
                            store.library.history[i].firstLayerReview = value
                        }
                        dismiss()
                    }.buttonStyle(.bordered)
                }
                Text("“Stop and inspect” records your decision only. Use the Printer tab to send a stop command if you choose.").font(.footnote)
            }.padding()
        }.navigationTitle("First-layer review")
    }
}
