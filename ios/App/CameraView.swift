import LANternKit
import SwiftUI

/// Reads the proxy's MJPEG stream and publishes the latest frame.
@MainActor
final class CameraStream: NSObject, ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var error: String?
    @Published private(set) var lastFrame: Date?
    @Published private(set) var startedAt: Date?

    private var session: URLSession?
    private var parser = MJPEGParser()
    private var status = 200
    private var errorBody = Data()

    func start(_ url: URL) {
        stop()
        error = nil
        lastFrame = nil
        startedAt = Date()
        parser = MJPEGParser()
        status = 200
        errorBody = Data()
        // Delegate callbacks arrive on the main queue, matching this class's actor.
        let s = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: .main)
        session = s
        s.dataTask(with: url).resume()
    }

    func stop() {
        session?.invalidateAndCancel()
        session = nil
        image = nil
    }

    private func received(_ data: Data, from s: URLSession) {
        guard s === session else { return }
        if status >= 400 {
            if errorBody.count < 8192 { errorBody.append(data.prefix(8192 - errorBody.count)) }
        } else if let frame = parser.append(data).last, let decoded = UIImage(data: frame) {
            image = decoded
            lastFrame = Date()
        }
    }

    private func finished(_ failure: Error?, from s: URLSession) {
        guard s === session else { return }
        if status >= 400 {
            let detail = (try? JSONSerialization.jsonObject(with: errorBody) as? [String: Any])?["detail"] as? String
            error = detail ?? "Proxy error \(status)"
        } else {
            error = failure?.localizedDescription ?? "The camera stream ended."
        }
        stop()
    }
}

extension CameraStream: URLSessionDataDelegate {
    nonisolated func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                                completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 200
        MainActor.assumeIsolated { if session === self.session { status = code } }
        completionHandler(.allow)
    }

    nonisolated func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        MainActor.assumeIsolated { received(data, from: session) }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        MainActor.assumeIsolated { finished(error, from: session) }
    }
}

private struct CameraFrame: View {
    @ObservedObject var stream: CameraStream

    var body: some View {
        if let image = stream.image {
            Image(uiImage: image).resizable().scaledToFit()
        } else if let error = stream.error {
            Label(error, systemImage: "video.slash.fill")
                .font(.footnote).foregroundStyle(.white).padding()
        } else {
            ProgressView().tint(.white)
        }
    }
}

struct CameraCard: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var stream = CameraStream()
    @State private var live = false
    @State private var fullscreen = false
    @State private var sharing = false
    @State private var snapshot: URL?
    @State private var captureError: String?
    @State private var captureSaved = false

    var url: URL? { store.proxy?.cameraURL(printerIP: store.printerIP, accessCode: store.accessCode) }

    var body: some View {
        Card(title: "Camera", icon: "video.fill") {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black)
                if live {
                    CameraFrame(stream: stream).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    Button(action: play) {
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
                TimelineView(.periodic(from: .now, by: 2)) { context in
                    if let date = stream.lastFrame, context.date.timeIntervalSince(date) > 10 {
                        Label("Camera frame is stale; retry if it does not recover.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                    } else if stream.lastFrame == nil, let start = stream.startedAt, context.date.timeIntervalSince(start) > 15 {
                        Label("No camera frame yet. Check the proxy and printer live-view setting.", systemImage: "video.slash").font(.caption).foregroundStyle(.orange)
                    }
                }
                HStack {
                    Button("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") { fullscreen = true }
                    Button("Snapshot", systemImage: "camera") {
                        if let data = stream.image?.jpegData(compressionQuality: 0.9) {
                            let url = FileManager.default.temporaryDirectory.appendingPathComponent("LANtern-\(UUID().uuidString).jpg")
                            do { try data.write(to: url); snapshot = url; sharing = true } catch { captureError = error.localizedDescription }
                        }
                    }.disabled(stream.image == nil)
                    if let record = store.history.first(where: { $0.started != nil && !$0.terminal && $0.title == store.status.jobName }) {
                        Button("To journal") {
                            if let data = stream.image?.jpegData(compressionQuality: 0.9) {
                                do {
                                    let name = try store.saveJournalPhoto(data)
                                    var copy = record; copy.captures.append(.init(stage: "Manual", photo: name))
                                    store.library.update(copy); captureSaved = true
                                } catch { captureError = error.localizedDescription }
                            }
                        }.disabled(stream.image == nil)
                    }
                    Spacer()
                    if stream.error != nil { Button("Retry", systemImage: "arrow.clockwise", action: play) }
                    Button("Stop", systemImage: "stop.circle") { live = false; stream.stop() }
                }
                .buttonStyle(.bordered).font(.footnote)
            }
            if let captureError { Text(captureError).font(.caption).foregroundStyle(.red) }
            if captureSaved { Text("Saved to the current print journal.").font(.caption).foregroundStyle(.secondary) }
        }
        .onDisappear {
            guard !fullscreen else { return }
            live = false
            stream.stop()
        }
        .sheet(isPresented: $sharing) {
            if let snapshot { ShareSheet(items: [snapshot]) }
        }
        .fullScreenCover(isPresented: $fullscreen) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                CameraFrame(stream: stream).frame(maxWidth: .infinity, maxHeight: .infinity)
                Button { fullscreen = false } label: {
                    Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white).padding()
                }
            }
        }
    }

    private func play() {
        guard let url else { return }
        live = true
        stream.start(url)
    }
}
