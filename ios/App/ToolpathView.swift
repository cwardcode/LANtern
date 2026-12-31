import LANternKit
import SwiftUI

struct ToolpathView: View {
    @EnvironmentObject var store: AppStore
    let job: SliceJob
    @State private var tool: ProxyClient.Toolpath?
    @State private var layer = 0
    @State private var travel = true
    @State private var selected = -1
    @State private var error: String?
    @State private var busy = false
    @State private var detail = ""

    var body: some View {
        VStack(spacing: 12) {
            if let tool {
                Text("Layer \(layer + 1) of \(tool.layers) · \(tool.heights.indices.contains(layer) ? String(format: "%.2f mm", tool.heights[layer]) : "")")
                Slider(value: Binding(get: { Double(layer) }, set: { layer = Int($0) }), in: 0...Double(max(1, tool.layers - 1)), step: 1)
                Toggle("Show travel", isOn: $travel)
                Picker("Filament", selection: $selected) {
                    Text("All").tag(-1)
                    ForEach(job.filamentInfo) { f in Text("Filament \(f.id)").tag(f.id - 1) }
                }.pickerStyle(.segmented)
                GeometryReader { geo in
                    Canvas { context, size in
                        let scale = min(size.width, size.height) / 256
                        let xoff = (size.width - 256 * scale) / 2
                        let yoff = (size.height - 256 * scale) / 2
                        for segment in tool.segments where segment.count >= 6 {
                            let type = segment[5].s, e = Int(segment[4].n)
                            if type == "travel" && !travel || selected >= 0 && e != selected { continue }
                            var path = Path()
                            path.move(to: CGPoint(x: xoff + segment[0].n * scale, y: yoff + (256 - segment[1].n) * scale))
                            path.addLine(to: CGPoint(x: xoff + segment[2].n * scale, y: yoff + (256 - segment[3].n) * scale))
                            let color = type == "travel" ? Color.gray.opacity(0.35) :
                                (job.filamentInfo.first { $0.id - 1 == e }.map { Color(hex: $0.color) } ?? .accentGreen)
                            context.stroke(path, with: .color(color), lineWidth: type == "travel" ? 0.6 : 1.2)
                        }
                    }
                    .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                        let scale = min(geo.size.width, geo.size.height) / 256
                        let xoff = (geo.size.width - 256 * scale) / 2, yoff = (geo.size.height - 256 * scale) / 2
                        let x = (v.location.x - xoff) / scale, y = 256 - (v.location.y - yoff) / scale
                        if let nearest = tool.segments.filter({ $0.count >= 6 }).min(by: {
                            hypot(($0[0].n + $0[2].n) / 2 - x, ($0[1].n + $0[3].n) / 2 - y) <
                            hypot(($1[0].n + $1[2].n) / 2 - x, ($1[1].n + $1[3].n) / 2 - y)
                        }) {
                            detail = "\(nearest[5].s) · filament \(Int(nearest[4].n) + 1) · \(nearest.count > 6 ? Int(nearest[6].n) : 0) mm/min"
                        }
                    })
                }.background(Color.black.opacity(0.07)).clipShape(RoundedRectangle(cornerRadius: 12))
                if !detail.isEmpty { Text(detail).font(.caption) }
                Text("Extrusion is coloured by filament; gray lines are travel. This is not a collision check.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if busy { ProgressView("Loading toolpath…") }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .padding().navigationTitle("Layer viewer")
        .task(id: layer) { await load() }
    }

    func load() async {
        guard let proxy = store.proxy else { return }
        busy = true; defer { busy = false }
        do { tool = try await proxy.toolpath(job.id, layer: layer); error = nil }
        catch where error.isCancellation {}
        catch { self.error = error.localizedDescription }
    }
}
