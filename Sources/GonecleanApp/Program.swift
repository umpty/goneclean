import ArgumentParser
import Foundation
import GonecleanCore
import GonecleanFiles
import GonecleanSystem

@main
struct Program: AsyncParsableCommand {
  static let identifier = "io.github.umpty.goneclean"

  static let configuration = CommandConfiguration(
    commandName: "goneclean",
    abstract:
      "Removes applications from a Mac with everything that belongs to them, and puts them back.",
    discussion: """
      Example: goneclean show TextTool

      Exit codes: 0 success, 1 failure, 2 wrong usage.
      """,
    version: "0.1.0",
    subcommands: [List.self, Show.self]
  )

  static func main() async {
    do {
      var command = try parseAsRoot()
      if var command = command as? any AsyncParsableCommand {
        try await command.run()
      } else {
        try command.run()
      }
    } catch let failure as Failure {
      Output.diagnose("goneclean: \(failure.text)")
      Foundation.exit(1)
    } catch  where exitCode(for: error) == .validationFailure {
      Output.diagnose(fullMessage(for: error))
      Foundation.exit(2)
    } catch {
      exit(withError: error)
    }
  }
}

struct Failure: Error { let text: String }

enum Output {
  static func write(_ text: String) throws {
    do {
      try FileHandle.standardOutput.write(contentsOf: Data("\(text)\n".utf8))
    } catch {
      throw Failure(text: "cannot write the output: \(error.localizedDescription)")
    }
  }

  static func write(json value: some Encodable) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    try write(String(decoding: encoder.encode(value), as: UTF8.self))
  }

  static func diagnose(_ text: String) {
    // There is nobody left to tell when this fails.
    try? FileHandle.standardError.write(contentsOf: Data("\(text)\n".utf8))
  }
}

/// What every command starts with.
struct Scene {
  let layout: Layout
  let facts: SystemFacts
  let inventory: Inventory
  let finder: Finder

  static func read() async throws -> Scene {
    let layout: Layout
    if let root = ProcessInfo.processInfo.environment["GONECLEAN_ROOT"] {
      guard root.hasPrefix("/") else { throw Failure(text: "GONECLEAN_ROOT is not a whole path") }
      layout = .below(try real(root))
      Output.diagnose("goneclean: everything below \(Words.plain(layout.home)), not this Mac")
    } else {
      layout = .real(home: try real(NSHomeDirectory()))
    }
    let facts = SystemFacts(layout: layout)
    let inventory = await Inventory.read(
      layout, signatures: CodeSignatures(), elsewhere: facts.applicationsElsewhere())
    return Scene(
      layout: layout, facts: facts, inventory: inventory,
      finder: Finder(layout: layout, inventory: inventory, itself: Program.identifier))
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
}

struct Show: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Shows everything that belongs to an application. Changes nothing.")

  @Argument(help: "The name, the identifier or the path of the application.")
  var application: String

  @Flag(help: "One JSON object.")
  var json = false

  func run() async throws {
    let scene = try await Scene.read()
    let finding = scene.finder.find(try scene.application(application))
    let report = Report(
      finding, hasFullAccess: scene.facts.hasFullAccess(), home: scene.layout.home)
    if json {
      try Output.write(json: report)
    } else {
      try Output.write(report.text(home: scene.layout.home))
    }
  }
}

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
          scene.finder.find(application), hasFullAccess: hasFullAccess, home: scene.layout.home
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
