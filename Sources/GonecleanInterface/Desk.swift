package import AppKit
package import GonecleanCore
package import GonecleanFiles

/// Everything that the window asks of the Mac.
nonisolated package protocol Desk: Sendable {
  var home: String { get }
  /// Whether it is in a folder for applications, and not somewhere else on the disk.
  func isShown(_ application: Application) -> Bool
  func inventory() async -> Inventory
  func find(_ application: Application, in inventory: Inventory) async -> Finding
  func measure(_ path: String) async -> Measure
  func lastUse(of path: String) async -> Date?
  func hasFullAccess() async -> Bool
  func quit(_ application: Application) async -> Bool
  func remove(_ application: Application, confirmed: [Item]) async throws -> Removal
  func leftovers(in inventory: Inventory) async -> [Leftover]
  func remove(_ leftover: Leftover, confirmed: [Item]) async throws -> Removal
  /// Whether it is an application of macOS that can be taken out of sight.
  func isBuiltIn(_ application: Application) -> Bool
  func presence(of application: Application) async -> Presence
  func hide(_ application: Application) async throws -> Presence
  func show(_ application: Application) async throws -> Presence
  func removals() async -> [(removal: Removal, availability: Remover.Availability)]
  func putBack(_ removal: Removal) async throws -> Removal
  @MainActor func icon(of path: String) -> NSImage
  @MainActor func reveal(_ path: String)
  @MainActor func openAccessSettings()
  @MainActor func openLoginItemsSettings()
}
