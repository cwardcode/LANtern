import ActivityKit
import SwiftUI
import WidgetKit

@main
struct LANternWidgets: WidgetBundle {
    var body: some Widget {
        PrintLiveActivity()
        StatusWidget()
    }
}

// MARK: Live Activity (lock screen + Dynamic Island)

struct PrintLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PrintActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "printer.fill")
                    Text(context.attributes.jobName).font(.headline).lineLimit(1)
                    Spacer()
                    Text("\(context.state.percent)%").font(.title3.bold().monospacedDigit())
                }
                if let name = context.attributes.printerName { Text(name).font(.caption).foregroundStyle(.secondary) }
                ProgressView(value: Double(context.state.percent), total: 100).tint(.green)
                HStack {
                    Text(remaining(context.state.remainingMinutes))
                    Spacer()
                    Text("Layer \(context.state.layer)/\(context.state.totalLayers)")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Text("\(context.state.percent)%").font(.title2.bold()) }
                DynamicIslandExpandedRegion(.trailing) { Text(remaining(context.state.remainingMinutes)) }
                DynamicIslandExpandedRegion(.bottom) {
                    ProgressView(value: Double(context.state.percent), total: 100).tint(.green)
                }
            } compactLeading: {
                Image(systemName: "printer.fill")
            } compactTrailing: {
                Text("\(context.state.percent)%").monospacedDigit()
            } minimal: {
                Text("\(context.state.percent)").monospacedDigit()
            }
        }
    }
}

func remaining(_ minutes: Int) -> String { minutes > 0 ? "\(minutes / 60)h \(minutes % 60)m left" : "—" }

// MARK: Home-screen widget

struct StatusEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct StatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> StatusEntry { StatusEntry(date: .now, snapshot: nil) }

    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) { completion(load()) }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
        completion(Timeline(entries: [load()], policy: .after(.now + 900)))
    }

    private func load() -> StatusEntry {
        let data = UserDefaults(suiteName: WidgetSnapshot.groupID())?.data(forKey: WidgetSnapshot.groupKey)
        return StatusEntry(date: .now, snapshot: data.flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) })
    }
}

struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LANternStatus", provider: StatusProvider()) { entry in
            VStack(alignment: .leading, spacing: 6) {
                if let s = entry.snapshot {
                    Text(s.jobName.isEmpty ? s.state.capitalized : s.jobName).font(.headline).lineLimit(1)
                    ProgressView(value: Double(s.percent), total: 100).tint(.green)
                    Text("\(s.percent)% · \(remaining(s.remainingMinutes))").font(.caption)
                    Text(String(format: "Nozzle %.0f° · Bed %.0f°", s.nozzle, s.bed)).font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text("Open LANtern to connect").font(.footnote)
                }
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Printer status")
        .description("Progress and temperatures from your printer.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
