import SwiftUI
import WidgetKit

struct StreakEntry: TimelineEntry {
  let date: Date
  let days: Int
}

struct StreakProvider: TimelineProvider {
  private var current: StreakEntry {
    let days = UserDefaults(suiteName: "group.dev.fuse.streaks")?.integer(forKey: "days")
    return StreakEntry(date: .now, days: days ?? 0)
  }

  func placeholder(in context: Context) -> StreakEntry { StreakEntry(date: .now, days: 7) }

  func getSnapshot(in context: Context, completion: @escaping (StreakEntry) -> Void) {
    completion(current)
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<StreakEntry>) -> Void) {
    completion(Timeline(entries: [current], policy: .never))
  }
}

struct StreakView: View {
  let entry: StreakEntry

  var body: some View {
    let content = VStack {
      Text("\(entry.days)").font(.largeTitle.bold()).foregroundColor(Color("AccentColor"))
      Text("days in a row").font(.caption)
    }
    if #available(iOS 17, *) {
      content.containerBackground(.background, for: .widget)
    } else {
      content.padding()
    }
  }
}

@main
struct StreakWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "StreakWidget", provider: StreakProvider()) { entry in
      StreakView(entry: entry)
    }
    .configurationDisplayName("Streak")
    .description("Days in a row.")
    .supportedFamilies([.systemSmall])
  }
}
