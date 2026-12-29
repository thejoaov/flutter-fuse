import SwiftUI

struct ProfileScreen: View {
    let id: String
    @FuseQuery var tag: [String]?
    @FuseQuery var tab: String = "overview"
    @Environment(\.fuseRouter) private var router
    @State private var city = "Select city"

    @State private var locked = false
    @State private var attempt: FuseExitAttempt?

    var body: some View {
        VStack(spacing: 20) {
            Text("SwiftUI · \(id) · \(tab) · \(tag?.joined(separator: ",") ?? "")")
            Button(city) {
                Task {
                    do {
                        city = try await router.push(Routes.cities(), as: String.self) ?? "Select city"
                    } catch {
                        city = String(describing: error)
                    }
                }
            }
            if router.canOpen(Routes.search()) {
                Button("Select in SwiftUI") {
                    Task {
                        do {
                            city = try await router.push(Routes.search(), as: String.self) ?? city
                        } catch {
                            city = String(describing: error)
                        }
                    }
                }
            }
            Button(locked ? "Unlock exit" : "Lock exit") { locked.toggle() }
            Button("Return to Flutter") { router.back(result: city) }
            if let attempt {
                Button("Confirm exit") { attempt.retry() }
            }
        }
        .fuseCanPop(!locked) { attempt = $0 }
        .fuseFocusEffect(dependencies: [id]) {
            attempt = nil
            return nil
        }
    }
}
