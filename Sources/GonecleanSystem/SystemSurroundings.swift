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

  package func process(ofJob label: String) -> Int32? {
    guard layout.isReal,
      let answer = Tool.run(
        "/bin/launchctl", ["print", "\(domain)/\(label)"], patience: Self.patience),
      answer.status == 0
    else { return nil }
    let lines = String(decoding: answer.output, as: UTF8.self).split(separator: "\n")
    let line = lines.first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("pid = ") }
    return line?.split(separator: " ").last.flatMap { Int32($0) }
  }

  package func start(jobAt path: String) -> Bool {
    layout.isReal && launchctl(["bootstrap", domain, path])
  }

  private func isLoaded(_ label: String) -> Bool { launchctl(["print", "\(domain)/\(label)"]) }

  private func launchctl(_ words: [String]) -> Bool {
    Tool.run("/bin/launchctl", words, patience: Self.patience)?.status == 0
  }

  package func forgetSettings() -> Bool { !layout.isReal || Self.endMemory() }

  private static func endMemory() -> Bool {
    // cfprefsd keeps settings in memory. It writes what it still has and ends when it is asked to, and launchd starts it
    // again when it is needed. Until it has ended it answers from its memory.
    let services = Processes.all().filter { $0.path == "/usr/sbin/cfprefsd" }.map(\.process)
      .filter { kill($0, SIGTERM) == 0 }
    let end = ContinuousClock.now + .seconds(patience)
    while services.contains(where: { kill($0, 0) == 0 }) {
      guard ContinuousClock.now < end else { return false }
      usleep(10_000)
    }
    return true
  }

  package func register(_ application: String) {
    guard layout.isReal else { return }
    LSRegisterURL(URL(filePath: application) as CFURL, true)
  }

  package func moveAsAdministrator(_ errand: Errand) throws {
    guard layout.isReal, let program = Bundle.main.executablePath else {
      throw Refusal.noAdministrator
    }
    let words = [Self.word, try JSONEncoder().encode(errand).base64EncodedString()]
    if getppid() == 1 {
      let script = Self.script(for: errand.moves.count)
      let answer = Tool.run("/usr/bin/osascript", ["-e", script, program] + words, patience: nil)
      guard let answer, answer.status == 0 else {
        throw Refusal.failed("macOS cannot ask for an administrator")
      }
      let text = String(decoding: answer.output, as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if text == Self.refused { throw Refusal.noAdministrator }
      guard text == Self.done else { throw Refusal.failed(text) }
    } else {
      let answer = Tool.run(
        "/usr/bin/sudo", ["--", program] + words, patience: nil, isShared: true)
      if answer?.status == Self.errandFailed {
        throw Refusal.failed("the part of the administrator failed")
      }
      guard answer?.status == 0 else { throw Refusal.noAdministrator }
    }
  }

  private static let refused = "refused"
  private static let done = "done"
  /// How the process of the administrator ends when it could not do its errand. `sudo` itself ends with 1.
  package static let errandFailed: Int32 = 3

  /// The system asks for the password in a window of its own, and this program never sees it.
  package static func script(for count: Int) -> String {
    """
    on run argv
      set errand to quoted form of item 1 of argv & " " & item 2 of argv & " " & item 3 of argv
      try
        do shell script errand with prompt "goneclean moves \(Words.count(count)) that an administrator installed." with administrator privileges
        return "\(done)"
      on error problem number code
        if code is -128 then return "\(refused)"
        return problem
      end try
    end run
    """
  }

  /// The first word of the command that the administrator runs.
  package static let word = "as-administrator"

  /// What runs as root. It believes nothing of what it is given.
  package static func carryOut(_ text: String) throws {
    guard getuid() == 0, let data = Data(base64Encoded: text) else { throw Refusal.noAdministrator }
    let errand = try JSONDecoder().decode(Errand.self, from: data)
    try errand.check(.real(home: errand.home))
    try errand.carryOut(
      end: { label in
        let service = "system/\(label)"
        guard Tool.run("/bin/launchctl", ["print", service], patience: patience)?.status == 0 else {
          return false
        }
        return Tool.run("/bin/launchctl", ["bootout", service], patience: patience)?.status == 0
      },
      start: { path in
        _ = Tool.run("/bin/launchctl", ["bootstrap", "system", path], patience: patience)
      },
      forget: { _ = endMemory() })
  }

  /// Asks everything in an application to quit, and says whether all of it did. Nothing is forced.
  package func quit(_ application: Application, within limit: Duration) async -> Bool {
    func running() -> [RunningProgram] {
      programs(inside: application.path).filter { !$0.isOfMacOS }
    }
    // launchd would start these again.
    for label in application.jobs { _ = end(job: label) }
    for program in running() {
      if let window = NSRunningApplication(processIdentifier: program.process) {
        window.terminate()
      } else {
        kill(program.process, SIGTERM)
      }
    }
    let end = ContinuousClock.now + limit
    while ContinuousClock.now < end {
      if running().isEmpty { return true }
      try? await Task.sleep(for: .milliseconds(100))
    }
    return running().isEmpty
  }
}
