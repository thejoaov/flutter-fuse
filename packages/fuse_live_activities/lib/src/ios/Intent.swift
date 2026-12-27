import AppIntents

@available(iOS 17, *)
struct FuseLiveIntent: LiveActivityIntent {
  static var title: LocalizedStringResource = "Change timer"
  static var openAppWhenRun: Bool = false
  @Parameter(title: "Session") var session: String
  @Parameter(title: "Revision") var revision: String
  @Parameter(title: "Action") var action: String

  init() {}
  init(_ session: String, _ revision: String, _ action: String) {
    self.session = session
    self.revision = revision
    self.action = action
  }

  func perform() async throws -> some IntentResult {
    // HOST_ACTION
    return .result()
  }
}
