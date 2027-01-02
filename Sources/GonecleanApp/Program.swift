import ArgumentParser
import Foundation
import GonecleanCore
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
    version: "0.1.2",
    subcommands: [
      List.self, Show.self, Remove.self, PutBack.self, History.self, Leftovers.self, Hide.self,
    ]
  )

  /// Opened by the Finder it is the application, typed in a terminal the command.
  private static var isOpened: Bool {
    CommandLine.arguments.count == 1 && getppid() == 1
      && Bundle.main.bundleURL.pathExtension == "app"
  }

  static func main() async {
    do {
      let words = CommandLine.arguments.dropFirst()
      if words.first == SystemSurroundings.word, words.count == 2 {
        do { return try SystemSurroundings.carryOut(words.last ?? "") } catch {
          Output.diagnose("goneclean: \(Words.plain("\(error)"))")
          Foundation.exit(SystemSurroundings.errandFailed)
        }
      }
      if isOpened { return ApplicationDelegate.start(try Scene.layout()) }
      var command = try parseAsRoot()
      if var command = command as? any AsyncParsableCommand {
        try await command.run()
      } else {
        try command.run()
      }
    } catch let failure as Failure {
      Output.diagnose("goneclean: \(failure.text)")
      Foundation.exit(1)
    } catch let refusal as Refusal {
      Output.diagnose("goneclean: \(refusal)")
      Foundation.exit(1)
    } catch  where exitCode(for: error) == .validationFailure {
      Output.diagnose(fullMessage(for: error))
      Foundation.exit(2)
    } catch {
      exit(withError: error)
    }
  }
}
