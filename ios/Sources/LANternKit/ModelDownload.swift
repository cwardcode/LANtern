import Foundation

/// Decides what the in-app browser should save and hand to the slicer.
public enum ModelDownload {
    public static func isSupported(_ name: String) -> Bool {
        ["stl", "3mf", "step", "stp", "zip"].contains((name as NSString).pathExtension.lowercased())
    }

    /// True when a response is a file to save rather than a page to show.
    public static func shouldSave(filename: String?, mimeType: String?, disposition: String?, canShow: Bool) -> Bool {
        if !canShow || disposition?.lowercased().hasPrefix("attachment") == true { return true }
        // Model files are sometimes served as text or with no useful type.
        guard mimeType?.lowercased() != "text/html", let filename else { return false }
        return isSupported(filename)
    }
}

public struct ModelDownloadItem: Codable, Identifiable, Hashable, Sendable {
    public enum State: String, Codable, Sendable { case downloading, complete, failed, cancelled }
    public var id = UUID()
    public var name: String
    public var title: String
    public var url: String
    public var modelID: String?
    public var state = State.downloading
    public var progress: Double?
    public var bytes: Int64 = 0
    public var expected: Int64 = 0
    public var date = Date()
    public var error: String?
    public var canResume = false
    public var savedModel: UUID?
    public init(name: String, title: String, url: String, modelID: String?) {
        self.name = name; self.title = title; self.url = url; self.modelID = modelID
    }
    public var label: String {
        switch state {
        case .downloading: return "Downloading"
        case .complete: return savedModel == nil ? "Downloaded" : "Saved to local library"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        }
    }
}
