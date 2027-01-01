package import AppKit
package import GonecleanCore
package import GonecleanFiles
package import GonecleanInterface
import Synchronization

/// The Mac, as the window sees it. Everything that takes long runs beside the main thread.
package struct SystemDesk: Desk {
  private static let patience = Duration.seconds(15)
  private static let accessSettings =
    "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"

  private static let loginItemsSettings =
    "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"

  private let layout: Layout
  private let itself: String
  private let facts: SystemFacts
  private let surroundings: SystemSurroundings
  /// What was ended so that an application could quit, until it is removed.
  private let ended = Ended()

  private final class Ended: Sendable {
    let jobs = Mutex<[String: [Restart]]>([:])
  }

  package init(layout: Layout, itself: String) {
    self.layout = layout
    self.itself = itself
    facts = SystemFacts(layout: layout)
    surroundings = SystemSurroundings(layout: layout)
  }

  package var home: String { layout.home }

  private var remover: Remover { Remover(layout: layout, surroundings: surroundings) }

  package func isShown(_ application: Application) -> Bool {
    layout.applications.contains { application.path.hasPrefix($0 + "/") }
  }

  @concurrent package func inventory() async -> Inventory {
    let elsewhere = facts.applicationsElsewhere()
    return await Inventory.read(
      layout, signatures: CodeSignatures(), elsewhere: elsewhere.paths,
      isSearchComplete: elsewhere.isComplete,
      registered: { [facts] in facts.copies(of: $0) })
  }

  @concurrent package func find(_ application: Application, in inventory: Inventory) async
    -> Finding
  {
    Finder(
      layout: layout, inventory: inventory, itself: itself,
      readsContainers: facts.hasFullAccess()
    ).find(application)
  }

  @concurrent package func measure(_ path: String) async -> Measure {
    Measure.of(path) { Task.isCancelled }
  }

  @concurrent package func lastUse(of path: String) async -> Date? { facts.lastUse(of: path) }

  @concurrent package func hasFullAccess() async -> Bool { facts.hasFullAccess() }

  @concurrent package func quit(_ application: Application) async -> Bool {
    let quit = await surroundings.quit(application, within: Self.patience)
    ended.jobs.withLock { $0[application.path, default: []] += quit.ended }
    return quit.isDone
  }

  /// Looks at everything once more, because the list may have been open for hours.
  @concurrent package func remove(_ application: Application, confirmed: [Item]) async throws
    -> Removal
  {
    let inventory = await inventory()
    guard let now = inventory.applications.first(where: { $0.path == application.path }) else {
      throw Refusal.changed(application.path)
    }
    let restarts = ended.jobs.withLock { $0.removeValue(forKey: application.path) } ?? []
    return try remover.remove(
      await find(now, in: inventory), confirmed: confirmed, ended: restarts)
  }

  @concurrent package func leftovers(in inventory: Inventory) async -> [Leftover] {
    LeftoverFinder(
      layout: layout, inventory: inventory, readsContainers: facts.hasFullAccess(),
      isKnown: facts.knows
    ).find().leftovers
  }

  @concurrent package func remove(_ leftover: Leftover, confirmed: [Item]) async throws -> Removal {
    let now = await leftovers(in: await inventory()).first { $0.id == leftover.id }
    guard let now else { throw Refusal.changed(leftover.name) }
    return try remover.remove(now, confirmed: confirmed)
  }

  private var shelf: Shelf { Shelf(layout: layout, settings: SystemShelf(layout: layout)) }

  package func isBuiltIn(_ application: Application) -> Bool {
    Shelf.isShown(application, layout)
  }

  @concurrent package func presence(of application: Application) async -> Presence {
    shelf.presence(of: application)
  }

  @concurrent package func hide(_ application: Application) async throws -> Presence {
    try shelf.hide(application)
  }

  @concurrent package func show(_ application: Application) async throws -> Presence {
    try shelf.show(application)
  }

  @concurrent package func removals() async -> [(
    removal: Removal, availability: Remover.Availability
  )] {
    let remover = remover
    return remover.removals().all.map {
      ($0, $0.state == .moving ? .there : remover.availability(of: $0))
    }
  }

  @concurrent package func putBack(_ removal: Removal) async throws -> Removal {
    try remover.putBack(removal)
  }

  package func icon(of path: String) -> NSImage { NSWorkspace.shared.icon(forFile: path) }

  package func reveal(_ path: String) {
    NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
  }

  package func openLoginItemsSettings() {
    if let url = URL(string: Self.loginItemsSettings) { NSWorkspace.shared.open(url) }
  }

  package func openAccessSettings() {
    if let url = URL(string: Self.accessSettings) { NSWorkspace.shared.open(url) }
  }
}
