import LANternKit
import SwiftUI
import UniformTypeIdentifiers

struct CompareView: View {
    @EnvironmentObject var store: AppStore
    @State private var left: URL?
    @State private var right: URL?
    @State private var picking = 0
    @State private var result: ProxyClient.GCodeComparison?
    @State private var error: String?
    @State private var busy = false
    @State private var differences = true
    @State private var leftPlate = 1
    @State private var rightPlate = 1

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Card(title: "Compare G-code", icon: "doc.text.magnifyingglass") {
                    Text("Compare a working .gcode.3mf from your PC with a LANtern slice. No printer commands are sent.")
                        .font(.footnote).foregroundStyle(.secondary)
                    fileButton("Working file", url: left) { picking = 1 }
                    fileButton("LANtern / comparison file", url: right) { picking = 2 }
                    if let job = store.lastSlice {
                        Button("Use latest LANtern slice: \(job.title)") { Task { await latest(job) } }
                            .buttonStyle(.bordered)
                    }
                    if let result {
                        if result.leftPlates.count > 1 {
                            Picker("Working plate", selection: $leftPlate) {
                                ForEach(result.leftPlates, id: \.self) { Text("Plate \($0)").tag($0) }
                            }
                        }
                        if result.rightPlates.count > 1 {
                            Picker("Comparison plate", selection: $rightPlate) {
                                ForEach(result.rightPlates, id: \.self) { Text("Plate \($0)").tag($0) }
                            }
                        }
                    }
                    Button { Task { await compare() } } label: { Label("Compare", systemImage: "arrow.left.arrow.right") }
                        .buttonStyle(.borderedProminent).disabled(left == nil || right == nil || busy)
                }
                if busy { ProgressView() }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                if let result {
                    Toggle("Only differences", isOn: $differences)
                    Card(title: "Nozzle / purge diagnostics", icon: "wrench.adjustable") {
                        ForEach(result.diagnostics ?? [], id: \.self) { item in Text(item).font(.footnote) }
                        Text("This compares G-code, not hardware. The settings list is not proof of where each value originated.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Card(title: "Settings", icon: "slider.horizontal.3") {
                        let values = differences ? result.values.filter { $0.left != $0.right } : result.values
                        if values.isEmpty { Text("No differences in the listed settings.").foregroundStyle(.secondary) }
                        ForEach(values) { v in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(v.label).font(.subheadline.weight(.semibold))
                                HStack(alignment: .top) {
                                    Text(v.left.isEmpty ? "Not listed" : v.left).frame(maxWidth: .infinity, alignment: .leading)
                                    Text(v.right.isEmpty ? "Not listed" : v.right).frame(maxWidth: .infinity, alignment: .leading)
                                }.font(.caption).foregroundStyle(.secondary)
                            }
                            Divider()
                        }
                    }
                    diffCard("Start G-code", result.startDiff)
                    diffCard("End G-code", result.endDiff)
                }
            }.padding()
        }
        .screenBackground()
        .navigationTitle("G-code comparison")
        .fileImporter(isPresented: Binding(get: { picking != 0 }, set: { if !$0 { picking = 0 } }),
                      allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            if picking == 1 { left = url; leftPlate = 1 } else { right = url; rightPlate = 1 }
            self.result = nil; error = nil; picking = 0
        }
    }

    func fileButton(_ label: String, url: URL?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(url?.lastPathComponent ?? label, systemImage: "doc.badge.plus").frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(.bordered)
    }

    func diffCard(_ title: String, _ diff: String) -> some View {
        Card(title: title, icon: "chevron.left.forwardslash.chevron.right") {
            if diff.isEmpty { Text("No differences found.").foregroundStyle(.secondary) }
            else { ScrollView(.horizontal) {
                Text(diff).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            } }
        }
    }

    func read(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }

    func latest(_ job: SliceJob) async {
        guard let proxy = store.proxy else { return }
        busy = true; defer { busy = false }
        do {
            let data = try await proxy.jobResult(job.id)
            let dir = FileManager.default.temporaryDirectory
            let url = dir.appendingPathComponent("lantern-compare-\(UUID().uuidString).gcode.3mf")
            try data.write(to: url)
            right = url; rightPlate = job.plate ?? 1; result = nil; error = nil
        } catch { self.error = error.localizedDescription }
    }

    func compare() async {
        guard let left, let right, let proxy = store.proxy else { return }
        busy = true; defer { busy = false }
        do {
            result = try await proxy.compare(leftName: left.lastPathComponent, left: read(left),
                                             rightName: right.lastPathComponent, right: read(right),
                                             leftPlate: leftPlate, rightPlate: rightPlate)
            leftPlate = result?.leftPlate ?? 1; rightPlate = result?.rightPlate ?? 1
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}
