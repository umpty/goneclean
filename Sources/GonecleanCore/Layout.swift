import Foundation

/// Where everything is. Tests put all of it below a folder of their own.
package struct Layout: Sendable {
  package let home: String
  /// The library for all users.
  package let library: String
  package let applications: [String]
  package let ofSystem: [String]
  package let caskrooms: [String]
  /// Whether this is the real Mac, so that macOS can be asked about it.
  package let isReal: Bool

  package static func real(home: String) -> Layout {
    Layout(
      home: home,
      library: "/Library",
      applications: ["/Applications", "\(home)/Applications"],
      ofSystem: [
        "/System/Applications", "/System/Library/CoreServices",
        "/System/Volumes/Preboot/Cryptexes/App/System/Applications",
      ],
      caskrooms: ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"],
      isReal: true)
  }

  package static func below(_ root: String) -> Layout {
    Layout(
      home: "\(root)/home",
      library: "\(root)/Library",
      applications: ["\(root)/Applications", "\(root)/home/Applications"],
      ofSystem: ["\(root)/System/Applications"],
      caskrooms: ["\(root)/Caskroom"],
      isReal: false)
  }
}

/// What a file is for.
package enum Kind: String, Codable, Sendable, CaseIterable {
  case application, data, container, sharedContainer, settings, cache, web, windows, scripts,
    logs, recents, agent, daemon, helper, receipt
}

/// A folder in a library, and how the names in it are made from an identifier.
package struct Place: Sendable {
  package enum Form: Sendable {
    case suffix(String)
    /// `<identifier>.<UUID of this Mac>.plist`
    case byHost
    /// The identifier of a group and not of an application.
    case group
    /// Any identifier, of an application or a group.
    case either
    /// A job of launchd, whose content says what it belongs to.
    case job
  }

  package let folder: String
  package let kind: Kind
  package let forms: [Form]

  package static let ofUser: [Place] = [
    Place(folder: "Application Support", kind: .data, forms: [.suffix("")]),
    Place(folder: "Containers", kind: .container, forms: [.suffix("")]),
    Place(folder: "Group Containers", kind: .sharedContainer, forms: [.group]),
    Place(folder: "Application Scripts", kind: .scripts, forms: [.either]),
    Place(
      folder: "Preferences", kind: .settings,
      forms: [.suffix(".LSSharedFileList.plist"), .suffix(".plist")]),
    Place(folder: "Preferences/ByHost", kind: .settings, forms: [.byHost]),
    Place(folder: "Caches", kind: .cache, forms: [.suffix(".ShipIt"), .suffix("")]),
    Place(
      folder: "HTTPStorages", kind: .web, forms: [.suffix(".binarycookies"), .suffix("")]),
    Place(folder: "Cookies", kind: .web, forms: [.suffix(".binarycookies")]),
    Place(folder: "WebKit", kind: .web, forms: [.suffix("")]),
    Place(
      folder: "Saved Application State", kind: .windows, forms: [.suffix(".savedState")]),
    Place(folder: "Logs", kind: .logs, forms: [.suffix("")]),
    Place(
      folder: "Application Support/com.apple.sharedfilelist/"
        + "com.apple.LSSharedFileList.ApplicationRecentDocuments",
      kind: .recents,
      forms: [.suffix(".sfl4"), .suffix(".sfl3"), .suffix(".sfl2"), .suffix(".sfl")]),
    Place(folder: "LaunchAgents", kind: .agent, forms: [.job]),
  ]

  package static let ofEverybody: [Place] = [
    Place(folder: "Application Support", kind: .data, forms: [.suffix("")]),
    Place(folder: "Preferences", kind: .settings, forms: [.suffix(".plist")]),
    Place(folder: "Caches", kind: .cache, forms: [.suffix("")]),
    Place(folder: "Logs", kind: .logs, forms: [.suffix("")]),
    Place(folder: "LaunchAgents", kind: .agent, forms: [.job]),
    Place(folder: "LaunchDaemons", kind: .daemon, forms: [.job]),
    Place(folder: "PrivilegedHelperTools", kind: .helper, forms: [.suffix("")]),
  ]

  /// The identifiers that a name could stand for, the most exact reading first.
  package func identifiers(in name: String) -> [(Identifier, isGroup: Bool)] {
    var found: [(Identifier, isGroup: Bool)] = []
    for form in forms {
      switch form {
      case .suffix(let suffix):
        guard name.hasSuffix(suffix), let read = Identifier(String(name.dropLast(suffix.count)))
        else { continue }
        found.append((read, false))
        // The first form that fits is the exact one: "a.b.LSSharedFileList.plist" is a list of "a.b".
        if !suffix.isEmpty { return found }
      case .byHost:
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 4, parts.last == "plist",
          UUID(uuidString: String(parts[parts.count - 2])) != nil,
          let read = Identifier(parts.dropLast(2).joined(separator: "."))
        else { continue }
        found.append((read, false))
      case .group:
        if let read = Identifier(name) { found.append((read, true)) }
      case .either:
        if let read = Identifier(name) { found += [(read, false), (read, true)] }
      case .job: continue
      }
    }
    return found
  }
}
