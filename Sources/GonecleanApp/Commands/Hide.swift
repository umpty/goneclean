import ArgumentParser
import GonecleanCore
import GonecleanSystem

struct Hide: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Takes an application of macOS out of the Dock and switches its widgets off.",
    discussion:
      "macOS keeps its own applications on a sealed disk. It stays there, in the Apps view and in Spotlight."
  )

  @Argument(help: "The name, the identifier or the path of the application.")
  var application: String

  @Flag(name: .customLong("undo"), help: "Bring back what was hidden.")
  var isUndo = false

  @Flag(name: [.customShort("n"), .long], help: "Say how it is now and change nothing.")
  var dryRun = false

  func run() async throws {
    let scene = try await Scene.read()
    let application = try scene.application(application)
    let shelf = Shelf(layout: scene.layout, settings: SystemShelf(layout: scene.layout))
    guard Shelf.isShown(application, scene.layout) else {
      throw Failure(text: Shelf.Problem.notOfMacOS(application.name).description)
    }
    do {
      let presence =
        dryRun
        ? shelf.presence(of: application)
        : isUndo ? try shelf.show(application) : try shelf.hide(application)
      let on = presence.widgets.values.filter { $0 }.count
      var states = [presence.isInDock ? "in the Dock" : "not in the Dock"]
      if !presence.widgets.isEmpty {
        states.append("\(on) of \(presence.widgets.count) widgets on")
      }
      try Output.write("\(Words.plain(application.name)): \(states.joined(separator: ", "))")
    } catch let problem as Shelf.Problem {
      throw Failure(text: problem.description)
    }
  }
}
