import Foundation
import GonecleanCore
import GonecleanFiles
import Synchronization
import Testing

/// The Trash of the made up Mac, which can also fail, and what it was asked.
private final class Around: Surroundings {
  struct Broken: Error {}

  let home: String
  let running: [RunningProgram]
  let beforeTrash: (@Sendable (String) throws -> Void)?
  let calls = Mutex<[String]>([])

  init(
    _ stage: Stage, running: [RunningProgram] = [],
    beforeTrash: (@Sendable (String) throws -> Void)? = nil
  ) {
    home = stage.layout.home
    self.running = running
    self.beforeTrash = beforeTrash
  }

  private func note(_ call: String) { calls.withLock { $0.append(call) } }

  func programs(inside path: String) -> [RunningProgram] { running }

  func trash(_ path: String) throws -> String {
    try beforeTrash?(path)
    let name = (path as NSString).lastPathComponent
    let trash = try Folder(home).making(".Trash")
    try Folder((path as NSString).deletingLastPathComponent).move(name, to: trash, as: name)
    return "\(trash.path)/\(name)"
  }

  func end(job label: String) -> Bool {
    note("end \(label)")
    return true
  }
  func start(jobAt path: String) -> Bool {
    note("start \((path as NSString).lastPathComponent)")
    return true
  }
  func forgetSettings() { note("forget") }
  func register(_ application: String) { note("register") }
}

struct RemoverTests {
  private let library = "home/Library"

  private func writer() throws -> Stage {
    let stage = try Stage()
    let path = try stage.bundle("Applications/Writer.app", "org.example.writer")
    try stage.file("\(library)/Caches/org.example.writer/deep/er/data")
    try stage.file("\(library)/Caches/org.example.writer/.DS_Store", "mine")
    try stage.file("\(library)/Caches/org.example.writer/goneclean.json", "mine")
    try stage.file("\(library)/Caches/org.other/data")
    try stage.file("\(library)/Preferences/org.example.writer.plist", "settings")
    try stage.file("home/Documents/letter")
    try stage.link("Applications/Writer.app/Contents/out", to: "\(stage.root)/home/Documents")
    try stage.list(
      "\(library)/LaunchAgents/job.plist",
      ["Label": "org.example.job", "Program": "\(path)/Contents/MacOS/program"])
    return stage
  }

  private func chosen(_ finding: Finding) -> [Item] {
    finding.items.filter { $0.standing == .chosen }
  }

  /// Without what goneclean keeps for itself, and without the time of folders that something was moved out of.
  private func files(_ stage: Stage) throws -> [String: String] {
    try stage.snapshot().filter {
      !$0.key.hasPrefix("home/.Trash") && !$0.key.hasPrefix("home/Library/Application Support")
    }.mapValues { $0.hasPrefix("NSFileTypeDirectory") ? "folder" : $0 }
  }

  @Test func removesAndPutsBackEverything() async throws {
    let stage = try writer()
    let file = "\(stage.root)/\(library)/Preferences/org.example.writer.plist"
    try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file)
    #expect(unsafe setxattr(file, "org.example.note", "x", 1, 0, 0) == 0)
    let before = try files(stage)
    let around = Around(stage)
    let remover = Remover(layout: stage.layout, surroundings: around)
    let finding = try await stage.find("Writer")
    let removal = try remover.remove(finding, confirmed: chosen(finding))

    let after = try files(stage)
    #expect(!after.keys.contains { $0.contains("example.writer") || $0.contains("Writer.app") })
    #expect(after["home/Documents/letter"] == before["home/Documents/letter"])
    #expect(after["\(library)/Caches/org.other/data"] != nil)
    #expect(remover.remaining(of: removal).isEmpty)
    #expect(removal.folder.hasPrefix("\(stage.layout.home)/.Trash/Writer "))
    #expect(FileManager.default.fileExists(atPath: "\(removal.folder)/goneclean.json"))
    #expect(try Folder("\(stage.layout.home)/\(ownFolder)/removing").names().isEmpty)
    #expect(remover.isThere(removal))

    let stored = try #require(remover.removals().all.first)
    let done = try remover.putBack(stored)
    #expect(done.state == .putBack)
    #expect(try files(stage) == before)
    #expect(try Folder("\(stage.layout.home)/.Trash").names().isEmpty)
    #expect(unsafe getxattr(file, "org.example.note", nil, 0, 0, 0) == 1)
    #expect(
      try FileManager.default.attributesOfItem(atPath: file)[.posixPermissions] as? Int == 0o640)
    #expect(
      around.calls.withLock { $0 } == [
        "end org.example.job", "forget", "forget", "register", "start job.plist",
      ])
    #expect(throws: Refusal.alreadyBack) { try remover.putBack(done) }
  }

  private let ownFolder = "Library/Application Support/goneclean"

  @Test func refusesWhatChangedSinceTheList() async throws {
    let stage = try writer()
    let shown = try await stage.find("Writer")
    let cache = "\(stage.root)/\(library)/Caches/org.example.writer"
    try FileManager.default.moveItem(atPath: cache, toPath: "\(stage.root)/away")
    try stage.link("\(library)/Caches/org.example.writer", to: "\(stage.root)/home/Documents")
    let before = try files(stage)
    let remover = Remover(layout: stage.layout, surroundings: Around(stage))
    #expect(throws: Refusal.changed(cache)) {
      try remover.remove(shown, confirmed: chosen(shown))
    }
    let fresh = try await stage.find("Writer")
    #expect(throws: Refusal.notInList(cache)) {
      try remover.remove(fresh, confirmed: chosen(shown))
    }
    #expect(try files(stage) == before)
    #expect(remover.removals().all.isEmpty)
  }

  @Test func refusesANewFolderAtTheOldPlace() async throws {
    let stage = try writer()
    let shown = try await stage.find("Writer")
    let cache = "\(stage.root)/\(library)/Caches/org.example.writer"
    try FileManager.default.moveItem(atPath: cache, toPath: "\(stage.root)/away")
    try stage.file("\(library)/Caches/org.example.writer/new")
    let fresh = try await stage.find("Writer")
    let remover = Remover(layout: stage.layout, surroundings: Around(stage))
    #expect(throws: Refusal.changed(cache)) { try remover.check(fresh, chosen(shown)) }
  }

  @Test(arguments: [
    ("System/Applications/Chess.app", "com.apple.Chess", Finding.Obstacle.ofMacOS),
    ("Applications/goneclean.app", "io.github.umpty.goneclean", .itself),
  ])
  func neverRemovesMacOSOrItself(_ path: String, _ identifier: String, _ obstacle: Finding.Obstacle)
    async throws
  {
    let stage = try Stage()
    try stage.bundle(path, identifier)
    let finding = try await stage.find(identifier)
    let remover = Remover(layout: stage.layout, surroundings: Around(stage))
    #expect(throws: Refusal.obstacle(obstacle)) {
      try remover.remove(finding, confirmed: finding.items)
    }
    #expect(FileManager.default.fileExists(atPath: "\(stage.root)/\(path)"))
  }

  @Test func followsNoFolderThatBecameALink() async throws {
    let stage = try writer()
    try stage.file("home/Documents/org.example.writer/letter")
    let finding = try await stage.find("Writer")
    let caches = "\(stage.root)/\(library)/Caches"
    try FileManager.default.moveItem(atPath: caches, toPath: "\(stage.root)/away")
    try stage.link("\(library)/Caches", to: "\(stage.root)/home/Documents")
    let remover = Remover(layout: stage.layout, surroundings: Around(stage))
    #expect(throws: Refusal.self) { try remover.remove(finding, confirmed: chosen(finding)) }
    #expect(try files(stage)["home/Documents/org.example.writer/letter"] != nil)
    #expect(try files(stage)["Applications/Writer.app"] != nil)
  }

  @Test func refusesWhatStays() async throws {
    let stage = try writer()
    try stage.file("Library/Caches/org.example.writer/x")
    let finding = try await stage.find("Writer")
    let remover = Remover(layout: stage.layout, surroundings: Around(stage))
    #expect(throws: Refusal.notInList("\(stage.root)/Library/Caches/org.example.writer")) {
      try remover.remove(finding, confirmed: finding.items)
    }
    #expect(throws: Refusal.nothingChosen) { try remover.remove(finding, confirmed: []) }
  }

  @Test func waitsForAProgramThatRuns() async throws {
    let stage = try writer()
    let finding = try await stage.find("Writer")
    let main = RunningProgram(process: 1, path: "/x/Writer.app/Contents/MacOS/Writer")
    let widget = RunningProgram(
      process: 2, path: "/x/Writer.app/Contents/PlugIns/W.appex/Contents/MacOS/W")
    let busy = Remover(layout: stage.layout, surroundings: Around(stage, running: [main, widget]))
    #expect(throws: Refusal.running(["Writer"])) {
      try busy.remove(finding, confirmed: chosen(finding))
    }
    let idle = Remover(layout: stage.layout, surroundings: Around(stage, running: [widget]))
    #expect(try idle.remove(finding, confirmed: chosen(finding)).state == .removed)
  }

  @Test func refusesWhatItMayNotMove() async throws {
    let stage = try writer()
    let finding = try await stage.find("Writer")
    let folder = "\(stage.root)/Applications"
    #expect(unsafe chmod(folder, 0o500) == 0)
    defer { unsafe chmod(folder, 0o700) }
    let remover = Remover(layout: stage.layout, surroundings: Around(stage))
    #expect(throws: Refusal.needsAdministrator("\(folder)/Writer.app")) {
      try remover.check(finding, chosen(finding))
    }
  }

  @Test func movesEverythingBackWhenTheTrashFails() async throws {
    let stage = try writer()
    let before = try files(stage)
    let around = Around(stage, beforeTrash: { _ in throw Around.Broken() })
    let remover = Remover(layout: stage.layout, surroundings: around)
    let finding = try await stage.find("Writer")
    #expect(throws: Refusal.self) { try remover.remove(finding, confirmed: chosen(finding)) }
    #expect(try files(stage) == before)
    #expect(remover.removals().all.isEmpty)
    #expect(try Folder("\(stage.layout.home)/\(ownFolder)/removing").names().isEmpty)
    #expect(around.calls.withLock { $0 }.last == "start job.plist")
  }

  @Test func remembersWhatItCouldNotFinish() async throws {
    let stage = try writer()
    let before = try files(stage)
    let blocked = "\(stage.root)/\(library)/Caches/org.example.writer"
    let around = Around(
      stage,
      beforeTrash: { _ in
        try FileManager.default.createDirectory(atPath: blocked, withIntermediateDirectories: false)
        throw Around.Broken()
      })
    let remover = Remover(layout: stage.layout, surroundings: around)
    let finding = try await stage.find("Writer")
    let refusal = #expect(throws: Refusal.self) {
      try remover.remove(finding, confirmed: chosen(finding))
    }
    guard case .stuck(_, let id) = refusal else {
      Issue.record("\(String(describing: refusal))")
      return
    }
    // As after a crash: some things are back, some are not.
    let half = try #require(remover.removals().all.first)
    #expect(half.id == id && half.state == .moving)
    #expect(throws: Refusal.occupied([blocked])) { try remover.putBack(half) }
    try FileManager.default.removeItem(atPath: blocked)
    _ = try remover.putBack(half)
    #expect(try files(stage) == before)
  }

  @Test func putsBackNothingWhenSomethingIsInTheWay() async throws {
    let stage = try writer()
    let remover = Remover(layout: stage.layout, surroundings: Around(stage))
    let finding = try await stage.find("Writer")
    let removal = try remover.remove(finding, confirmed: chosen(finding))
    let new = try stage.file("\(library)/Preferences/org.example.writer.plist", "new")
    let before = try stage.snapshot()
    #expect(throws: Refusal.occupied([new])) { try remover.putBack(removal) }
    #expect(try stage.snapshot() == before)
  }

  @Test func putsBackNothingWhenAPartIsGone() async throws {
    let stage = try writer()
    let remover = Remover(layout: stage.layout, surroundings: Around(stage))
    let finding = try await stage.find("Writer")
    let removal = try remover.remove(finding, confirmed: chosen(finding))
    let part = "\(removal.folder)\(stage.root)/\(library)/Caches/org.example.writer"
    try FileManager.default.moveItem(atPath: part, toPath: "\(stage.root)/away")
    let before = try stage.snapshot()
    #expect(throws: Refusal.gone(part)) { try remover.putBack(removal) }
    #expect(try stage.snapshot() == before)
    try FileManager.default.removeItem(atPath: removal.folder)
    #expect(!remover.isThere(removal))
    #expect(throws: Refusal.gone(removal.folder)) { try remover.putBack(removal) }
  }

  @Test func makesAFolderThatIsMissingOnTheWayBack() async throws {
    let stage = try writer()
    let remover = Remover(layout: stage.layout, surroundings: Around(stage))
    let finding = try await stage.find("Writer")
    let removal = try remover.remove(finding, confirmed: chosen(finding))
    try FileManager.default.removeItem(atPath: "\(stage.root)/\(library)/Caches")
    _ = try remover.putBack(removal)
    #expect(try files(stage)["\(library)/Caches/org.example.writer/deep/er/data"] != nil)
  }

  @Test func doesNotFollowALinkOnTheWayBack() async throws {
    let stage = try writer()
    let remover = Remover(layout: stage.layout, surroundings: Around(stage))
    let finding = try await stage.find("Writer")
    let removal = try remover.remove(finding, confirmed: chosen(finding))
    let caches = "\(stage.root)/\(library)/Caches"
    try FileManager.default.moveItem(atPath: caches, toPath: "\(stage.root)/away")
    try stage.link("\(library)/Caches", to: "\(stage.root)/home/Documents")
    #expect(throws: Refusal.self) { try remover.putBack(removal) }
    #expect(remover.isThere(removal))
    #expect(try Folder("\(stage.root)/home/Documents").names() == ["letter"])
  }

  @Test func refusesARecordThatWasChanged() async throws {
    let stage = try writer()
    let remover = Remover(layout: stage.layout, surroundings: Around(stage))
    let finding = try await stage.find("Writer")
    let removal = try remover.remove(finding, confirmed: chosen(finding))
    let file = "\(stage.layout.home)/\(ownFolder)/removals/\(removal.id.uuidString).json"
    let text = try String(contentsOfFile: file, encoding: .utf8)
    try Data(text.replacing("/Preferences/", with: "/../../").utf8).write(to: URL(filePath: file))
    #expect(throws: Refusal.self) { try remover.putBack(#require(remover.removals().all.first)) }
    try Data(text.replacing("\"format\" : 1", with: "\"format\" : 2").utf8)
      .write(to: URL(filePath: file))
    #expect(throws: Refusal.newer) { try remover.putBack(#require(remover.removals().all.first)) }
    try Data("{".utf8).write(to: URL(filePath: file))
    #expect(remover.removals().all.isEmpty && remover.removals().broken == [file])
  }
}
