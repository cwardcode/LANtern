import LANternKit
import SwiftUI

/// Browse the printer's storage (SD card) over the proxy's FTPS bridge.
struct FilesView: View {
    @EnvironmentObject var store: AppStore

    enum Section: String, CaseIterable { case history = "History", sd = "SD card", importFile = "Import", compare = "Compare", queue = "Queue", library = "Library" }
    @State private var section = Section.history

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Section.allCases, id: \.self) { item in
                            Button(item.rawValue) { section = item }
                                .buttonStyle(.borderedProminent)
                                .tint(section == item ? .accentGreen : .gray.opacity(0.25))
                        }
                    }.padding(.horizontal)
                }.padding(.vertical, 8)
                switch section {
                case .history: HistoryView()
                case .sd: FolderView(path: "/", title: "Files").id(store.selectedPrinter)
                case .importFile: ImportView()
                case .compare: CompareView()
                case .queue: QueueView()
                case .library: LocalLibraryView()
                }
            }
            .navigationTitle("Files")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct FolderView: View {
    @EnvironmentObject var store: AppStore
    let path: String
    let title: String
    @State private var items: [ProxyClient.PrinterFile] = []
    @State private var loading = true
    @State private var error: String?
    @State private var video: URL?
    @State private var reprint: PrintRecord?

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
                    Button { open(f) } label: { row(f) }.buttonStyle(.plain)
                }
            }
        }
        .sheet(item: $video) { VideoSheet(url: $0) }
        .sheet(item: $reprint) { ReprintSheet(record: $0) }
        .overlay {
            if loading { ProgressView() }
            else if items.isEmpty && error == nil { ContentUnavailableView("Empty folder", systemImage: "folder") }
        }
        .navigationTitle(title)
        // Unstructured task: printer status updates redraw the view and would cancel the refresh.
        .refreshable { await Task { await load() }.value }
        .task { await load() }
    }

    func open(_ f: ProxyClient.PrinterFile) {
        let l = f.name.lowercased()
        if l.hasSuffix(".mp4") || l.hasSuffix(".avi") {
            video = store.proxy?.downloadURL(printerIP: store.printerIP, accessCode: store.accessCode, path: join(f.name))
        } else if l.hasSuffix(".3mf") {
            reprint = PrintRecord(title: f.name, source: "sd card", sdPath: String(join(f.name).dropFirst()), md5: "")
        }
    }

    func row(_ f: ProxyClient.PrinterFile) -> some View {
                    HStack {
                        Image(systemName: icon(f.name)).foregroundStyle(Color.accentGreen)
                        VStack(alignment: .leading) {
                            Text(f.name).lineLimit(2)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(f.size), countStyle: .file))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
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
        error = nil
        defer { loading = false }
        do {
            items = try await store.proxy?.printerFiles(printerIP: store.printerIP, accessCode: store.accessCode, path: path) ?? []
        } catch where error.isCancellation {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }
