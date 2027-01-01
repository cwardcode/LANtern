import UniformTypeIdentifiers
import UIKit

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let group = "group.com.cwardcode.lantern"
        let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent("shared-imports")
        if let dir { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        let groupTask = DispatchGroup()
        for provider in providers {
            for type in [UTType.data.identifier, UTType.fileURL.identifier, "public.item"] where provider.hasItemConformingToTypeIdentifier(type) {
                groupTask.enter()
                provider.loadItem(forTypeIdentifier: type) { item, _ in
                    defer { groupTask.leave() }
                    guard let url = item as? URL ?? (item as? Data).flatMap({ URL(dataRepresentation: $0, relativeTo: nil) }) else { return }
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let name = url.lastPathComponent
                    guard ["stl","3mf","step","stp","zip"].contains(url.pathExtension.lowercased()) else { return }
                    if let dir {
                        let target = dir.appendingPathComponent("\(UUID().uuidString)-\(name)")
                        try? FileManager.default.copyItem(at: url, to: target)
                    } else if let data = try? Data(contentsOf: url), data.count <= 200 * 1024 * 1024,
                              let pasteboard = UIPasteboard(name: UIPasteboard.Name("com.cwardcode.lantern.import"), create: true) {
                        var items = pasteboard.items
                        items.append([UTType.data.identifier: data, UTType.plainText.identifier: name])
                        pasteboard.setItems(items,
                                            options: [.expirationDate: Date().addingTimeInterval(300)])
                    }
                }
                break
            }
        }
        groupTask.notify(queue: .main) { self.close() }
    }
    private func close() { extensionContext?.completeRequest(returningItems: [], completionHandler: nil) }
}
