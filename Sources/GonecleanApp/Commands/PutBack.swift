import ArgumentParser
import Foundation
import GonecleanCore
import GonecleanSystem

struct PutBack: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Puts a removed application back with everything that went along.",
    discussion: "It puts back all of it or nothing, and replaces nothing that is there now.")

  @Argument(help: "The code from goneclean history. Without it, the last removal.")
  var removal: String?

  func run() async throws {
    let layout = try Scene.layout()
    let remover = Remover(layout: layout, surroundings: SystemSurroundings(layout: layout))
    let all = remover.removals().all
    let found: [Removal]
    if let removal {
      let wanted = removal.lowercased()
      guard wanted.count >= 4 else { throw ValidationError("a code has at least 4 characters") }
      found = all.filter { $0.id.uuidString.lowercased().hasPrefix(wanted) }
    } else {
      found = Array(all.filter { $0.state != .putBack }.prefix(1))
    }
    guard let first = found.first else { throw Failure(text: "there is no such removal") }
    guard found.count == 1 else { throw Failure(text: "more than one removal begins like that") }
    let done = try remover.putBack(first)
    try Output.write("Put back \(Words.plain(done.name)): \(Words.count(done.entries.count))")
    Output.warn(done)
  }
}

struct History: AsyncParsableCommand {
  static let configuration = CommandConfiguration(abstract: "Lists what was removed.")

  @Flag(help: "One JSON object on each line.")
  var json = false

  private struct Line: Encodable {
    let id: UUID
    let date: Date
    let name: String
    let identifier: String?
    let state: String
    let paths: [String]
  }

  func run() async throws {
    let layout = try Scene.layout()
    let remover = Remover(layout: layout, surroundings: SystemSurroundings(layout: layout))
    let (all, broken) = remover.removals()
    for removal in all {
      let state =
        switch removal.state {
        case .putBack: "put back"
        case .moving: "not finished"
        case .removed:
          switch remover.availability(of: removal) {
          case .there: "in the Trash"
          case .notFound: "not found in the Trash"
          case .unreadable: "the Trash cannot be read without Full Disk Access"
          }
        }
      if json {
        try Output.write(
          json: Line(
            id: removal.id, date: removal.date, name: removal.name, identifier: removal.identifier,
            state: state, paths: removal.entries.map(\.path)))
      } else {
        let date = removal.date.formatted(.iso8601.year().month().day())
        try Output.write(
          "\(removal.shortName)  \(date)  \(Words.plain(removal.name)), \(Words.count(removal.entries.count)), \(state)"
        )
      }
    }
    guard broken.isEmpty else {
      throw Failure(text: "cannot read \(broken.map(Words.plain).joined(separator: ", "))")
    }
  }
}
