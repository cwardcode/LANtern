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
