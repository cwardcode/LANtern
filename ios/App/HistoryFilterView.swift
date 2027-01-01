import LANternKit
import SwiftUI

struct HistoryFilterView: View {
    @EnvironmentObject var store: AppStore
    @Binding var filter: HistoryFilter
    @State private var name = ""
    var body: some View {
        Form {
            Picker("Outcome", selection: $filter.outcome) {
                Text("All").tag("")
                ForEach(["finished","failed","stopped","unconfirmed","running","paused"], id: \.self) { Text($0.capitalized).tag($0) }
            }
            Picker("Material", selection: $filter.material) {
                Text("All").tag("")
                ForEach(Array(Set(store.history.flatMap(\.filaments).map(\.type))).sorted(), id: \.self) { Text($0).tag($0) }
            }
            Picker("Spool", selection: $filter.spool) {
                Text("All").tag(Optional<UUID>.none)
                ForEach(store.inventory.spools) { Text($0.name).tag(Optional($0.id)) }
            }
            Picker("Date", selection: $filter.days) {
                Text("Any time").tag(0); Text("Last 7 days").tag(7); Text("Last 30 days").tag(30); Text("Last 90 days").tag(90)
            }
            Picker("Printer", selection: $filter.printer) {
                Text("Selected printer").tag(Optional<UUID>.none)
                ForEach(store.printers) { Text($0.display).tag(Optional($0.id)) }
            }
            Button("Clear filters") { filter = HistoryFilter() }
            Section("Saved filters") {
                ForEach(store.savedFilters, id: \.savedName) { saved in Button(saved.savedName) { filter = saved } }
                    .onDelete { store.savedFilters.remove(atOffsets: $0) }
                TextField("Name this filter", text: $name)
                Button("Save filter") {
                    var copy = filter; copy.savedName = name
                    store.savedFilters.removeAll { $0.savedName == name }; store.savedFilters.append(copy); name = ""
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.navigationTitle("Filter history")
    }
}
