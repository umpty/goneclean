import AppKit
import CoreServices
import Foundation
package import GonecleanCore
import GonecleanFiles

/// The Trash, launchd and the running programs of this Mac.
package struct SystemSurroundings: Surroundings {
  private static let patience: TimeInterval = 20

  private let layout: Layout

  package init(layout: Layout) { self.layout = layout }

  private var domain: String { "gui/\(getuid())" }

  package func programs(inside path: String) -> [RunningProgram] {
    Processes.all().filter { $0.path.hasPrefix(path + "/") }
      .map { RunningProgram(process: $0.process, path: $0.path) }
  }

  package func trash(_ path: String) throws -> String {
    guard layout.isReal else {
      let (parent, name) = (
        (path as NSString).deletingLastPathComponent, (path as NSString).lastPathComponent
      )
      let trash = try Folder(layout.home).making(".Trash")
      // The Finder gives a second thing with the same name a number too.
      let isTaken = (try? trash.identity(of: name)) != nil
      let new = isTaken ? "\(name) \(UUID().uuidString.prefix(4))" : name
      try Folder(parent).move(name, to: trash, as: new)
      return "\(trash.path)/\(new)"
    }
    var result: NSURL?
    // SAFETY: the result belongs to this call.
    try unsafe FileManager.default.trashItem(at: URL(filePath: path), resultingItemURL: &result)
    guard let place = result?.path else {
      throw FileProblem(path: path, code: ENOENT)
    }
    return place
  }

  package func end(job label: String) -> Bool {
    guard layout.isReal, isLoaded(label) else { return false }
    _ = launchctl(["bootout", "\(domain)/\(label)"])
    return true
  }

  package func start(jobAt path: String) -> Bool {
    layout.isReal && launchctl(["bootstrap", domain, path])
  }

  private func isLoaded(_ label: String) -> Bool { launchctl(["print", "\(domain)/\(label)"]) }

  private func launchctl(_ words: [String]) -> Bool {
    Tool.run("/bin/launchctl", words, patience: Self.patience)?.status == 0
  }

  package func forgetSettings() {
    guard layout.isReal else { return }
    // cfprefsd keeps settings in memory and would write them back. launchd starts it again when it is needed.
    _ = Tool.run("/usr/bin/killall", ["-u", NSUserName(), "cfprefsd"], patience: Self.patience)
  }

  package func register(_ application: String) {
    guard layout.isReal else { return }
    LSRegisterURL(URL(filePath: application) as CFURL, true)
  }

  /// Asks the programs in an application to quit, as the menu does, and says whether all of them did.
  package func quit(_ path: String, within limit: Duration) async -> Bool {
    let running = programs(inside: path).filter { !$0.isOfMacOS }
    for program in running {
      NSRunningApplication(processIdentifier: program.process)?.terminate()
    }
    let end = ContinuousClock.now + limit
    while ContinuousClock.now < end {
      if programs(inside: path).allSatisfy(\.isOfMacOS) { return true }
      try? await Task.sleep(for: .milliseconds(100))
    }
    return false
  }
}
