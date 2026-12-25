import Foundation
import WidgetKit

/// Saves the data that the native widgets read, and hands over their actions.
///
/// The extensions have the other half. `ios_data.dart` describes the files.
struct FuseWidgetData {
  let name: String
  let folder: URL
  let kinds: [String]

  static var config: [String: Any]? {
    Bundle.main.object(forInfoDictionaryKey: "FuseWidgets") as? [String: Any]
  }

  static var appGroup: String? { config?["appGroup"] as? String }

  /// The kinds of the widgets that read each data.
  static var readers: [String: [String]] { config?["data"] as? [String: [String]] ?? [:] }

  /// Nil when no widget reads the data on iOS.
  init?(_ name: String) throws {
    guard let kinds = Self.readers[name], let group = Self.appGroup else { return nil }
    self.name = name
    self.kinds = kinds
    folder = try Self.container(group).appendingPathComponent("fuse_widgets_data/\(name)")
  }

  static func container(_ group: String) throws -> URL {
    guard
      let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    else { throw AppGroupError(group: group) }
    return url
  }

  /// `entries` is a JSON list, in order.
  func update(_ entries: String) throws {
    let saved: [String: Any] = [
      "version": UUID().uuidString,
      "session": load(file)?["session"] as? String ?? UUID().uuidString,
      "entries": try JSONSerialization.jsonObject(with: Data(entries.utf8)),
    ]
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: saved).write(to: file, options: .atomic)
    reload()
  }

  func clear() throws {
    for url in [file, folder.appendingPathComponent("change.json")] + actions()
    where FileManager.default.fileExists(atPath: url.path) {
      try FileManager.default.removeItem(at: url)
    }
    reload()
  }

  /// The oldest action that waits, as JSON.
  func next() -> String? {
    let session = load(file)?["session"] as? String
    for url in actions() {
      if let session = session, let action = load(url), action["session"] as? String == session,
        let data = try? JSONSerialization.data(withJSONObject: action)
      {
        return String(data: data, encoding: .utf8)
      }
      // A tap that crossed a clear.
      try? FileManager.default.removeItem(at: url)
    }
    return nil
  }

  func remove(_ id: String) throws {
    for url in actions() where url.lastPathComponent.hasSuffix("-\(id).json") {
      try FileManager.default.removeItem(at: url)
    }
  }

  private var file: URL { folder.appendingPathComponent("data.json") }

  /// The files of the actions, oldest first.
  private func actions() -> [URL] {
    let files = try? FileManager.default.contentsOfDirectory(
      at: folder.appendingPathComponent("actions"), includingPropertiesForKeys: nil)
    return (files ?? [])
      .filter { $0.pathExtension == "json" }
      .sorted { $0.lastPathComponent < $1.lastPathComponent }
  }

  private func load(_ url: URL) -> [String: Any]? {
    (try? Data(contentsOf: url)).flatMap {
      (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any]
    }
  }

  private func reload() {
    guard #available(iOS 14, *) else { return }
    for kind in kinds { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
  }
}

struct AppGroupError: Error {
  let group: String

  var message: String { "The app cannot open the App Group \(group). Check its signing." }
}
