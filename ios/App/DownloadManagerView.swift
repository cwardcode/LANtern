import LANternKit
import SwiftUI

struct DownloadManagerView: View {
    @EnvironmentObject var store: AppStore
    @State private var retry: ModelDownloadItem?
    @State private var open: URL?
    @State private var error: String?

    var body: some View {
        List {
            if store.downloads.isEmpty {
                ContentUnavailableView("No downloads", systemImage: "arrow.down.circle",
                    description: Text("Files downloaded in the model browser appear here."))
            }
            ForEach(store.downloads) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title).font(.headline).lineLimit(2)
                    Text(item.label).font(.caption).foregroundStyle(item.state == .failed ? .red : .secondary)
                    if item.state == .downloading {
                        if let progress = item.progress { ProgressView(value: progress).accessibilityLabel("Download progress") }
                        else { ProgressView().accessibilityLabel("Downloading") }
                        if item.expected > 0 {
                            Text("\(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: item.expected, countStyle: .file))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let message = item.error { Text(message).font(.caption).foregroundStyle(.red) }
                    HStack {
                        if item.state == .complete, let url = store.downloadURL(item) {
                            Button("Open") { open = url }.buttonStyle(.bordered)
                            if item.savedModel == nil {
                                Button("Save to library") {
                                    do { try store.saveDownloadToLibrary(item.id) } catch { self.error = error.localizedDescription }
                                }.buttonStyle(.bordered)
                            }
                        }
                        if item.state == .failed || item.state == .cancelled {
                            Button("Retry") { retry = item }.buttonStyle(.bordered)
                            if !item.canResume { Text("Retry opens the site; tap its download button again.").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .swipeActions {
                    if item.state != .downloading {
                        Button("Remove", role: .destructive) {
                            do { try store.removeDownload(item.id) } catch { self.error = error.localizedDescription }
                        }
                    }
                }
            }
        }
        .navigationTitle("Downloads")
        .sheet(item: $retry) { item in
            if let url = URL(string: item.url) { ModelBrowserView(start: url, resume: item) }
        }
        .sheet(item: $open) { url in NavigationStack {
            ImportView(file: url, downloaded: true)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { open = nil } } }
        } }
        .alert("Download", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
    }
}
