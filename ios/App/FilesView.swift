import LANternKit
import SwiftUI

/// Browse the printer's storage (SD card) over the proxy's FTPS bridge.
struct FilesView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        NavigationStack { FolderView(path: "/", title: "Files") }
    }
}

private struct FolderView: View {
    @EnvironmentObject var store: AppStore
    let path: String
    let title: String
    @State private var items: [ProxyClient.PrinterFile] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
            ForEach(items) { f in
                if f.isDir {
                    NavigationLink(destination: FolderView(path: join(f.name), title: f.name)) {
                        Label(f.name, systemImage: "folder.fill")
                    }
                } else {
                    HStack {
                        Image(systemName: icon(f.name)).foregroundStyle(Color.accentGreen)
                        VStack(alignment: .leading) {
                            Text(f.name).lineLimit(2)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(f.size), countStyle: .file))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .overlay {
            if loading { ProgressView() }
            else if items.isEmpty && error == nil { ContentUnavailableView("Empty folder", systemImage: "folder") }
        }
        .navigationTitle(title)
        .refreshable { await load() }
        .task { await load() }
    }

    func join(_ name: String) -> String { (path == "/" ? "" : path) + "/" + name }

    func icon(_ n: String) -> String {
        let l = n.lowercased()
        if l.hasSuffix(".3mf") { return "cube.fill" }
        if l.hasSuffix(".mp4") || l.hasSuffix(".avi") { return "film.fill" }
        if l.hasSuffix(".jpg") || l.hasSuffix(".png") { return "photo.fill" }
        return "doc.fill"
    }

    func load() async {
        loading = true
        defer { loading = false }
        do {
            items = try await store.proxy?.printerFiles(printerIP: store.printerIP, accessCode: store.accessCode, path: path) ?? []
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
