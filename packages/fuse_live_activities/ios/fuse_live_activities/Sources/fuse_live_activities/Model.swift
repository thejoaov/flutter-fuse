#if os(iOS)
import ActivityKit
#endif
import Foundation

struct LiveBlock: Codable, Hashable {
  let type: String
  let text: String?
  let value: String?
  let progress: Double?
  let children: [LiveBlock]?
}

struct LiveAction: Codable, Hashable {
  let id: String
  let label: String
  let delta: Int64
}

struct LiveState: Codable, Hashable {
  let id: String
  let title: String
  let link: String
  let compact: String?
  let layout: LiveBlock?
  let data: [String: String]
  let visible: Bool
  let reminder: String?
  let idle: Int64?
  let actions: [LiveAction]
  var last: Int64?
  var deadline: Int64?
  var revision: String?
  var dismissed: Bool?
  var presented: Bool?
  var activityID: String?
  var action: String?

  static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
  var endDate: Date? { deadline.map { Date(timeIntervalSince1970: Double($0) / 1000) } }
  var staleDate: Date? {
    guard let idle, let last else { return nil }
    return Date(timeIntervalSince1970: (Double(max(last, deadline ?? last)) + Double(idle)) / 1000)
  }
  var inactive: Bool { staleDate.map { $0 <= Date() } ?? false }
  var shouldShow: Bool { visible && dismissed != true && !inactive }
  var running: Bool { (deadline ?? 0) > Self.now }

  mutating func apply(_ key: String, expected: String) -> Bool {
    guard revision == expected, presented == true, shouldShow, running,
          let item = actions.first(where: { $0.id == key }), let deadline else { return false }
    self.deadline = item.delta == 0 ? nil : deadline + item.delta
    last = Self.now
    action = key
    revision = UUID().uuidString
    return true
  }
}

#if os(iOS)
@available(iOS 16.1, *)
struct FuseLiveAttributes: ActivityAttributes {
  typealias ContentState = LiveState
  let id: String
}
#endif
