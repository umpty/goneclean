import AppKit
import GonecleanCore
import GonecleanFiles
import GonecleanInterface

/// A Mac that does not exist, with answers that a test chooses.
@MainActor
final class FakeDesk: Desk {
  nonisolated let home = "/Users/somebody"
  var applications: [Application] = []
  var findings: [String: Finding] = [:]
  var sizes: [String: Measure] = [:]
  var access = true
  var refusal: Refusal?
  var quits = true
  var gone: [(removal: Removal, availability: Remover.Availability)] = []
  var asked: [[String]] = []
  var measured: Set<String> = []
  var left: [Leftover] = []
  /// Something that a person does while everything is read again.
  var reading: (() -> Void)?
  var shelf = Presence(isInDock: true, widgets: [:])

  nonisolated func isShown(_ application: Application) -> Bool {
    application.path.hasPrefix("/Applications/")
  }
  @MainActor func inventory() async -> Inventory {
    reading?()
    return Inventory(applications: applications)
  }
  @MainActor func find(_ application: Application, in inventory: Inventory) async -> Finding {
    findings[application.path]
      ?? Finding(
        application: application, items: [item(application.path, .application)], sameName: [],
        unseen: [], obstacle: nil)
  }
  @MainActor func measure(_ path: String) async -> Measure {
    measured.insert(path)
    return sizes[path] ?? Measure(bytes: 24_600)
  }
  @MainActor func lastUse(of path: String) async -> Date? {
    path.contains("Never") ? nil : Date(timeIntervalSince1970: 1_790_000_000)
  }
  @MainActor func hasFullAccess() async -> Bool { access }
  @MainActor func quit(_ application: Application) async -> Bool { quits }

  @MainActor func remove(_ application: Application, confirmed: [Item]) async throws -> Removal {
    if let refusal { throw refusal }
    asked.append(confirmed.map(\.path))
    applications.removeAll { $0.path == application.path }
    let removal = made(application, confirmed)
    gone.insert((removal, .there), at: 0)
    return removal
  }

  @MainActor func made(_ application: Application, _ items: [Item]) -> Removal {
    Removal(
      format: 1, id: UUID(), date: Date(timeIntervalSince1970: 1_798_000_000),
      name: application.name, identifier: application.identifier?.text,
      version: application.version, state: .removed,
      entries: items.map { .init(path: $0.path, kind: $0.kind, identity: $0.identity, job: nil) },
      folder: "\(home)/.Trash/x", folderIdentity: identity)
  }

  nonisolated func isBuiltIn(_ application: Application) -> Bool { application.source == .macOS }
  @MainActor func presence(of application: Application) async -> Presence { shelf }
  @MainActor func hide(_ application: Application) async throws -> Presence {
    if let refusal { throw refusal }
    shelf = Presence(
      isInDock: false, widgets: shelf.widgets.mapValues { _ in false }, canComeBack: true)
    return shelf
  }
  @MainActor func show(_ application: Application) async throws -> Presence {
    shelf = Presence(isInDock: true, widgets: shelf.widgets.mapValues { _ in true })
    return shelf
  }
  @MainActor func leftovers(in inventory: Inventory) async -> [Leftover] { left }
  @MainActor func remove(_ leftover: Leftover, confirmed: [Item]) async throws -> Removal {
    if let refusal { throw refusal }
    asked.append(confirmed.map(\.path))
    left.removeAll { $0.id == leftover.id }
    let removal = made(application(leftover.name, leftover.name), confirmed)
    gone.insert((removal, .there), at: 0)
    return removal
  }

  @MainActor func removals() async -> [(removal: Removal, availability: Remover.Availability)] {
    gone
  }

  @MainActor func putBack(_ removal: Removal) async throws -> Removal {
    if let refusal { throw refusal }
    gone.removeAll { $0.removal.id == removal.id }
    applications.append(application(removal.name, removal.identifier))
    return removal
  }

  @MainActor func icon(of path: String) -> NSImage {
    NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
  }
  @MainActor func reveal(_ path: String) {}
  @MainActor func openAccessSettings() {}
  @MainActor func openLoginItemsSettings() {}
}

nonisolated let identity = FileIdentity(device: 1, number: 2, born: 3, kind: .folder, owner: 501)

nonisolated func item(_ path: String, _ kind: Kind, _ standing: Item.Standing = .chosen) -> Item {
  Item(path: path, kind: kind, identity: identity, standing: standing, evidence: "org.example")
}

nonisolated func application(
  _ name: String, _ identifier: String?, source: Application.Source = .other
)
  -> Application
{
  Application(
    path: "/Applications/\(name).app", name: name, version: "4.2.1",
    identifier: identifier.flatMap(Identifier.init),
    doubt: identifier == nil ? "it has no identifier that can be used" : nil, signature: nil,
    parts: [], groups: [], unprovenGroups: [], jobs: [], cloudContainers: [], syncs: false,
    source: source, cask: nil, hasSystemExtension: false, isUnclear: false)
}
