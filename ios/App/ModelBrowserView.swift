import LANternKit
import SwiftUI
import WebKit

struct BrowserSite: Identifiable {
    let name: String
    let url: URL
    var id: String { name }

    static let all = [
        ("Printables", "https://www.printables.com"), ("MakerWorld", "https://makerworld.com"),
        ("Thingiverse", "https://www.thingiverse.com"), ("MyMiniFactory", "https://www.myminifactory.com"),
        ("Cults3D", "https://cults3d.com"), ("Thangs", "https://thangs.com"),
        ("Nexprint", "https://www.nexprint.com"), ("MakerOnline", "https://www.makeronline.com"),
        ("Creality Cloud", "https://www.crealitycloud.com"),
    ].map { BrowserSite(name: $0.0, url: URL(string: $0.1)!) }
}

/// A plain web browser: the user signs in and passes any site checks, and downloads go to the slicer.
struct ModelBrowserView: View {
    var model: ModelSummary?
    var resume: ModelDownloadItem?
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var browser: ModelBrowser
    @State private var showingDownloads = false

    init(start: URL, model: ModelSummary? = nil, resume: ModelDownloadItem? = nil) {
        self.model = model
        self.resume = resume
        _browser = StateObject(wrappedValue: ModelBrowser(start: start))
    }

    var body: some View {
        NavigationStack {
            BrowserContainer(container: browser.container)
                .ignoresSafeArea(edges: .bottom)
                .safeAreaInset(edge: .top) {
                    if browser.downloading { ProgressView("Downloading…").padding(8).background(.thinMaterial, in: Capsule()) }
                }
                .navigationTitle(browser.host)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button { browser.back() } label: { Label("Back", systemImage: "chevron.backward") }.accessibilityLabel("Back")
                        Button { browser.current.reload() } label: { Label("Reload", systemImage: "arrow.clockwise") }.accessibilityLabel("Reload page")
                        Button { showingDownloads = true } label: { Label("Downloads", systemImage: "arrow.down.circle") }.accessibilityLabel("Download manager")
                    }
                }
                .navigationDestination(item: $browser.file) { ImportView(model: model, file: $0, downloaded: true) }
                .sheet(isPresented: $showingDownloads) { NavigationStack { DownloadManagerView() } }
                .onAppear {
                    browser.store = store; browser.model = model
                    browser.retryItem = resume
                    if let resume { browser.resume(resume) }
                }
                .alert("Download", isPresented: Binding(get: { browser.message != nil },
                                                        set: { if !$0 { browser.message = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: { Text(browser.message ?? "") }
        }
    }
}

private struct BrowserContainer: UIViewRepresentable {
    let container: UIView
    func makeUIView(context: Context) -> UIView { container }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

@MainActor
final class ModelBrowser: NSObject, ObservableObject {
    @Published var file: URL?
    @Published var downloading = false
    @Published var message: String?
    @Published var host: String

    let container = UIView()
    weak var store: AppStore?
    var model: ModelSummary?
    var retryItem: ModelDownloadItem?
    private var stack: [WKWebView] = []
    private var destinations: [WKDownload: URL] = [:]
    private var ids: [WKDownload: UUID] = [:]
    private var progressTimer: Timer?
    private var retried = Set<UUID>()
    var current: WKWebView { stack[stack.count - 1] }

    init(start: URL) {
        host = start.host ?? ""
        super.init()
        push(WKWebViewConfiguration()).load(URLRequest(url: start))
    }

    /// Popups (often sign-in windows) are stacked on top so they can talk to their opener.
    @discardableResult
    private func push(_ configuration: WKWebViewConfiguration) -> WKWebView {
        let web = WKWebView(frame: container.bounds, configuration: configuration)
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        container.addSubview(web)
        stack.append(web)
        return web
    }

    private func pop(_ web: WKWebView) {
        guard stack.count > 1, let index = stack.firstIndex(of: web) else { return }
        stack.remove(at: index)
        web.removeFromSuperview()
    }

    func back() {
        if current.canGoBack { current.goBack() } else { pop(current) }
    }

    private func save(_ download: WKDownload, id: UUID? = nil) {
        download.delegate = self
        if let id { ids[download] = id }
        downloading = true
        if progressTimer == nil {
            progressTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.updateProgress() }
            }
        }
    }

    func resume(_ item: ModelDownloadItem) {
        guard retried.insert(item.id).inserted, let store, item.canResume,
              let data = try? Data(contentsOf: store.resumeURL(item.id)) else { return }
        _ = store.beginDownload(item.name, url: URL(string: item.url) ?? URL(string: "https://www.printables.com")!, model: model, retry: item.id)
        current.resumeDownload(fromResumeData: data) { [weak self] download in self?.save(download, id: item.id) }
    }

    private func updateProgress() {
        for (download, id) in ids {
            let p = download.progress
            let total = p.totalUnitCount
            store?.updateDownload(id, progress: total > 0 ? p.fractionCompleted : nil, bytes: p.completedUnitCount, total: total)
        }
    }
}

extension ModelBrowser: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        host = webView.url?.host ?? host
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.shouldPerformDownload ? .download : .allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
        let http = response.response as? HTTPURLResponse
        let save = ModelDownload.shouldSave(filename: response.response.suggestedFilename,
                                            mimeType: response.response.mimeType,
                                            disposition: http?.value(forHTTPHeaderField: "Content-Disposition"),
                                            canShow: response.canShowMIMEType)
        decisionHandler(save ? .download : .allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        save(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        save(download)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        push(configuration)
    }

    func webViewDidClose(_ webView: WKWebView) { pop(webView) }
}

extension ModelBrowser: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping @MainActor @Sendable (URL?) -> Void) {
        let name = (suggestedFilename as NSString).lastPathComponent
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard ModelDownload.isSupported(name),
              (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else {
            downloading = false
            progressTimer?.invalidate(); progressTimer = nil
            message = "\(name) can't be sliced. Download an STL, 3MF, STEP or ZIP file."
            completionHandler(nil)
            return
        }
        destinations[download] = folder.appendingPathComponent(name)
        if let store {
            let source = current.url ?? download.originalRequest?.url ?? URL(string: "https://www.printables.com")!
            let id = ids[download] ?? store.beginDownload(name, url: source, model: model, retry: retryItem?.id)
            ids[download] = id
        }
        completionHandler(destinations[download])
    }

    func downloadDidFinish(_ download: WKDownload) {
        let destination = destinations.removeValue(forKey: download)
        downloading = !destinations.isEmpty
        if !downloading { progressTimer?.invalidate(); progressTimer = nil }
        if let id = ids.removeValue(forKey: download), let destination, let store {
            do { file = try store.finishDownload(id, temporary: destination) }
            catch { store.failDownload(id, message: error.localizedDescription); message = error.localizedDescription }
        } else { file = destination }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        // Refusing a file type above also ends up here; keep the more useful message.
        if destinations.removeValue(forKey: download) != nil { message = error.localizedDescription }
        downloading = !destinations.isEmpty
        if !downloading { progressTimer?.invalidate(); progressTimer = nil }
        if let id = ids.removeValue(forKey: download) {
            store?.failDownload(id, message: error.localizedDescription, resume: resumeData, cancelled: (error as NSError).code == NSUserCancelledError)
        }
    }
}
