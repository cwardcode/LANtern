import SwiftUI
import WebKit

/// Shows the proxy's MJPEG stream. WKWebView renders multipart/x-mixed-replace natively.
struct MJPEGView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let v = WKWebView()
        v.isOpaque = false
        v.backgroundColor = .black
        v.scrollView.isScrollEnabled = false
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) {
        guard context.coordinator.loaded != url else { return }
        context.coordinator.loaded = url
        let html = "<html><body style='margin:0;background:#000'><img src='\(url.absoluteString)' style='width:100%;height:100%;object-fit:contain'></body></html>"
        v.loadHTMLString(html, baseURL: nil)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var loaded: URL? }
}

struct CameraCard: View {
    @EnvironmentObject var store: AppStore
    @State private var live = false
    @State private var fullscreen = false

    var url: URL? { store.proxy?.cameraURL(printerIP: store.printerIP, accessCode: store.accessCode) }

    var body: some View {
        Card(title: "Camera", icon: "video.fill") {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black)
                if live, let url {
                    MJPEGView(url: url).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    Button { live = true } label: {
                        VStack(spacing: 8) {
                            Image(systemName: "play.circle.fill").font(.system(size: 44))
                            Text("Start live view").font(.footnote)
                        }
                        .foregroundStyle(.white)
                    }
                    .disabled(url == nil || store.accessCode.isEmpty)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            if live {
                HStack {
                    Button("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") { fullscreen = true }
                    Spacer()
                    Button("Stop", systemImage: "stop.circle") { live = false }
                }
                .buttonStyle(.bordered).font(.footnote)
            }
        }
        .onDisappear { live = false }
        .fullScreenCover(isPresented: $fullscreen) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                if let url { MJPEGView(url: url).ignoresSafeArea() }
                Button { fullscreen = false } label: {
                    Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white).padding()
                }
            }
        }
    }
}
