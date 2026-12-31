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

    var body: some View {
        NavigationStack {
            Form {
                Picker("Object", selection: $selected) {
                    ForEach(objects) { Text($0.name).tag($0.id) }
                }
                Stepper("X \(x, specifier: "%.1f") mm", value: $x, in: -250...250, step: 1)
                Stepper("Y \(y, specifier: "%.1f") mm", value: $y, in: -250...250, step: 1)
                Stepper("Z \(z, specifier: "%.1f") mm", value: $z, in: 0...250, step: 1)
                Stepper("Scale \(scale, specifier: "%.2f")", value: $scale, in: 0.01...10, step: 0.1)
                Stepper("Rotation \(rotation, specifier: "%.0f")°", value: $rotation, in: -360...360, step: 15)
                Toggle("Duplicate object (+30 mm X)", isOn: $duplicate)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Transform model")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { Task { await apply() } }.disabled(objects.isEmpty) }
            }
            .task { await load() }
        }
    }

    func load() async {
        guard let proxy = store.proxy else { return }
        do {
            let scoped = file.startAccessingSecurityScopedResource(); defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            objects = try await proxy.mesh(name: file.lastPathComponent, data: Data(contentsOf: file))
            selected = objects.first?.id ?? 0
        } catch { self.error = error.localizedDescription }
    }

    func apply() async {
        guard let proxy = store.proxy else { return }
        do {
            let scoped = file.startAccessingSecurityScopedResource(); defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            let edits = [selected: ["x": x, "y": y, "z": z, "scale": scale, "rotation": rotation, "duplicate": duplicate ? 1 : 0]]
            let result = try await proxy.transform(name: file.lastPathComponent, data: Data(contentsOf: file), edits: edits)
            onApply(result); dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
