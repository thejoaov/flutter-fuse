import SwiftUI

struct SearchScreen: View {
    @Environment(\.fuseRouter) private var router
    var body: some View {
        Button("Recife") { router.back(result: "Recife") }
    }
}
