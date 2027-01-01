import Charts
import LANternKit
import SwiftUI

struct TimelineViewScreen: View {
    @EnvironmentObject var store: AppStore
    @State private var note = ""
    var body: some View {
        List {
            Section("Manual note") {
                TextField("What happened?", text: $note)
                Button("Add note") {
                    if let id = store.selectedPrinter, !note.isEmpty { store.event(id, "Note", note); note = "" }
                }.disabled(note.isEmpty)
            }
            Section("Events") {
                ForEach(store.timeline.filter { $0.printer == store.selectedPrinter }) { event in
                    VStack(alignment: .leading) {
                        Text(event.title).font(.headline)
                        if !event.detail.isEmpty { Text(event.detail).font(.footnote) }
                        Text(event.date.formatted()).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }.navigationTitle("Printer timeline")
    }
}

struct AMSTrendsView: View {
    @EnvironmentObject var store: AppStore
    @State private var unit = 0
    var readings: [AMSReading] { store.amsReadings.filter { $0.printer == store.selectedPrinter && $0.unit == unit }.reversed() }
    var body: some View {
        List {
            Picker("AMS unit", selection: $unit) {
                ForEach(Array(Set(store.amsReadings.filter { $0.printer == store.selectedPrinter }.map(\.unit))).sorted(), id: \.self) { Text("AMS \($0 + 1)").tag($0) }
            }
            if readings.isEmpty { Text("No samples yet. LANtern records readings reported by the printer; it does not send commands to collect them.").foregroundStyle(.secondary) }
            if !readings.isEmpty {
                Section("Humidity") {
                    Chart(readings) { point in if let value = point.humidity { LineMark(x: .value("Time", point.date), y: .value("Humidity", value)) } }
                        .frame(height: 150)
                }
                Section("Temperature") {
                    Chart(readings) { point in if let value = point.temperature { LineMark(x: .value("Time", point.date), y: .value("Temperature", value)) } }
                        .frame(height: 150)
                }
                if let last = readings.last { Text("Last sample: \(last.date.formatted())").font(.caption) }
            }
        }.navigationTitle("AMS trends")
    }
}

struct DashboardSettingsView: View {
    @EnvironmentObject var store: AppStore
    @State private var cards = DashboardCard.defaults
    var body: some View {
        List {
            ForEach(DashboardCard.allCases) { card in
                Toggle(card.title, isOn: Binding(get: { cards.contains(card) }, set: { value in
                    if value { if !cards.contains(card) { cards.append(card) } } else { cards.removeAll { $0 == card } }
                }))
            }
            .onMove { cards.move(fromOffsets: $0, toOffset: $1) }
        }
        .navigationTitle("Dashboard cards")
        .toolbar { EditButton() }
        .onAppear { cards = store.dashboardCards }
        .onChange(of: cards) { if let id = store.selectedPrinter { store.dashboard[id] = cards } }
    }
}

struct ModelBundleView: View {
    @EnvironmentObject var store: AppStore
    let model: LocalModel
    @State private var bundle: ModelBundle?
    @State private var link = ""
    @State private var reprint: PrintRecord?
    var body: some View {
        Form {
            Section("Print workflow") {
                if let good = store.knownGood(model) {
                    Text("Known-good: \(good.title) · \(good.date.formatted(date: .abbreviated, time: .omitted))")
                    Button("Print again") { reprint = good }.buttonStyle(.borderedProminent)
                } else {
                    Text("No successful attempt with a reusable printer file yet.").foregroundStyle(.secondary)
                }
                ForEach(store.modelHistory(model).prefix(3)) { record in
                    VStack(alignment: .leading) {
                        Text("\(record.stateLabel) · \(record.date.formatted(date: .abbreviated, time: .omitted))")
                        if let quality = record.quality { Text(quality.rawValue).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            TextField("Project notes", text: Binding(get: { bundle?.notes ?? "" }, set: { bundle?.notes = $0 }), axis: .vertical)
            TextField("Known-good recipe / instructions", text: Binding(get: { bundle?.recipe ?? "" }, set: { bundle?.recipe = $0 }), axis: .vertical)
            Picker("Preset", selection: Binding(get: { bundle?.preset }, set: { bundle?.preset = $0 })) {
                Text("None").tag(Optional<UUID>.none)
                ForEach(store.presets) { Text($0.name).tag(Optional($0.id)) }
            }
            TextField("Reference URL", text: $link).keyboardType(.URL)
            Button("Add link") {
                if let url = URL(string: link), ["http","https"].contains(url.scheme?.lowercased() ?? "") { bundle?.links.append(link); link = "" }
            }
            ForEach(bundle?.links ?? [], id: \.self) { value in
                if let url = URL(string: value) { Link(value, destination: url) }
            }
            Section("Revisions") {
                NavigationLink("View and restore revisions") { RevisionsView(model: model) }
                ForEach(store.revisions.filter { $0.model == model.id }.prefix(3)) { Text($0.name) }
            }
        }.navigationTitle(model.name)
        .sheet(item: $reprint) { ReprintSheet(record: $0) }
        .onAppear { bundle = store.bundle(model) }
        .onChange(of: bundle?.notes) { if let bundle { store.saveBundle(bundle) } }
        .onChange(of: bundle?.recipe) { if let bundle { store.saveBundle(bundle) } }
        .onChange(of: bundle?.preset) { if let bundle { store.saveBundle(bundle) } }
        .onChange(of: bundle?.links) { if let bundle { store.saveBundle(bundle) } }
    }
}

struct KnowledgeView: View {
    @EnvironmentObject var store: AppStore
    @State private var title = ""
    @State private var text = ""
    @State private var tag = ""
    @State private var query = ""
    var body: some View {
        List {
            Section("Add verified note") {
                TextField("Title", text: $title)
                TextField("What you personally verified", text: $text, axis: .vertical)
                TextField("Model or HMS tag", text: $tag)
                Button("Save") { store.knowledge.insert(KnowledgeEntry(title: title, text: text, tag: tag), at: 0); title = ""; text = ""; tag = "" }.disabled(title.isEmpty || text.isEmpty)
            }
            ForEach(store.knowledge.filter { query.isEmpty || ($0.title + " " + $0.text + " " + $0.tag).localizedCaseInsensitiveContains(query) }) { entry in
                VStack(alignment: .leading) { Text(entry.title).font(.headline); Text(entry.text); if !entry.tag.isEmpty { Text(entry.tag).font(.caption).foregroundStyle(.secondary) } }
            }
            .onDelete { offsets in let ids = offsets.map { store.knowledge[$0].id }; store.knowledge.removeAll { ids.contains($0.id) } }
        }.searchable(text: $query).navigationTitle("Knowledge base")
    }
}

struct HelpView: View {
    @EnvironmentObject var store: AppStore
    @State private var status = ""
    var body: some View {
        List {
            Button("Cache Bambu developer-mode guide") { Task { await cache("Bambu Developer Mode", "https://wiki.bambulab.com/en/knowledge-sharing/enable-developer-mode") } }
            Button("Cache Bambu X1 firmware history") { Task { await cache("Bambu X1 firmware history", "https://wiki.bambulab.com/en/x1/manual/X1-X1C-firmware-release-history") } }
            if !status.isEmpty { Text(status).font(.caption) }
            ForEach(store.help) { page in
                NavigationLink(page.title) { ScrollView { VStack(alignment: .leading) { Text("Cached \(page.date.formatted())").font(.caption); Text(page.text).textSelection(.enabled) }.padding() }.navigationTitle(page.title) }
            }
        }.navigationTitle("Offline help")
    }
    func cache(_ title: String, _ url: String) async {
        guard let endpoint = URL(string: url) else { return }
        do {
            let (data, response) = try await URLSession.shared.data(from: endpoint)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
            let html = String(decoding: data, as: UTF8.self)
            let text = html.replacingOccurrences(of: "<script[\\s\\S]*?</script>|<style[\\s\\S]*?</style>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            store.help.removeAll { $0.url == url }; store.help.insert(HelpPage(title: title, url: url, text: String(text.prefix(100000))), at: 0)
            status = "Saved for offline use."
        } catch { status = error.localizedDescription }
    }
}
