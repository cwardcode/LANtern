import LANternKit
import SwiftUI

struct FailureInvestigationView: View {
    @EnvironmentObject var store: AppStore
    let record: PrintRecord
    var body: some View {
        List {
            Section("Printer-reported") {
                LabeledContent("Outcome", value: record.stateLabel)
                if let reason = record.reason { Text(reason) }
                LabeledContent("Progress", value: "\(record.progress)%")
                ForEach(store.timeline.filter { ($0.printer == record.printerID || record.printerID == nil && $0.printer == store.selectedPrinter) && $0.date >= record.date && $0.date <= (record.ended ?? Date()) && ($0.title.contains("HMS") || $0.title.contains("Printer") || $0.title.contains("MQTT")) }) { event in
                    VStack(alignment: .leading) { Text(event.title); if !event.detail.isEmpty { Text(event.detail).font(.caption) }; Text(event.date.formatted()).font(.caption).foregroundStyle(.secondary) }
                }
            }
            Section("Your observations") {
                if record.notes.isEmpty { Text("No notes recorded.").foregroundStyle(.secondary) } else { Text(record.notes) }
                ForEach(record.captures) { capture in
                    if let url = store.journalPhoto(capture.photo), let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                        VStack(alignment: .leading) { Text(capture.stage).font(.caption); Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 150) }
                    }
                }
            }
            Section("Not known") { Text("LANtern does not diagnose hardware causes. Check the printer screen and your observations before retrying.").font(.footnote) }
        }.navigationTitle("Why did it fail?")
    }
}
