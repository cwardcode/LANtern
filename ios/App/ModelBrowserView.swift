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
    @Environment(\.dismiss) private var dismiss
    @StateObject private var browser: ModelBrowser

    init(start: URL, model: ModelSummary? = nil) {
        self.model = model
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
                        Button { browser.back() } label: { Label("Back", systemImage: "chevron.backward") }
                        Button { browser.current.reload() } label: { Label("Reload", systemImage: "arrow.clockwise") }
                    }
                }
                .navigationDestination(item: $browser.file) { ImportView(model: model, file: $0, downloaded: true) }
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
    private var stack: [WKWebView] = []
    private var destinations: [WKDownload: URL] = [:]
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

    private func save(_ download: WKDownload) {
        download.delegate = self
        downloading = true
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
            message = "\(name) can't be sliced. Download an STL, 3MF, STEP or ZIP file."
            completionHandler(nil)
            return
        }
        destinations[download] = folder.appendingPathComponent(name)
        completionHandler(destinations[download])
    }

    func downloadDidFinish(_ download: WKDownload) {
        downloading = false
        file = destinations.removeValue(forKey: download)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloading = false
        // Refusing a file type above also ends up here; keep the more useful message.
        if destinations.removeValue(forKey: download) != nil { message = error.localizedDescription }
    }
}
