import ActivityKit
import SwiftUI
import WidgetKit

@available(iOS 16.1, *)
struct FuseLiveWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: FuseLiveAttributes.self) { context in
      LiveCard(context: context).padding().widgetURL(URL(string: context.state.link))
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.center) { LiveCard(context: context) }
      } compactLeading: {
        Image(systemName: "timer")
      } compactTrailing: {
        CompactLive(context: context)
      } minimal: {
        CompactLive(context: context)
      }.widgetURL(URL(string: context.state.link))
    }
  }
}

@available(iOS 16.1, *)
private struct CompactLive: View {
  let context: ActivityViewContext<FuseLiveAttributes>
  var body: some View {
    let state = context.state
    if !context.expired && !state.inactive {
      if let date = state.endDate, state.running {
        Countdown(end: date).lineLimit(1).minimumScaleFactor(0.65).frame(maxWidth: 54)
      } else {
        Text(state.compact ?? state.title).lineLimit(1)
      }
    } else {
      Image(systemName: "clock")
    }
  }
}

@available(iOS 16.1, *)
private struct LiveCard: View {
  let context: ActivityViewContext<FuseLiveAttributes>
  var body: some View {
    let state = context.state
    if context.expired || state.inactive {
      Image(systemName: "clock")
    } else {
      VStack(alignment: .leading, spacing: 6) {
        Text(state.title).font(.headline).lineLimit(1)
        if let layout = state.layout { BlockView(block: layout, state: state) }
        if #available(iOS 17, *), state.running, let revision = state.revision {
          HStack {
            ForEach(state.actions, id: \.id) { action in
              Button(intent: FuseLiveIntent(state.id, revision, action.id)) { Text(action.label) }
            }
          }
        }
      }
    }
  }
}

@available(iOS 16.1, *)
private struct BlockView: View {
  let block: LiveBlock
  let state: LiveState
  var children: some View {
    ForEach(Array((block.children ?? []).enumerated()), id: \.offset) { _, child in
      AnyView(BlockView(block: child, state: state))
    }
  }
  var body: some View {
    switch block.type {
    case "row": HStack { children }
    case "column": VStack(alignment: .leading) { children }
    case "icon": Image(systemName: block.text ?? "timer").accessibilityLabel(block.value ?? "")
    case "metric": Text([block.text, block.value].compactMap { $0 }.joined(separator: " ")).bold()
    case "subtitle": Text(block.text ?? "").font(.subheadline).foregroundStyle(.secondary)
    case "progress": ProgressView(value: block.progress ?? 0)
    case "countdown":
      if let end = state.endDate, state.running { Countdown(end: end) }
    default: Text(block.text ?? "")
    }
  }
}

@available(iOS 16.1, *)
private struct Countdown: View {
  let end: Date
  var body: some View {
    let now = Date()
    Text(timerInterval: now...max(now, end), countsDown: true).monospacedDigit()
  }
}

@available(iOS 16.1, *)
private extension ActivityViewContext where Attributes == FuseLiveAttributes {
  var expired: Bool {
    if #available(iOS 16.2, *) { return isStale }
    return state.inactive
  }
}
