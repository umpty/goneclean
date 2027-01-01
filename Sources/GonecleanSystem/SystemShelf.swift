package import Foundation
package import GonecleanCore
import GonecleanFiles

/// The Dock and the widgets of this Mac. Of a Mac in a folder there is only the file of the Dock.
package struct SystemShelf: ShelfSettings {
  private static let patience: TimeInterval = 20
  private static let key = "persistent-apps"
  private static let domain = "com.apple.dock"

  private let layout: Layout

  package init(layout: Layout) { self.layout = layout }

  private var file: URL {
    URL(filePath: "\(layout.home)/Library/Preferences/\(Self.domain).plist")
  }

  package func dock() -> Data? {
    let tiles: Any?
    if layout.isReal {
      CFPreferencesAppSynchronize(Self.domain as CFString)
      tiles = CFPreferencesCopyAppValue(Self.key as CFString, Self.domain as CFString)
    } else {
      tiles = NSDictionary(contentsOf: file)?[Self.key]
    }
    return tiles.flatMap {
      try? PropertyListSerialization.data(fromPropertyList: $0, format: .binary, options: 0)
    }
  }

  package func setDock(_ tiles: Data) -> Bool {
    guard let list = unsafe try? PropertyListSerialization.propertyList(from: tiles, format: nil)
    else { return false }
    guard layout.isReal else {
      let all = NSMutableDictionary(contentsOf: file) ?? [:]
      all[Self.key] = list
      return all.write(to: file, atomically: true)
    }
    // A Dock that is just ending writes its old list, so the change waits until one runs again.
    _ = Self.soon {
      Processes.all().contains { $0.path.hasSuffix("/Dock.app/Contents/MacOS/Dock") }
    }
    CFPreferencesSetAppValue(
      Self.key as CFString, list as CFPropertyList, Self.domain as CFString)
    guard CFPreferencesAppSynchronize(Self.domain as CFString) else { return false }
    // The Dock reads its list when it starts, and launchd starts it at once.
    return Self.soon {
      Tool.run("/usr/bin/killall", ["Dock"], patience: Self.patience)?.status == 0
    }
  }

  /// Tries for ten seconds, because the Dock takes a while to start again.
  private static func soon(_ isDone: () -> Bool) -> Bool {
    for _ in 0..<100 {
      if isDone() { return true }
      usleep(100_000)
    }
    return false
  }

  package func isOn(widget: Identifier) -> Bool? {
    guard layout.isReal,
      let answer = Tool.run(
        "/usr/bin/pluginkit", ["-m", "-i", widget.text], patience: Self.patience),
      answer.status == 0
    else { return nil }
    let text = String(decoding: answer.output, as: UTF8.self)
    guard text.contains(widget.text) else { return nil }
    // A line begins with a minus when somebody switched it off.
    return !text.drop(while: \.isWhitespace).hasPrefix("-")
  }

  package func set(widget: Identifier, isOn: Bool) -> Bool {
    guard layout.isReal else { return false }
    let election = isOn ? "default" : "ignore"
    return Tool.run(
      "/usr/bin/pluginkit", ["-e", election, "-i", widget.text], patience: Self.patience)?.status
      == 0
  }
}
