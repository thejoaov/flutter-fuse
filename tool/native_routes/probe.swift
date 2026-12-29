import SwiftUI

private let defaultTitle = "Start"
fileprivate func label() -> String { defaultTitle }
private struct Row: View {
    var body: some View { Text(label()) }
}

struct Probe: View {
    @FuseQuery var title: String = defaultTitle
    @Environment(\.fuseRouter) private var router
    @State private var started = false
    @State private var starts = 0
    @State private var stops = 0
    var body: some View {
        Row()
            .fuseFocusEffect {
                starts += 1
                return { stops += 1 }
            }
            .fuseCanPop(false) { $0.retry() }
            .onAppear {
                guard !started else { return }
                started = true
                Task {
                    try await Task.sleep(nanoseconds: 500_000_000)
                    let href = Routes.reply(slug: ["0042", "books"], tag: ["a", "b"]) + "&slug=99"
                    let result = try await router.push(href, as: [String: [String?]].self)
                    try await Task.sleep(nanoseconds: 500_000_000)
                    var mismatch = false
                    do {
                        _ = try await router.push(href, as: String.self)
                    } catch FuseRouteError.typeMismatch { mismatch = true }
                    try await Task.sleep(nanoseconds: 500_000_000)
                    let waiting = Task { try await router.push(href, as: String.self) }
                    try await Task.sleep(nanoseconds: 200_000_000)
                    waiting.cancel()
                    var cancelled = false
                    do {
                        _ = try await waiting.value
                    } catch FuseRouteError.cancelled { cancelled = true }
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                    if title == "Start" && label() == title && starts == 4 && stops == 3 && mismatch && cancelled {
                        router.back(result: result?["items"]?[0])
                    } else {
                        router.back(result: "focus=\(starts)/\(stops) mismatch=\(mismatch)")
                    }
                }
            }
    }
}
