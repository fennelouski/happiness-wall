import SwiftUI
import WidgetKit

private struct MemoryEntry: TimelineEntry {
    let date: Date
    let memory: WallWidgetBridge.Snapshot?
}

private struct MemoryProvider: TimelineProvider {
    func placeholder(in context: Context) -> MemoryEntry { .init(date: .now, memory: nil) }
    func getSnapshot(in context: Context, completion: @escaping (MemoryEntry) -> Void) {
        completion(.init(date: .now, memory: context.isPreview ? nil : WallWidgetBridge.recent()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<MemoryEntry>) -> Void) {
        completion(Timeline(entries: [.init(date: .now, memory: WallWidgetBridge.recent())], policy: .never))
    }
}

private struct MemoryWidgetView: View {
    let entry: MemoryEntry
    #if os(watchOS)
    @Environment(\.widgetFamily) private var family
    #endif
    var body: some View {
        Group {
            #if os(watchOS)
            if family == .accessoryCircular {
                Image(systemName: "heart.fill").accessibilityLabel("Happiness Wall")
            } else {
                memory
            }
            #else
            memory
            #endif
        }
        .containerBackground(for: .widget) { paper }
    }

    private var memory: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let note = entry.memory {
                Text(note.text).font(.system(.body, design: .serif, weight: .semibold))
                    .lineLimit(5).minimumScaleFactor(0.65).privacySensitive()
                Text(note.date, format: .dateTime.month(.abbreviated).day())
                    .font(.system(.caption2, design: .monospaced)).privacySensitive()
            } else {
                Text("Happiness Wall").font(.system(.headline, design: .serif)).widgetAccentable()
                Text("No notes yet").font(.caption2)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
    private var paper: Color {
        switch entry.memory?.paper {
        case "pink": Color(red: 0.93, green: 0.66, blue: 0.63)
        case "blue": Color(red: 0.63, green: 0.78, blue: 0.9)
        case "green": Color(red: 0.73, green: 0.81, blue: 0.60)
        case "lavender": Color(red: 0.81, green: 0.72, blue: 0.89)
        default: Color(red: 0.96, green: 0.82, blue: 0.51)
        }
    }
}

@main struct HappinessWallWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WallWidgetBridge.kind, provider: MemoryProvider()) { entry in
            MemoryWidgetView(entry: entry)
                .environment(\.colorScheme, .light)
        }
        .configurationDisplayName("Happiness Wall")
        .description("A recent memory from your wall.")
        #if os(watchOS)
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
        #else
        .supportedFamilies([.systemSmall, .systemMedium])
        #endif
    }
}
