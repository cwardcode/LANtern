import LANternKit
import SwiftUI

struct TransformView: View {
    @EnvironmentObject var store: AppStore
    let file: URL
    var onApply: (Data) -> Void
    @Environment(\.dismiss) var dismiss
    @State private var objects: [ProxyClient.MeshObject] = []
    @State private var selected = 0
    @State private var x = 0.0
    @State private var y = 0.0
    @State private var z = 0.0
    @State private var scale = 1.0
    @State private var rotation = 0.0
    @State private var duplicate = false
    @State private var error: String?
    @State private var history: [Data] = []
    @State private var current: Data?
    @State private var plate = 1
    @State private var target = 2
    @State private var title = ""

    var body: some View {
        NavigationStack {
            Form {
                if let object = objects.first(where: { $0.id == selected }) {
                    MeshPreview(object: object).frame(height: 240)
                        .accessibilityLabel("Interactive 3D model preview")
                }
                Picker("Object", selection: $selected) {
                    ForEach(objects) { Text($0.name).tag($0.id) }
                }
                Stepper("X \(x, specifier: "%.1f") mm", value: $x, in: -250...250, step: 1)
                Stepper("Y \(y, specifier: "%.1f") mm", value: $y, in: -250...250, step: 1)
                Stepper("Z \(z, specifier: "%.1f") mm", value: $z, in: 0...250, step: 1)
                Stepper("Scale \(scale, specifier: "%.2f")", value: $scale, in: 0.01...10, step: 0.1)
                Stepper("Rotation \(rotation, specifier: "%.0f")°", value: $rotation, in: -360...360, step: 15)
                Toggle("Duplicate object (+30 mm X)", isOn: $duplicate)
                Section("Project") {
                    Stepper("Plate \(plate)", value: $plate, in: 1...36)
                    Stepper("Destination plate \(target)", value: $target, in: 1...36)
                    TextField("Plate name", text: $title)
                    Button("Add plate") { Task { await project("add") } }
                    Button("Rename plate") { Task { await project("rename") } }
                    Button("Move object to destination") { Task { await project("move") } }
                    Button("Delete object", role: .destructive) { Task { await project("delete_object") } }
                    Button("Delete plate", role: .destructive) { Task { await project("delete") } }
                    Button("Undo last edit") {
                        if let previous = history.popLast() { current = previous }
                    }.disabled(history.isEmpty)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Transform model")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { Task { await apply() } }.disabled(objects.isEmpty && current == nil) }
            }
            .task { await load() }
        }
    }

    func load() async {
        guard let proxy = store.proxy else { return }
        do {
            let scoped = file.startAccessingSecurityScopedResource(); defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            objects = try await proxy.mesh(name: file.lastPathComponent, data: try current ?? Data(contentsOf: file))
            selected = objects.first?.id ?? 0
        } catch { self.error = error.localizedDescription }
    }

    func apply() async {
        guard let proxy = store.proxy else { return }
        if objects.isEmpty, let current { onApply(current); dismiss(); return }
        if let current, x == 0, y == 0, z == 0, scale == 1, rotation == 0, !duplicate { onApply(current); dismiss(); return }
        do {
            let scoped = file.startAccessingSecurityScopedResource(); defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            let edits = [selected: ["x": x, "y": y, "z": z, "scale": scale, "rotation": rotation, "duplicate": duplicate ? 1 : 0]]
            let input = try current ?? Data(contentsOf: file)
            let result = try await proxy.transform(name: file.lastPathComponent, data: input, edits: edits)
            history.append(input)
            onApply(result); dismiss()
        } catch { self.error = error.localizedDescription }
    }

    func project(_ operation: String) async {
        guard let proxy = store.proxy else { return }
        do {
            let scoped = file.startAccessingSecurityScopedResource(); defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            let input = try current ?? Data(contentsOf: file)
            let data = try await proxy.project(name: file.lastPathComponent, data: input, operation: operation,
                                               plate: operation == "move" ? target : plate, source: plate, object: selected, title: title)
            history.append(input); current = data
            objects = try await proxy.mesh(name: "edited.3mf", data: data)
            if !objects.contains(where: { $0.id == selected }) { selected = objects.first?.id ?? 0 }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}
