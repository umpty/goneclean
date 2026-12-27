import ArgumentParser
import Foundation
import GonecleanCore
import GonecleanFiles
import GonecleanSystem

struct List: AsyncParsableCommand {
  enum Order: String, ExpressibleByArgument, CaseIterable { case name, size, used }

  static let configuration = CommandConfiguration(abstract: "Lists the applications.")

  @Option(help: "name, size with the largest first, or used with the longest ago first.")
  var sort = Order.name

  @Flag(help: "Also the applications that are a part of macOS.")
  var macos = false

  @Flag(help: "One JSON object on each line.")
  var json = false

  private struct Line: Encodable {
    let name: String
    let path: String
    let identifier: String?
    let version: String?
    let source: Application.Source
    let lastUsed: Date?
    let bytes: Int64?
  }

  func run() async throws {
    let scene = try await Scene.read()
    let wanted = scene.inventory.applications.filter { application in
      if application.source == .macOS { return macos }
      return scene.layout.applications.contains { application.path.hasPrefix($0 + "/") }
    }
    let hasFullAccess = scene.facts.hasFullAccess()
    var lines = wanted.map { application in
      var bytes: Int64?
      if sort == .size {
        bytes = Report(
          scene.finder.find(application), hasFullAccess: hasFullAccess
        ).items.filter { $0.standing == "chosen" }.reduce(0) { $0 + $1.bytes }
      }
      return Line(
        name: application.name, path: application.path,
        identifier: application.identifier?.text, version: application.version,
        source: application.source, lastUsed: scene.facts.lastUse(of: application.path),
        bytes: bytes)
    }
    switch sort {
    case .name: break
    case .size: lines.sort { ($0.bytes ?? 0, $1.name) > ($1.bytes ?? 0, $0.name) }
    case .used:
      lines.sort { ($0.lastUsed ?? .distantPast, $0.name) < ($1.lastUsed ?? .distantPast, $1.name) }
    }
    for problem in scene.inventory.unseen {
      Output.diagnose("goneclean: not looked at: \(Words.plain(problem.description))")
    }
    if json {
      for line in lines { try Output.write(json: line) }
      return
    }
    let width = min(40, lines.map { Words.plain($0.name).count }.max() ?? 0)
    for line in lines {
      let name = Words.plain(line.name)
      let space = String(repeating: " ", count: max(0, width - name.count))
      let used = line.lastUsed.map { $0.formatted(.iso8601.year().month().day()) } ?? "never seen"
      let size = line.bytes.map { "  " + Words.size($0) } ?? ""
      try Output.write(
        "\(name)\(space)  \(used.padding(toLength: 10, withPad: " ", startingAt: 0))  "
          + "\(Words.source(line.source).padding(toLength: 9, withPad: " ", startingAt: 0))\(size)  "
          + Words.plain(line.identifier ?? line.path))
    }
  }
}
