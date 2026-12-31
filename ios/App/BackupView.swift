import LANternKit
import SwiftUI
import UniformTypeIdentifiers

struct BackupFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct BackupView: View {
    @EnvironmentObject var store: AppStore
    @State private var exporting = false
    @State private var importing = false
    @State private var confirm = false
    @State private var backup: Data?
    @State private var document: BackupFile?
    @State private var message: String?
    @State private var includeFiles = true

    var body: some View {
        Form {
            Section("Backup") {
                Text("Includes printers, presets, queues, local model files, maintenance, inventory, costs, print history and journal photos. Access codes and proxy tokens are never exported.")
                Toggle("Include model files", isOn: $includeFiles)
                Button("Export backup") {
                    do { document = BackupFile(data: try store.backup(includeFiles: includeFiles)); exporting = true }
                    catch { message = error.localizedDescription }
                }
            }
            Section("Restore") {
                Text("Restoring replaces the current configuration and model list. Re-enter access codes and proxy tokens afterward.")
                Button("Choose backup") { importing = true }
            }
            if let message { Text(message).foregroundStyle(.secondary) }
        }
        .navigationTitle("Backup & restore")
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "LANtern-backup") { result in
            if case .failure(let error) = result { message = error.localizedDescription }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            if case .success(let url) = result {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do { backup = try Data(contentsOf: url); confirm = true } catch { message = error.localizedDescription }
            }
        }
        .confirmationDialog("Replace current LANtern data?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Restore", role: .destructive) {
                guard let backup else { return }
                do { try store.restore(backup); message = "Restored. Re-enter credentials in Settings." }
                catch { message = error.localizedDescription }
            }
        }
    }
}
