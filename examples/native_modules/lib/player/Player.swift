import SwiftUI

struct Player: View {
  let props: PlayerProps

  @State private var elapsed = 0
  @State private var isPlaying = false
  private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

  var body: some View {
    VStack(spacing: 12) {
      Text(props.title).font(.headline)
      ProgressView(value: Double(min(elapsed, props.duration)), total: Double(props.duration))
      Button(isPlaying ? "Pause" : "Play", action: toggle)
        .buttonStyle(.borderedProminent)
      Text("SwiftUI, \(elapsed) of \(props.duration) s").font(.caption)
    }
    .padding()
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color(.secondarySystemBackground))
    .onReceive(clock) { _ in tick() }
  }

  private func toggle() {
    if elapsed >= props.duration { elapsed = 0 }
    isPlaying.toggle()
  }

  private func tick() {
    guard isPlaying else { return }
    elapsed += 1
    guard elapsed >= props.duration else { return }
    isPlaying = false
    props.onEnded(elapsed)
  }
}
