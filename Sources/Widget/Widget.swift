import SwiftUI
import WidgetKit

@main
struct OMLXWidgets: WidgetBundle {
    var body: some Widget { OMLXWidget() }
}

struct OMLXWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.hainesy.omlx-bar.status", provider: Provider()) { entry in
            EntryView(entry: entry)
            // Drawn for its dark tile in every appearance, like Bambu Bar and the Weather widget.
            .environment(\.colorScheme, .dark)
            .containerBackground(for: .widget) { Backdrop() }
            // The app answers this by opening the dashboard logged in, so the key stays in the app.
            .widgetURL(URL(string: "omlxbar://dashboard")!)
        }
        .configurationDisplayName("oMLX")
        .description("Local LLM server: state, model, power draw, memory and today's tokens.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct Entry: TimelineEntry {
    var date: Date
    var snapshot: Snapshot
}

struct EntryView: View {
    var entry: Entry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemMedium: MediumWidgetView(s: entry.snapshot, date: entry.date)
        default: SmallWidgetView(s: entry.snapshot, date: entry.date)
        }
    }
}

/// Asks the menu bar app for its snapshot. The app reloads the widget when something changes; the timeline's
/// own refresh is only the fallback that turns a quit app into "Offline".
struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), snapshot: .preview) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        if context.isPreview { return completion(placeholder(in: context)) }
        Task { completion(Entry(date: Date(), snapshot: await fetch())) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        Task {
            let now = Date()
            let entry = Entry(date: now, snapshot: await fetch())
            completion(Timeline(entries: [entry], policy: .after(now.addingTimeInterval(15 * 60))))
        }
    }

    private func fetch() async -> Snapshot {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:47823/snapshot")!, timeoutInterval: 3)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let s = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            var offline = Snapshot()
            offline.appMissing = true
            return offline
        }
        return s
    }
}
