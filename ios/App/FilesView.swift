import LANternKit
import SwiftUI
import UniformTypeIdentifiers

/// Browse the printer's storage (SD card) over the proxy's FTPS bridge.
struct FilesView: View {
    @EnvironmentObject var store: AppStore

    enum Section: String, CaseIterable { case history = "History", sd = "SD card", importFile = "Import", compare = "Compare", queue = "Queue", library = "Library", downloads = "Downloads" }
    @State private var section = Section(rawValue: ProcessInfo.processInfo.environment["LANTERN_DOCS_FILES"] ?? "History") ?? .history
    @State private var analytics = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Section.allCases, id: \.self) { item in
                            Button(item.rawValue) { section = item }
                                .buttonStyle(.borderedProminent)
                                .tint(section == item ? .accentGreen : .gray.opacity(0.25))
                                                .comfortableTap()
                                .accessibilityLabel(item.rawValue)
                                                .accessibilityAddTraits(section == item ? .isSelected : [])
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
                case .downloads: DownloadManagerView()
                }
            }
            .navigationTitle("Files")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Menu { ForEach(Section.allCases, id: \.self) { item in Button(item.rawValue) { section = item } } }
                label: { Label("Files sections", systemImage: "ellipsis.circle") }
                .accessibilityLabel("Files sections")
                Button("Analytics") { analytics = true }
            } }
            .sheet(isPresented: $analytics) { NavigationStack { AnalyticsView() } }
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
    @State private var deleting: ProxyClient.PrinterFile?
    @State private var renaming: ProxyClient.PrinterFile?
    @State private var name = ""
    @State private var folder = false
    @State private var search = ""
    @State private var exporting: Data?
    @State private var exportName = ""
    @State private var picking = false
    @State private var videosOnly = false

    var body: some View {
        List {
            if path == "/" {
                if let folder = items.first(where: { $0.isDir && $0.name.lowercased().contains("timelapse") }) {
                    NavigationLink("Timelapses", destination: FolderView(path: join(folder.name), title: "Timelapses"))
                }
            }
            if path == "/" || title.lowercased().contains("timelapse") {
                Toggle("Timelapses only", isOn: $videosOnly)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
            ForEach(items.filter { (search.isEmpty || fmatch(f: $0)) && (!videosOnly || $0.isDir || $0.name.lowercased().hasSuffix(".mp4") || $0.name.lowercased().hasSuffix(".avi")) }) { f in
                if f.isDir {
                    NavigationLink(destination: FolderView(path: join(f.name), title: f.name)) {
                        Label(f.name, systemImage: "folder.fill")
                    }
                    .comfortableTap().accessibilityLabel("Folder \(f.name)")
                } else {
                    Button { open(f) } label: { row(f) }.buttonStyle(.plain)
                        .comfortableTap()
                        .accessibilityLabel("\(f.name), \(ByteCountFormatter.string(fromByteCount: Int64(f.size), countStyle: .file))")
                        .swipeActions {
                            Button("Rename") { name = f.name; renaming = f }
                            Button("Delete", role: .destructive) { deleting = f }
                        }
                        .contextMenu {
                            Button("Download") { Task { await download(f) } }
                            if f.name.lowercased().hasSuffix(".mp4") || f.name.lowercased().hasSuffix(".avi") { Button("Export video") { Task { await download(f) } } }
                            Button("Rename") { name = f.name; renaming = f }
                            Button("Delete", role: .destructive) { deleting = f }
                        }
                }
            }
        }
        .searchable(text: $search)
        .toolbar { ToolbarItem(placement: .topBarTrailing) {
            Menu("Manage") { Button("New folder") { name = ""; folder = true }; Button("Upload file") { picking = true } }
        } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { Task { await upload(url) } }
        }
        .alert("Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) { if let f = deleting { Task { await manage("delete", join(f.name), "") } }; deleting = nil }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Name", isPresented: Binding(get: { renaming != nil || folder }, set: { if !$0 { renaming = nil; folder = false } })) {
            TextField("Name", text: $name)
            Button("Save") {
                if let f = renaming { Task { await manage("rename", join(f.name), name) } }
                else { Task { await manage("mkdir", path, name) } }
                renaming = nil; folder = false
            }
            Button("Cancel", role: .cancel) {}
        }
        .fileExporter(isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }),
                      document: exporting.map { BackupFile(data: $0) }, contentType: .data, defaultFilename: exportName) { _ in }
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
                            Text("\(ByteCountFormatter.string(fromByteCount: Int64(f.size), countStyle: .file)) · \(f.modified)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
    }

    func join(_ name: String) -> String { (path == "/" ? "" : path) + "/" + name }

    func fmatch(f: ProxyClient.PrinterFile) -> Bool { f.name.localizedCaseInsensitiveContains(search) }

    func manage(_ action: String, _ path: String, _ name: String) async {
        guard let proxy = store.proxy else { return }
        do {
            try await proxy.manage(printerIP: store.printerIP, accessCode: store.accessCode, action: action, path: path, name: name)
            await load()
        } catch { self.error = error.localizedDescription }
    }

    func download(_ f: ProxyClient.PrinterFile) async {
        guard let proxy = store.proxy else { return }
        do {
            exportName = f.name
            exporting = try await proxy.download(printerIP: store.printerIP, accessCode: store.accessCode, path: join(f.name))
        } catch { self.error = error.localizedDescription }
    }

    func upload(_ url: URL) async {
        guard let proxy = store.proxy else { return }
        let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try await proxy.uploadFile(printerIP: store.printerIP, accessCode: store.accessCode, path: path,
                                       name: url.lastPathComponent, data: Data(contentsOf: url))
            await load()
        } catch { self.error = error.localizedDescription }
    }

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
