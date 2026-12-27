import Foundation
import GonecleanCore
import GonecleanFiles

struct Signatures: SignatureReader {
  var known: [String: Signature] = [:]
  var unreadable: Set<String> = []

  func signature(of path: String) -> Signature? {
    unreadable.contains(path) ? nil : known[path] ?? Signature()
  }
}

/// A Mac in a temporary folder, with applications that were made up.
final class Stage {
  let root: String
  let layout: Layout
  var signatures = Signatures()

  init() throws {
    let place = FileManager.default.temporaryDirectory.appending(
      path: "goneclean-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    // The temporary folder of macOS is behind a link, and Foundation hides that.
    let path = place.path(percentEncoded: false)
    root = path.hasPrefix("/var/") ? "/private\(path)" : path
    layout = .below(root)
    for folder in ["Applications", "home/Applications", "home/Library", "Library"] {
      try FileManager.default.createDirectory(
        atPath: "\(root)/\(folder)", withIntermediateDirectories: true)
    }
  }

  deinit { try? FileManager.default.removeItem(atPath: root) }

  @discardableResult
  func file(_ path: String, _ text: String = "content") throws -> String {
    let whole = "\(root)/\(path)"
    try FileManager.default.createDirectory(
      atPath: (whole as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try Data(text.utf8).write(to: URL(filePath: whole))
    return whole
  }

  @discardableResult
  func link(_ path: String, to target: String) throws -> String {
    let whole = "\(root)/\(path)"
    try FileManager.default.createDirectory(
      atPath: (whole as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(atPath: whole, withDestinationPath: target)
    return whole
  }

  /// Writes a bundle, and remembers what its signature should say.
  @discardableResult
  func bundle(_ path: String, _ identifier: String?, _ signature: Signature? = nil) throws -> String
  {
    let whole = "\(root)/\(path)"
    var facts: [String: Any] = ["CFBundleShortVersionString": "1.0"]
    facts["CFBundleIdentifier"] = identifier
    try list("\(path)/Contents/Info.plist", facts)
    try file("\(path)/Contents/MacOS/program", "#!/bin/sh\n")
    signatures.known[whole] = signature
    return whole
  }

  func list(_ path: String, _ facts: [String: Any]) throws {
    let data = try PropertyListSerialization.data(fromPropertyList: facts, format: .xml, options: 0)
    try file(path, String(decoding: data, as: UTF8.self))
  }

  func inventory(elsewhere: [String] = []) async -> Inventory {
    await Inventory.read(layout, signatures: signatures, elsewhere: elsewhere)
  }

  func find(_ word: String, elsewhere: [String] = []) async throws -> Finding {
    let inventory = await inventory(elsewhere: elsewhere)
    guard case .found(let index) = inventory.search(word) else { throw Missing(word: word) }
    return Finder(layout: layout, inventory: inventory, itself: "io.github.umpty.goneclean")
      .find(inventory.applications[index])
  }

  struct Missing: Error { let word: String }

  /// Every path below the root with what it is and when it changed.
  func snapshot() throws -> [String: String] {
    var all: [String: String] = [:]
    for path in try FileManager.default.subpathsOfDirectory(atPath: root) {
      let facts = try FileManager.default.attributesOfItem(atPath: "\(root)/\(path)")
      all[path] =
        "\(facts[.type] ?? "") \(facts[.modificationDate] ?? "") \(facts[.size] ?? "") \(facts[.systemFileNumber] ?? "")"
    }
    return all
  }
}

func trusted(
  _ identifier: String, team: String = "TEAM123456", groups: [String] = [], syncs: Bool = false,
  isOfApple: Bool = false
) -> Signature {
  Signature(
    identifier: identifier, team: team, isTrusted: true, isOfApple: isOfApple, groups: groups,
    syncs: syncs)
}

extension Finding {
  /// Paths below the home folder or the root, with `chosen`, `offered` or the reason why it stays.
  func standings(in stage: Stage) -> [String: Item.Standing] {
    Dictionary(
      uniqueKeysWithValues: items.map {
        (String($0.path.dropFirst(stage.root.count + 1)), $0.standing)
      })
  }
}
