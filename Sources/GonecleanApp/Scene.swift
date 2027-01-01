import ArgumentParser
import Foundation
import GonecleanCore
import GonecleanFiles
import GonecleanSystem

/// What every command starts with.
struct Scene {
  let layout: Layout
  let facts: SystemFacts
  let inventory: Inventory
  let finder: Finder

  static func layout(isSilent: Bool = false) throws -> Layout {
    if let root = ProcessInfo.processInfo.environment["GONECLEAN_ROOT"] {
      guard root.hasPrefix("/") else { throw Failure(text: "GONECLEAN_ROOT is not a whole path") }
      let place = try real(root)
      if !isSilent {
        Output.diagnose("goneclean: uses \(Words.plain(place)) and not this Mac")
      }
      return .below(place)
    }
    return .real(home: try real(NSHomeDirectory()))
  }

  static func read(isSilent: Bool = false) async throws -> Scene {
    let layout = try layout(isSilent: isSilent)
    let facts = SystemFacts(layout: layout)
    let elsewhere = facts.applicationsElsewhere()
    let inventory = await Inventory.read(
      layout, signatures: CodeSignatures(), elsewhere: elsewhere.paths,
      isSearchComplete: elsewhere.isComplete,
      registered: { [facts] in facts.copies(of: $0) })
    return Scene(
      layout: layout, facts: facts, inventory: inventory,
      finder: Finder(
        layout: layout, inventory: inventory, itself: Program.identifier,
        readsContainers: facts.hasFullAccess()))
  }

  private static func real(_ path: String) throws -> String {
    do {
      return try path.withoutLinks()
    } catch {
      throw Failure(text: "cannot open \(Words.plain(error.description))")
    }
  }

  func application(_ word: String) throws -> Application {
    switch inventory.search(word) {
    case .found(let index): return inventory.applications[index]
    case .none:
      throw Failure(
        text: "no application is called \(Words.plain(word)). goneclean list shows them all")
    case .several(let paths):
      throw Failure(
        text: "more than one application is called \(Words.plain(word)), give the path:\n"
          + paths.map { "  \(Words.plain($0))" }.joined(separator: "\n"))
    }
  }

  func leftovers() -> LeftoverFinder.Result {
    LeftoverFinder(
      layout: layout, inventory: inventory, readsContainers: facts.hasFullAccess(),
      isKnown: facts.knows
    ).find()
  }
}
