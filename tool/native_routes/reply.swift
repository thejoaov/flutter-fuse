import SwiftUI

private let defaultTitle = "Recife"
fileprivate func label() -> String { defaultTitle }
private struct Row: View {
    var body: some View { Text(label()) }
}

struct Reply: View {
    @FuseQuery var title: String = defaultTitle
    let slug: [String]
    @FuseQuery var tag: [String]?
    @Environment(\.fuseRouter) private var router
    var body: some View {
        Row().onAppear {
            Task {
                try await Task.sleep(nanoseconds: 500_000_000)
                let valid = slug == ["0042", "books"] && tag == ["a", "b"] &&
                    router.params["slug"] == "0042" && router.query["slug"] == "99"
                router.back(result: ["items": [valid && title == label() ? title : "invalid", nil]])
            }
        }
    }
}
