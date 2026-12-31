import LANternKit
import SwiftUI

struct PaintView: View {
    @EnvironmentObject var store: AppStore
    let file: URL
    var data: Data? = nil
    @Binding var palette: [String]
    var onPaint: (Data, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var objects: [ProxyClient.MeshObject] = []
    @State private var object = 0
    @State private var colors: [Int: [Int: Int]] = [:]
    @State private var selected = 2
    @State private var axis = 0
    @State private var radius = 0.055
    @State private var error: String?
    @State private var busy = false
    @State private var previous: CGPoint?
    @State private var undo: [[Int: [Int: Int]]] = []
    @State private var support = false

    var current: ProxyClient.MeshObject? { objects.first { $0.id == object } ?? objects.first }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let current {
                    if objects.count > 1 {
                        Picker("Object", selection: $object) {
                            ForEach(objects) { Text($0.name).tag($0.id) }
                        }
                    }
                    Picker("View", selection: $axis) {
                        ForEach(["Top", "Front", "Right", "Back", "Left", "Bottom"].indices, id: \.self) {
                            Text(["Top", "Front", "Right", "Back", "Left", "Bottom"][$0]).tag($0)
                        }
                    }.pickerStyle(.segmented)
                    HStack {
                        ForEach(support ? [0, 1, 2] : [1, 2, 3, 4], id: \.self) { i in
                            Button { selected = i } label: {
                                VStack {
                                    Circle().fill(i == 0 ? .gray : Color(hex: palette[i - 1])).frame(width: 28, height: 28)
                                        .overlay(Circle().stroke(selected == i ? Color.accentGreen : .secondary, lineWidth: selected == i ? 3 : 1))
                                    Text("\(i)").font(.caption2)
                                }
                                Toggle("Paint supports instead of colours", isOn: $support)
                                    .onChange(of: support) { selected = support ? 1 : 2; colors = [:]; undo = [] }
                                if support { Text("0 = erase, 1 = enforce, 2 = block").font(.caption) }
                            }.buttonStyle(.plain)
                        }
                        Spacer()
                        Button("Reset") {
                            undo.append(colors)
                            let ids = Set((colors[current.id] ?? [:]).keys).union(current.triangles.enumerated().filter { $0.element.color != 1 }.map(\.offset))
                            colors[current.id] = Dictionary(uniqueKeysWithValues: ids.map { ($0, 1) })
                        }.disabled((colors[current.id] ?? [:]).isEmpty)
                        Button("Undo") { if let last = undo.popLast() { colors = last } }.disabled(undo.isEmpty)
                    }
                    if !support {
                        ColorPicker("Selected colour", selection: Binding(get: { Color(hex: palette[max(1, selected) - 1]) },
                                                                           set: { palette[max(1, selected) - 1] = $0.hexString }),
                                    supportsOpacity: false)
                    }
                    GeometryReader { proxy in
                        Canvas { context, size in
                            let box = bounds(current.vertices)
                            for (i, t) in current.triangles.enumerated().sorted(by: { depth($0.element, current.vertices, axis) < depth($1.element, current.vertices, axis) }) {
                                var path = Path()
                                for (n, index) in t.v.enumerated() {
                                    let p = point(current.vertices[index], size, box)
                                    if n == 0 { path.move(to: p) } else { path.addLine(to: p) }
                                }
                                path.closeSubpath()
                                let color = colors[current.id]?[i] ?? t.color
                                let base = Color(hex: palette[max(1, min(4, color)) - 1])
                                let shade = 0.65 + 0.35 * abs(normal(t, current.vertices, axis))
                                context.fill(path, with: .color(base.opacity(shade)))
                                context.stroke(path, with: .color(.black.opacity(0.10)), lineWidth: 0.35)
                            }
                        }
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            if previous == nil { undo.append(colors); if undo.count > 20 { undo.removeFirst() } }
                            stroke(value.location, size: proxy.size, object: current)
                            previous = value.location
                        }.onEnded { _ in previous = nil })
                    }
                    .background(Color.gray.opacity(0.12)).clipShape(RoundedRectangle(cornerRadius: 12))
                    HStack {
                        Text("Brush").font(.caption)
                        Slider(value: $radius, in: 0.02...0.15)
                    }
                    Text("Drag to paint visible faces. Rotate the view to reach other sides. Colour 1 is the base filament.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if busy { ProgressView("Loading geometry…") }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                Spacer()
            }
            .padding()
            .navigationTitle("Paint colours")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") { Task { await apply() } }.disabled(busy || colors.values.allSatisfy(\.isEmpty))
                }
            }
            .task { await load() }
        }
    }

    func load() async {
        guard let proxy = store.proxy else { error = "Set a proxy URL in Settings first."; return }
        busy = true; defer { busy = false }
        do {
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            objects = try await proxy.mesh(name: data == nil ? file.lastPathComponent : "painted.3mf", data: try data ?? Data(contentsOf: file))
            object = objects.first?.id ?? 0
            for o in objects {
                colors[o.id] = Dictionary(uniqueKeysWithValues: o.triangles.enumerated().filter { $0.element.color != 1 }.map { ($0.offset, $0.element.color) })
            }
        } catch { self.error = error.localizedDescription }
    }

    func apply() async {
        guard let proxy = store.proxy else { return }
        busy = true; defer { busy = false }
        do {
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            let output = try await proxy.paint(name: data == nil ? file.lastPathComponent : "painted.3mf", data: try data ?? Data(contentsOf: file),
                                             colors: colors.filter { !$0.value.isEmpty }, support: support)
            let count = colors.values.flatMap { $0.values }.max() ?? 1
            onPaint(output, support ? 1 : count); dismiss()
        } catch { self.error = error.localizedDescription }
    }

    func bounds(_ vertices: [[Double]]) -> [Double] {
        let p = vertices.map { xy($0) }
        let xs = p.map(\.x), ys = p.map(\.y)
        return [xs.min() ?? 0, ys.min() ?? 0, xs.max() ?? 1, ys.max() ?? 1]
    }

    func xy(_ v: [Double]) -> CGPoint {
        switch axis {
        case 0: return CGPoint(x: v[0], y: -v[1])
        case 1: return CGPoint(x: v[0], y: -v[2])
        case 2: return CGPoint(x: v[1], y: -v[2])
        case 3: return CGPoint(x: -v[0], y: -v[2])
        case 4: return CGPoint(x: -v[1], y: -v[2])
        default: return CGPoint(x: v[0], y: v[1])
        }
    }

    func point(_ v: [Double], _ size: CGSize, _ b: [Double]) -> CGPoint {
        let p = xy(v), scale = max(0.001, min((size.width - 28) / max(b[2] - b[0], 0.001),
                                               (size.height - 28) / max(b[3] - b[1], 0.001)))
        return CGPoint(x: size.width / 2 + (p.x - (b[0] + b[2]) / 2) * scale,
                       y: size.height / 2 + (p.y - (b[1] + b[3]) / 2) * scale)
    }

    func depth(_ t: ProxyClient.MeshObject.Triangle, _ v: [[Double]], _ axis: Int) -> Double {
        let i = [2, 1, 0, 1, 0, 2][axis], sign = [1.0, 1, 1, -1, -1, -1][axis]
        return t.v.reduce(0) { $0 + v[$1][i] * sign } / 3
    }

    func normal(_ t: ProxyClient.MeshObject.Triangle, _ v: [[Double]], _ axis: Int) -> Double {
        let a = v[t.v[0]], b = v[t.v[1]], c = v[t.v[2]]
        let u = zip(b, a).map(-), w = zip(c, a).map(-)
        let n = [u[1]*w[2]-u[2]*w[1], u[2]*w[0]-u[0]*w[2], u[0]*w[1]-u[1]*w[0]]
        let d = [2, 1, 0, 1, 0, 2][axis]
        let length = sqrt(n.reduce(0) { $0 + $1*$1 })
        return length > 0 ? n[d] / length : 0
    }

    func stroke(_ location: CGPoint, size: CGSize, object: ProxyClient.MeshObject) {
        let box = bounds(object.vertices)
        let from = previous ?? location
        let steps = max(1, Int(hypot(location.x - from.x, location.y - from.y) / 5))
        var selectedColors = colors[object.id] ?? [:]
        let ordered = object.triangles.enumerated().sorted { depth($0.element, object.vertices, axis) > depth($1.element, object.vertices, axis) }
        func hit(_ p: CGPoint) -> Int? {
            for (i, t) in ordered {
                let pts = t.v.map { point(object.vertices[$0], size, box) }
                if contains(p, pts) { return i }
            }
            return nil
        }
        for step in 0...steps {
            let p = CGPoint(x: from.x + (location.x - from.x) * CGFloat(step) / CGFloat(steps),
                            y: from.y + (location.y - from.y) * CGFloat(step) / CGFloat(steps))
            if let i = hit(p) { selectedColors[i] = selected }
            for (i, t) in object.triangles.enumerated() {
                let pts = t.v.map { point(object.vertices[$0], size, box) }
                let center = CGPoint(x: pts.reduce(0) { $0 + $1.x } / 3, y: pts.reduce(0) { $0 + $1.y } / 3)
                if hypot(center.x - p.x, center.y - p.y) < radius * min(size.width, size.height),
                   hit(center) == i { selectedColors[i] = selected }
            }
        }
        colors[object.id] = selectedColors
    }

    func contains(_ p: CGPoint, _ v: [CGPoint]) -> Bool {
        func sign(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
            (a.x - c.x) * (b.y - c.y) - (b.x - c.x) * (a.y - c.y)
        }
        let a = sign(p, v[0], v[1]), b = sign(p, v[1], v[2]), c = sign(p, v[2], v[0])
        return !((a < 0 || b < 0 || c < 0) && (a > 0 || b > 0 || c > 0))
    }
}
