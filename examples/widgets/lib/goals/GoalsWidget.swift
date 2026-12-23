import SwiftUI
import WidgetKit

struct GoalsEntry: TimelineEntry {
  let date: Date
}

struct GoalsProvider: TimelineProvider {
  func placeholder(in context: Context) -> GoalsEntry { GoalsEntry(date: .now) }

  func getSnapshot(in context: Context, completion: @escaping (GoalsEntry) -> Void) {
    completion(GoalsEntry(date: .now))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<GoalsEntry>) -> Void) {
    completion(Timeline(entries: [GoalsEntry(date: .now)], policy: .never))
  }
}

@main
struct GoalsWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "Goals", provider: GoalsProvider()) { entry in
      let content = Text(entry.date, style: .date).font(.headline)
      if #available(iOS 17, *) {
        content.containerBackground(.background, for: .widget)
      } else {
        content.padding()
      }
    }
    .configurationDisplayName("Goals")
    .description("Goals of the day.")
    .supportedFamilies([.systemSmall])
  }
}
