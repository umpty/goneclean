import ArgumentParser
import Foundation
import GonecleanCore
import GonecleanSystem

struct Remove: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Moves an application and what belongs to it to the Trash.",
    discussion: "It shows the list and asks first.")

  @Argument(help: "The name, the identifier or the path of the application.")
  var application: String

  @Option(name: .customLong("keep"), help: "A path in the list that stays. Can be repeated.")
  var kept: [String] = []

  @Option(
    name: .customLong("with"), help: "A path that may belong to it and goes too. Can be repeated.")
  var added: [String] = []

  @Flag(help: "Ask the application to quit first.")
  var quit = false

  @Flag(name: [.customShort("n"), .long], help: "Check everything and change nothing.")
  var dryRun = false

  @Flag(help: "Do not ask. Needed without a terminal.")
  var yes = false

  private static let patience = Duration.seconds(15)

  func validate() throws {
    guard yes || dryRun || isatty(STDIN_FILENO) == 1 else {
      throw ValidationError("there is no terminal to ask in, so --yes or --dry-run is needed")
    }
  }

  func run() async throws {
    let scene = try await Scene.read()
    let finding = scene.finder.find(try scene.application(application))
    if let obstacle = finding.obstacle { throw Refusal.obstacle(obstacle) }
    let items = try choose(from: finding)
    let surroundings = SystemSurroundings(layout: scene.layout)
    let remover = Remover(layout: scene.layout, surroundings: surroundings)

    let report = Report(
      finding, chosen: Set(items.map(\.path)), hasFullAccess: scene.facts.hasFullAccess())
    try Output.write(report.text(home: scene.layout.home))
    try remover.check(finding, items, isQuitting: quit)
    if dryRun {
      Output.diagnose("goneclean: nothing was changed")
      return
    }
    if !yes { try Output.confirm("\nMove \(Words.count(items.count)) to the Trash? [y/N] ") }
    // Somebody may have thought about it for an hour.
    let now = try await Scene.read(isSilent: true)
    let fresh = now.finder.find(try now.application(finding.application.path))
    let removal: Removal
    if quit {
      // The record says which jobs will be ended before any of them is, and everything is taken back when it fails.
      let jobs = surroundings.runningJobs(of: fresh.application)
      let pending = try remover.begin(fresh, confirmed: items, jobs: jobs)
      let result = await surroundings.quit(
        fresh.application, leaving: remover.jobProcesses(items), within: Self.patience)
      guard result.isDone else {
        remover.abandon(pending)
        throw Failure(text: "\(Words.plain(finding.application.name)) did not quit")
      }
      removal = try remover.perform(pending, of: fresh)
    } else {
      removal = try remover.remove(fresh, confirmed: items)
    }
    try Output.write(
      "\nMoved \(Words.count(items.count)) to the Trash. To undo: goneclean put-back \(removal.shortName)"
    )
    Output.warn(removal)
    if !scene.facts.hasFullAccess() {
      Output.diagnose(
        "goneclean: after a restart put-back needs Full Disk Access for the terminal, or the Trash cannot be read"
      )
    }
    Output.diagnose("goneclean: login items stay: System Settings, General, Login Items")
    for item in fresh.items where item.standing == .kept(.access) {
      let place = Words.place(item.path, home: scene.layout.home)
      Output.diagnose("goneclean: stays: \(place), \(Words.reason(.access))")
    }
    for path in remover.remaining(of: removal) {
      Output.diagnose("goneclean: something made \(Words.plain(path)) again")
    }
  }

  private func choose(from finding: Finding) throws -> [Item] {
    func whole(_ path: String) -> String {
      let path = URL(filePath: path).standardizedFileURL.path(percentEncoded: false)
      let trimmed = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
      // Foundation takes /private away from a path.
      return finding.items.contains { $0.path == "/private\(trimmed)" }
        ? "/private\(trimmed)" : trimmed
    }
    var chosen = Set(finding.items.filter { $0.standing == .chosen }.map(\.path))
    for path in kept.map(whole) {
      guard chosen.remove(path) != nil else { throw Refusal.notInList(path) }
    }
    for path in added.map(whole) {
      guard finding.items.contains(where: { $0.path == path && $0.standing == .offered }) else {
        throw Refusal.notInList(path)
      }
      chosen.insert(path)
    }
    return finding.items.filter { chosen.contains($0.path) }
  }
}
