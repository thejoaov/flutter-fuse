import ActivityKit
import Flutter
import Foundation
import UserNotifications

public final class FuseLiveActivitiesPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "fuse_live_activities", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(FuseLiveActivitiesPlugin(), channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    Task { @MainActor in
      do {
        result(try await LiveStore.shared.run(call.method, call.arguments as? String ?? "{}"))
      } catch {
        result(FlutterError(code: error is Conflict ? "conflict" : "activity",
                            message: String(describing: error), details: nil))
      }
    }
  }

  // LiveActivityIntent runs in the application process, even before Flutter starts.
  @MainActor public static func perform(id: String, revision: String, action: String) async throws {
    let args = try JSONEncoder().encode(["id": id, "expected": revision, "action": action])
    _ = try await LiveStore.shared.run("action", String(decoding: args, as: UTF8.self))
  }
}

private struct Conflict: Error {}
private enum StoreError: Error { case missingAppGroup, invalidRequest }

// Serialize the entire transaction, including suspension during ActivityKit calls.
@MainActor private final class LiveStore {
  static let shared = LiveStore()
  private var tail: Task<Void, Never>?
  private var observing = Set<String>()

  @available(iOS 16.1, *)
  private func observe(_ item: Activity<FuseLiveAttributes>) {
    guard observing.insert(item.id).inserted else { return }
    Task {
      defer { observing.remove(item.id) }
      for await change in item.activityStateUpdates {
        if change == .ended { break }
        if change == .dismissed {
          let input = try JSONEncoder().encode(["id": item.attributes.id, "activity": item.id])
          _ = try await run("dismiss", String(decoding: input, as: UTF8.self))
          break
        }
      }
    }
  }

  private let center = UNUserNotificationCenter.current()

  func run(_ method: String, _ json: String) async throws -> String {
    let previous = tail
    let operation = Task {
      await previous?.value
      return try await execute(method, Data(json.utf8))
    }
    tail = Task { _ = await operation.result }
    return try await operation.value
  }

  private func execute(_ method: String, _ input: Data) async throws -> String {
    if method == "requestNotifications" {
      _ = try await center.requestAuthorization(options: [.alert, .sound])
    }
    let alerts = await center.notificationSettings().authorizationStatus
    let authorized = alerts == .authorized || alerts == .provisional || alerts == .ephemeral
    var cards = false
    if #available(iOS 16.1, *) { cards = ActivityAuthorizationInfo().areActivitiesEnabled }
    if method == "availability" || method == "requestNotifications" {
      var interactive = false
      if #available(iOS 17, *) { interactive = cards }
      return String(decoding: try JSONEncoder().encode([
        "cards": cards, "alerts": authorized, "actions": interactive, "promotion": false
      ]), as: UTF8.self)
    }
    guard let group = Bundle.main.object(forInfoDictionaryKey: "FuseLiveGroup") as? String,
          let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    else { throw StoreError.missingAppGroup }
    guard let args = try JSONSerialization.jsonObject(with: input) as? [String: Any],
          let id = args["id"] as? String, id.range(of: "^[a-zA-Z0-9_-]{1,100}$", options: .regularExpression) != nil
    else { throw StoreError.invalidRequest }
    let key = "fuse.live." + id
    let file = folder.appendingPathComponent(key + ".json")
    let exists = FileManager.default.fileExists(atPath: file.path)
    if method == "end" {
      cancel(key)
      if #available(iOS 16.1, *) { await remove(id) }
      if exists { try FileManager.default.removeItem(at: file) }
      return "{}"
    }
    var old = exists ? try JSONDecoder().decode(LiveState.self, from: Data(contentsOf: file)) : nil
    if #available(iOS 16.1, *), let current = active(id) { observe(current) }
    if method == "dismiss" {
      guard var saved = old, saved.presented == true,
            saved.activityID == args["activity"] as? String else { return "{}" }
      saved.dismissed = true
      saved.presented = false
      saved.revision = UUID().uuidString
      try persist(saved, file)
      return "{}"
    }
    if #available(iOS 16.1, *), var saved = old, saved.presented == true, active(id) == nil {
      // An unexplained disappearance is treated conservatively on cold launch.
      saved.presented = false
      if cards { saved.dismissed = true }
      saved.revision = UUID().uuidString
      try persist(saved, file)
      old = saved
    }
    let expected = args["expected"] as? String
    var state: LiveState
    switch method {
    case "read":
      guard let old else { return "{}" }
      return try snapshot(old)
    case "save":
      guard old?.revision == expected else { throw Conflict() }
      state = try JSONDecoder().decode(LiveState.self, from: input)
      state.dismissed = old?.dismissed
      state.revision = UUID().uuidString
    case "action":
      guard var saved = old, let expected, let actionId = args["action"] as? String,
            saved.apply(actionId, expected: expected) else { return "{}" }
      state = saved
    default: throw StoreError.invalidRequest
    }
    state.presented = old?.presented ?? false
    if #available(iOS 16.1, *) {
      if cards && state.shouldShow {
        state.presented = true
        // A failed initial request leaves the prior checkpoint and reminder intact.
        let activity = try await display(state)
        state.activityID = activity.id
        observe(activity)
      } else {
        await remove(id)
        state.presented = false
      }
    }
    try persist(state, file)
    cancel(key)
    if authorized, let text = state.reminder, let date = state.endDate, date > Date() {
      let content = UNMutableNotificationContent()
      content.body = text
      content.sound = .default
      content.userInfo = ["link": state.link, "id": id]
      let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
      try await center.add(UNNotificationRequest(identifier: key, content: content, trigger: trigger))
    }
    return try snapshot(state)
  }

  private func cancel(_ key: String) {
    center.removePendingNotificationRequests(withIdentifiers: [key])
    center.removeDeliveredNotifications(withIdentifiers: [key])
  }

  private func persist(_ state: LiveState, _ file: URL) throws {
    try JSONEncoder().encode(state).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  private func snapshot(_ state: LiveState) throws -> String {
    var body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as! [String: Any]
    body["inactive"] = state.inactive
    return String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
  }

  @available(iOS 16.1, *)
  private func active(_ id: String) -> Activity<FuseLiveAttributes>? {
    Activity<FuseLiveAttributes>.activities.first {
      $0.attributes.id == id && $0.activityState != .ended && $0.activityState != .dismissed
    }
  }

  @available(iOS 16.1, *)
  private func remove(_ id: String) async {
    for item in Activity<FuseLiveAttributes>.activities where item.attributes.id == id {
      if #available(iOS 16.2, *) { await item.end(nil, dismissalPolicy: .immediate) }
      else { await item.end(using: nil, dismissalPolicy: .immediate) }
    }
  }

  @available(iOS 16.1, *)
  private func display(_ state: LiveState) async throws -> Activity<FuseLiveAttributes> {
    let attributes = FuseLiveAttributes(id: state.id)
    let current = active(state.id)
    if #available(iOS 16.2, *) {
      let content = ActivityContent(state: state, staleDate: state.staleDate)
      if let current { await current.update(content); return current }
      else { return try Activity.request(attributes: attributes, content: content, pushType: nil) }
    } else if let current { await current.update(using: state); return current }
    else { return try Activity.request(attributes: attributes, contentState: state, pushType: nil) }
  }
}
