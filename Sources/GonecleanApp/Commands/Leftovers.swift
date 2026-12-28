import ArgumentParser
import Foundation
import GonecleanCore
import GonecleanFiles
import GonecleanSystem

struct Leftovers: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Lists what applications left behind that are gone, or removes one of them.",
    discussion:
      "An application on a disk that is not connected looks as if it is gone. So nothing goes without its identifier."
  )

  @Option(name: .customLong("remove"), help: "Move what has this identifier to the Trash.")
  var removed: String?

  @Option(name: .customLong("with"), help: "A path that has documents in it and goes too.")
  var added: [String] = []

  @Flag(name: [.customShort("n"), .long], help: "Check everything and change nothing.")
  var dryRun = false

  @Flag(help: "Do not ask. Needed without a terminal.")
  var yes = false

  @Flag(help: "One JSON object on each line.")
  var json = false

  private struct Line: Encodable {
    let identifier: String
    let paths: [String]
    let kept: [String]
    let sameMaker: [String]
  }

  func validate() throws {
    guard removed == nil || yes || dryRun || isatty(STDIN_FILENO) == 1 else {
      throw ValidationError("there is no terminal to ask in, so --yes or --dry-run is needed")
    }
  }

  func run() async throws {
    let scene = try await Scene.read()
    let result = scene.leftovers()
    if let removed { return try await remove(removed, scene, result.leftovers) }
    for leftover in result.leftovers {
      if json {
        try Output.write(
          json: Line(
            identifier: leftover.identifier.text,
            paths: leftover.items.filter { $0.standing == .offered }.map(\.path),
            kept: leftover.items.filter { $0.standing != .offered }.map(\.path),
            sameMaker: leftover.ofSameMaker))
      } else {
        try Output.write(text(leftover, scene))
      }
    }
    for problem in result.unseen {
      Output.diagnose("goneclean: not looked at: \(Words.plain(problem.description))")
    }
  }

  private func text(_ leftover: Leftover, _ scene: Scene) -> String {
    let maker = leftover.makerNote.map { "  (\(Words.plain($0)))" } ?? ""
    var lines = [leftover.name + maker]
    for item in leftover.items {
      let note =
        if case .kept(let reason) = item.standing {
          "  (\(Words.reason(reason)))"
        } else if item.hasDocuments { "  (\(Words.documents), stays)" } else { "" }
      lines.append("  \(Words.place(item.path, home: scene.layout.home))\(note)")
    }
    return lines.joined(separator: "\n")
  }

  private func remove(_ word: String, _ scene: Scene, _ leftovers: [Leftover]) async throws {
    guard let leftover = leftovers.first(where: { $0.identifier.folded == word.lowercased() })
    else { throw Failure(text: "nothing of \(Words.plain(word)) is left behind") }
    let remover = Remover(
      layout: scene.layout, surroundings: SystemSurroundings(layout: scene.layout))
    let items = leftover.items.filter {
      $0.standing == .offered && (!$0.hasDocuments || added.contains($0.path))
    }
    for path in added where !items.contains(where: { $0.path == path }) {
      throw Refusal.notInList(path)
    }
    try Output.write(text(leftover, scene))
    try remover.check(leftover, items)
    if dryRun {
      Output.diagnose("goneclean: nothing was changed")
      return
    }
    if !yes { try Output.confirm("\nMove \(Words.count(items.count)) to the Trash? [y/N] ") }
    let fresh = try await Scene.read(isSilent: true).leftovers().leftovers
    guard let now = fresh.first(where: { $0.id == leftover.id }) else {
      throw Refusal.changed(leftover.name)
    }
    let removal = try remover.remove(now, confirmed: items)
    try Output.write(
      "\nMoved \(Words.count(items.count)) to the Trash. To undo: goneclean put-back \(removal.shortName)"
    )
    Output.warn(removal)
  }
}
