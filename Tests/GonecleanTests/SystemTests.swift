import Foundation
import GonecleanSystem
import Testing

struct SystemTests {
  /// Only macOS can say whether it takes the script. It is translated here and never run.
  @Test(arguments: [1, 12]) func macOSTakesTheScriptThatAsksForThePassword(_ count: Int) throws {
    let place = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).scpt")
    defer { try? FileManager.default.removeItem(at: place) }
    let answer = Tool.run(
      "/usr/bin/osacompile",
      ["-o", place.path(percentEncoded: false), "-e", SystemSurroundings.script(for: count)],
      patience: 60)
    #expect(answer?.status == 0)
  }
}
