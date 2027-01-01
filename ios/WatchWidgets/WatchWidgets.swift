import SwiftUI
import WidgetKit

struct Entry: TimelineEntry { let date: Date; let state: String; let percent: Int }
struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { .init(date: Date(), state: "LANtern", percent: 0) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(read()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) { completion(.init(entries: [read()], policy: .after(Date().addingTimeInterval(300)))) }
    func read() -> Entry {
        let data = UserDefaults(suiteName: "group.com.cwardcode.lantern")?.dictionary(forKey: "watch") ?? [:]
        return .init(date: Date(), state: data["state"] as? String ?? "LANtern", percent: data["percent"] as? Int ?? 0)
    }
}
struct WatchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LANternWatch", provider: Provider()) { entry in
            VStack { Text(entry.state).font(.caption2); Text("\(entry.percent)%").font(.headline) }
        }.configurationDisplayName("LANtern").supportedFamilies([.accessoryRectangular, .accessoryCircular])
    }
}
@main struct WatchWidgets: WidgetBundle { var body: some Widget { WatchWidget() } }
