import AppIntents
import SwiftUI
import WidgetKit

struct Goals: Codable {
  var done: Int
  var total: Int
}

// Saved with FuseWidgetData('goals') in Dart.
let goals = FuseWidgetData<Goals>("goals")

@available(iOS 17, *)
struct FinishGoal: AppIntent {
  static let title: LocalizedStringResource = "Finish a goal"

  func perform() async throws -> some IntentResult {
    goals.send("finish")
    goals.change { $0.done += 1 }
    return .result()
  }
}

struct GoalsView: View {
  let goals: Goals?

  var body: some View {
    let text = Text(goals.map { "\($0.done) of \($0.total)" } ?? "Open the app").font(.title2)
    if #available(iOS 17, *) {
      VStack {
        text.contentTransition(.numericText())
        if goals != nil { Button("Finish one", intent: FinishGoal()) }
      }
      .containerBackground(.background, for: .widget)
    } else {
      text.padding()
    }
  }
}

@main
struct GoalsWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(
      kind: "Goals", provider: goals.provider(sample: Goals(done: 3, total: 5))
    ) { entry in
      GoalsView(goals: entry.data)
    }
    .configurationDisplayName("Goals")
    .description("Goals of the day.")
    .supportedFamilies([.systemSmall])
  }
}
