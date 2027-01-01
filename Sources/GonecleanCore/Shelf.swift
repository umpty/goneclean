package import Foundation
import GonecleanFiles

/// What macOS shows of an application of its own, as far as that can be changed.
package struct Presence: Equatable, Sendable {
  package var isInDock: Bool
  /// The widgets, and whether each one may be used.
  package var widgets: [Identifier: Bool]
  /// Whether something was hidden that can come back.
  package var canComeBack: Bool

  package init(isInDock: Bool, widgets: [Identifier: Bool], canComeBack: Bool = false) {
    self.isInDock = isInDock
    self.canComeBack = canComeBack
    self.widgets = widgets
  }

  package var isHidden: Bool { !isInDock && !widgets.values.contains(true) }
}

/// The places where macOS remembers it.
package protocol ShelfSettings: Sendable {
  /// The applications of the Dock as a property list, or nothing when it cannot be read.
  func dock() -> Data?
  func setDock(_ tiles: Data) -> Bool
  /// Whether a widget is switched on, or nothing when macOS does not know it.
  func isOn(widget: Identifier) -> Bool?
  func set(widget: Identifier, isOn: Bool) -> Bool
}

/// Takes applications of macOS out of sight and brings them back. They stay on the disk, which is sealed.
package struct Shelf: Sendable {
  package enum Problem: Error, Equatable, CustomStringConvertible {
    case notOfMacOS(String)
    case refused(String)

    package var description: String {
      switch self {
      case .notOfMacOS(let name):
        "\(Words.plain(name)) is not a part of macOS, so it can be removed"
      case .refused(let what): "macOS did not take the change of \(what)"
      }
    }
  }

  private struct Memory: Codable {
    var tile: Data?
    var index: Int?
    var widgets: [String]
  }

  private static let file = "hidden.json"
  private static let orderFile = "dock-order.json"
  private static let longest = 4 << 20

  private let layout: Layout
  private let settings: any ShelfSettings

  package init(layout: Layout, settings: any ShelfSettings) {
    self.layout = layout
    self.settings = settings
  }

  /// The applications of macOS that somebody could have in the Dock.
  package static func isShown(_ application: Application, _ layout: Layout) -> Bool {
    application.source == .macOS && application.identifier != nil
      && !application.path.contains("/Library/CoreServices/")
  }

  package func presence(of application: Application) -> Presence {
    var widgets: [Identifier: Bool] = [:]
    for part in application.parts where part.isWidget {
      if let isOn = settings.isOn(widget: part.identifier) { widgets[part.identifier] = isOn }
    }
    let mine = application.identifier.flatMap { memories()[$0.text] }
    return Presence(
      isInDock: index(of: application, in: tiles()) != nil, widgets: widgets,
      canComeBack: mine?.tile != nil || mine?.widgets.isEmpty == false)
  }

  /// Takes it out of the Dock and switches its widgets off, and reads what became of that.
  package func hide(_ application: Application) throws -> Presence {
    guard Self.isShown(application, layout), let identifier = application.identifier else {
      throw Problem.notOfMacOS(application.name)
    }
    let before = presence(of: application)
    var memory = memories()
    var mine = memory[identifier.text] ?? Memory(widgets: [])
    var tiles = tiles()
    let place = index(of: application, in: tiles)
    try rememberOrder(joining: tiles)
    if let place {
      mine.tile = try? PropertyListSerialization.data(
        fromPropertyList: tiles[place], format: .binary, options: 0)
      mine.index = place
    }
    let on = before.widgets.filter(\.value).keys
    mine.widgets = Set(mine.widgets + on.map(\.text)).sorted()
    memory[identifier.text] = mine
    try remember(memory)
    if let place {
      tiles.remove(at: place)
      try write(tiles)
    }
    for widget in on { _ = settings.set(widget: widget, isOn: false) }
    let after = settled(application) { !$0.isInDock && !$0.widgets.values.contains(true) }
    if after.isInDock { throw Problem.refused("the Dock") }
    if after.widgets.values.contains(true) { throw Problem.refused("the widget") }
    return after
  }

  /// Brings back what `hide` took away, and nothing that was not there before.
  package func show(_ application: Application) throws -> Presence {
    guard Self.isShown(application, layout), let identifier = application.identifier else {
      throw Problem.notOfMacOS(application.name)
    }
    var memory = memories()
    guard let mine = memory[identifier.text] else { return presence(of: application) }
    var tiles = tiles()
    if let data = mine.tile, index(of: application, in: tiles) == nil,
      let tile = unsafe try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any]
    {
      tiles.insert(tile, at: position(of: identifier.text, in: tiles, fallback: mine.index))
      try write(tiles)
    }
    let widgets = mine.widgets.compactMap(Identifier.init)
    for widget in widgets { _ = settings.set(widget: widget, isOn: true) }
    let after = settled(application) { now in
      (mine.tile == nil || now.isInDock) && !widgets.contains { now.widgets[$0] == false }
    }
    if mine.tile != nil, !after.isInDock { throw Problem.refused("the Dock") }
    if widgets.contains(where: { after.widgets[$0] == false }) {
      throw Problem.refused("the widget")
    }
    memory[identifier.text] = nil
    try remember(memory)
    if memory.isEmpty { forgetOrder() }
    return Presence(isInDock: after.isInDock, widgets: after.widgets)
  }

  /// macOS takes a moment to show what the Dock and the widgets were told.
  private func settled(_ application: Application, until isDone: (Presence) -> Bool) -> Presence {
    var now = presence(of: application)
    for _ in 0..<100 where !isDone(now) {
      usleep(100_000)
      now = presence(of: application)
    }
    return now
  }

  // MARK: The Dock

  private func identifiers(_ tiles: [[String: Any]]) -> [String] {
    tiles.compactMap { ($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String }
  }

  /// All that was ever in the Dock in this order, also what is hidden now, so that each one comes back to its place
  /// whatever was hidden and shown in between.
  private func rememberOrder(joining tiles: [[String: Any]]) throws {
    let now = identifiers(tiles)
    var merged = now
    for hidden in order() where !now.contains(hidden) {
      let before = order().prefix { $0 != hidden }.last { merged.contains($0) }
      merged.insert(hidden, at: before.flatMap { merged.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
    }
    try Folder(layout.home).making(folder).write(
      try JSONEncoder().encode(merged), as: Self.orderFile)
  }

  private func order() -> [String] {
    guard let folder = try? Folder("\(layout.home)/\(folder)"),
      let data = try? folder.read(Self.orderFile, limit: Self.longest)
    else { return [] }
    return (try? JSONDecoder().decode([String].self, from: data)) ?? []
  }

  private func forgetOrder() {
    try? Folder("\(layout.home)/\(folder)").removeOwnFile(Self.orderFile)
  }

  /// After the nearest tile that came before it in the Dock and is there now.
  private func position(of identifier: String, in tiles: [[String: Any]], fallback: Int?) -> Int {
    let all = order()
    guard let place = all.firstIndex(of: identifier) else {
      return min(max(0, fallback ?? tiles.count), tiles.count)
    }
    let present = identifiers(tiles)
    guard let before = all[..<place].last(where: { present.contains($0) }),
      let index = tiles.firstIndex(where: {
        ($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String == before
      })
    else { return 0 }
    return index + 1
  }

  private func tiles() -> [[String: Any]] {
    guard let data = settings.dock() else { return [] }
    return unsafe (try? PropertyListSerialization.propertyList(from: data, format: nil))
      as? [[String: Any]] ?? []
  }

  private func write(_ tiles: [[String: Any]]) throws {
    let data = try PropertyListSerialization.data(
      fromPropertyList: tiles, format: .binary, options: 0)
    guard settings.setDock(data) else { throw Problem.refused("the Dock") }
  }

  private func index(of application: Application, in tiles: [[String: Any]]) -> Int? {
    guard let identifier = application.identifier else { return nil }
    return tiles.firstIndex {
      ($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String == identifier.text
    }
  }

  // MARK: Memory

  private var folder: String { "Library/Application Support/goneclean" }

  private func memories() -> [String: Memory] {
    guard let folder = try? Folder("\(layout.home)/\(folder)"),
      let data = try? folder.read(Self.file, limit: Self.longest)
    else { return [:] }
    return (try? JSONDecoder().decode([String: Memory].self, from: data)) ?? [:]
  }

  private func remember(_ memories: [String: Memory]) throws {
    try Folder(layout.home).making(folder).write(
      try JSONEncoder().encode(memories), as: Self.file)
  }
}
