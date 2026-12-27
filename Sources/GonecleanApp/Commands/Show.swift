import ArgumentParser
import Foundation
import GonecleanCore
import GonecleanFiles
import GonecleanSystem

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
      finding, hasFullAccess: scene.facts.hasFullAccess())
    if json {
      try Output.write(json: report)
    } else {
      try Output.write(report.text(home: scene.layout.home))
    }
  }
}
