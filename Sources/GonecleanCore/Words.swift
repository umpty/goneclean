import Foundation
package import GonecleanFiles

/// Everything that is shown to people goes through here.
package enum Words {
  /// Writes out what would deceive the reader: line breaks, escape codes, and characters that are invisible or turn
  /// the direction of the text.
  package static func plain(_ text: String) -> String {
    var clean = ""
    for scalar in text.unicodeScalars {
      switch scalar.properties.generalCategory {
      case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse,
        .unassigned:
        clean += "\\u{\(String(scalar.value, radix: 16))}"
      case .spaceSeparator where scalar != " ":
        clean += "\\u{\(String(scalar.value, radix: 16))}"
      default: clean.unicodeScalars.append(scalar)
      }
    }
    return clean
  }

  package static func size(_ bytes: Int64) -> String {
    let units = ["bytes", "KB", "MB", "GB", "TB"]
    var value = Double(max(0, bytes))
    var unit = 0
    while value >= 999.5, unit < units.count - 1 {
      value /= 1000
      unit += 1
    }
    if unit == 0 || value >= 99.95 { return "\(Int(value.rounded())) \(units[unit])" }
    let tenths = Int((value * 10).rounded())
    return "\(tenths / 10).\(tenths % 10) \(units[unit])"
  }

  /// A path as people write it.
  package static func place(_ path: String, home: String) -> String {
    plain(path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path)
  }

  /// A plus means that something in it could not be read.
  package static func size(_ measure: Measure) -> String {
    if measure.unread == 0 { return size(measure.bytes) }
    return measure.bytes == 0 ? "Not known" : "\(size(measure.bytes))+"
  }

  package static func count(_ things: Int) -> String {
    things == 1 ? "1 thing" : "\(things) things"
  }

  package static func kind(_ kind: Kind) -> String {
    switch kind {
    case .application: "Application"
    case .data: "Data"
    case .container: "Container"
    case .sharedContainer: "Shared container"
    case .settings: "Settings"
    case .cache: "Cache"
    case .web: "Web data"
    case .windows: "Open windows"
    case .scripts: "Scripts"
    case .logs: "Logs"
    case .recents: "Recent documents"
    case .agent: "Background agent"
    case .daemon: "Background service"
    case .helper: "Helper"
    case .receipt: "Homebrew"
    }
  }

  package static let documents = "has documents in it"
  package static let password = "needs an administrator"

  package static func names(_ names: [String]) -> String {
    names.count > 3
      ? "\(names.prefix(2).joined(separator: ", ")) and \(names.count - 2) more"
      : names.joined(separator: ", ")
  }

  package static func reason(_ reason: Item.Reason) -> String {
    switch reason {
    case .shared(let names): "used by \(self.names(names))"
    case .syncs: "syncs with iCloud"
    case .ofApple: "used by macOS"
    case .link: "is a link"
    case .access: "needs Full Disk Access"
    case .unsure: "no other copy of the application could be looked for"
    }
  }

  package static func obstacle(_ obstacle: Finding.Obstacle) -> String {
    switch obstacle {
    case .ofMacOS: "it is a part of macOS"
    case .itself: "it is this program"
    case .systemExtension:
      "it has a system extension, which only the Finder or its own uninstaller removes"
    case .notInFolder: "it is not in a folder for applications"
    }
  }

  package static func source(_ source: Application.Source) -> String {
    switch source {
    case .macOS: "macOS"
    case .store: "App Store"
    case .homebrew: "Homebrew"
    case .other: "Other"
    }
  }
}
