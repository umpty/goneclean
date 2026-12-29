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
  /// Folders that only an administrator may change, or nothing when he says no.
  let closed: [String]?
  let layout: Layout
  /// The labels of services of root that run.
  let daemons: Set<String>
  let whenForgetting: (@Sendable () -> Void)?
  let whenEnding: (@Sendable () -> Void)?
  /// Whether the administrator ends after his work without a word.
  let isCutOff: Bool
  /// Whether macOS does what it is asked.
  let follows: Bool

  init(
    _ stage: Stage, running: [RunningProgram] = [], closed: [String]? = nil,
    isCutOff: Bool = false, follows: Bool = true, daemons: Set<String> = [],
    whenForgetting: (@Sendable () -> Void)? = nil, whenEnding: (@Sendable () -> Void)? = nil,
    beforeTrash: (@Sendable (String) throws -> Void)? = nil
  ) {
    home = stage.layout.home
    layout = stage.layout
    self.closed = closed
    self.follows = follows
    self.daemons = daemons
    self.isCutOff = isCutOff
    self.whenForgetting = whenForgetting
    self.whenEnding = whenEnding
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
    whenEnding?()
    return true
  }
  func process(ofJob label: String) -> Int32? { label == "org.example.job" ? 3 : nil }
  func start(jobAt path: String) -> Bool {
    note("start \((path as NSString).lastPathComponent)")
    return follows
  }
  func forgetSettings() -> Bool {
    note("forget")
    whenForgetting?()
    return follows
  }
  func register(_ application: String) { note("register") }

  func moveAsAdministrator(_ errand: Errand) throws -> [String] {
    note("administrator \(errand.moves.count)")
    for path in errand.starting { note("starting \((path as NSString).lastPathComponent)") }
    guard let closed else { throw Refusal.noAdministrator }
    try errand.check(layout)
    for path in closed { _ = unsafe chmod(path, 0o700) }
    defer { for path in closed { _ = unsafe chmod(path, 0o500) } }
    let ended = try errand.carryOut(
      end: { [daemons] in daemons.contains($0) },
      start: { [self] in note("daemon \(($0 as NSString).lastPathComponent)") })
    if isCutOff { throw Refusal.failed("cut off") }
    return ended
  }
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

  @Test func saysWhenMacOSDoesNotFollow() async throws {
    let stage = try writer()
    let finding = try await stage.find("Writer")
    let good = Remover(layout: stage.layout, surroundings: Around(stage))
    let first = try good.remove(finding, confirmed: chosen(finding))
    #expect(first.warnings == nil)
    #expect(try good.putBack(first).warnings == nil)
    let bad = Remover(layout: stage.layout, surroundings: Around(stage, follows: false))
    let second = try bad.remove(await stage.find("Writer"), confirmed: chosen(finding))
    #expect(second.warnings?.count == 1)
    let warnings = try #require(try bad.putBack(second).warnings)
    #expect(warnings.count == 2 && warnings[1].contains("org.example.job"))
  }

  /// The record is written before the first change, and again when it knows which agents were ended.
  @Test func writesTheRecordBeforeAndAfterTheAgentsWereEnded() async throws {
    final class Holder: @unchecked Sendable { var remover: Remover? }
    let stage = try writer()
    let holder = Holder()
    let seen = Mutex<[Bool]>([])
    let around = Around(
      stage,
      whenEnding: { seen.withLock { $0 = [holder.remover?.removals().all.count == 1] } },
      beforeTrash: { _ in
        let all = holder.remover?.removals().all ?? []
        seen.withLock { $0 += [all.first?.entries.contains { $0.job != nil } == true] }
      })
    let remover = Remover(layout: stage.layout, surroundings: around)
    holder.remover = remover
    let finding = try await stage.find("Writer")
    _ = try remover.remove(finding, confirmed: chosen(finding))
    #expect(seen.withLock { $0 } == [true, true])
  }

  @Test func bringsTheSettingsBackBeforeTheApplication() async throws {
    let stage = try writer()
    let finding = try await stage.find("Writer")
    let removal = try Remover(layout: stage.layout, surroundings: Around(stage))
      .remove(finding, confirmed: chosen(finding))
    let application = "\(stage.root)/Applications/Writer.app"
    let settings = "\(stage.root)/\(library)/Preferences/org.example.writer.plist"
    let seen = Mutex<[Bool]>([])
    let around = Around(
      stage,
      whenForgetting: {
        let there = [settings, application].map { FileManager.default.fileExists(atPath: $0) }
        seen.withLock { $0 += there }
      })
    _ = try Remover(layout: stage.layout, surroundings: around).putBack(removal)
    #expect(seen.withLock { $0 } == [true, false])
    #expect(FileManager.default.fileExists(atPath: application))
  }

  @Test func bringsTheSettingsBackBeforeAnApplicationOfRoot() async throws {
    let stage = try writer()
    let place = "\(stage.root)/Applications"
    let everybody = "\(stage.root)/\(library)/Caches"
    for path in [place, everybody] { #expect(unsafe chmod(path, 0o500) == 0) }
    defer { for path in [place, everybody] { unsafe chmod(path, 0o700) } }
    let finding = try await stage.find("Writer")
    let first = Around(stage, closed: [place, everybody])
    let removal = try Remover(layout: stage.layout, surroundings: first)
      .remove(finding, confirmed: chosen(finding))
    let settings = "\(stage.root)/\(library)/Preferences/org.example.writer.plist"
    let seen = Mutex<[Bool]>([])
    let around = Around(
      stage, closed: [place, everybody],
      whenForgetting: {
        let there = [settings, "\(place)/Writer.app"].map {
          FileManager.default.fileExists(atPath: $0)
        }
        seen.withLock { $0 += there }
      })
    _ = try Remover(layout: stage.layout, surroundings: around).putBack(removal)
    #expect(seen.withLock { $0 } == [true, false])
    #expect(FileManager.default.fileExists(atPath: "\(place)/Writer.app"))
  }

  @Test(arguments: [true, false]) func startsAServiceOfRootOnlyWhenItRanBefore(_ ran: Bool)
    async throws
  {
    let stage = try writer()
    let programs = "\(stage.root)/Applications/Writer.app/Contents/MacOS/program"
    try stage.list(
      "Library/LaunchDaemons/org.example.daemon.plist",
      ["Label": "org.example.daemon", "Program": programs])
    let folder = "\(stage.root)/Library/LaunchDaemons"
    #expect(unsafe chmod(folder, 0o500) == 0)
    defer { unsafe chmod(folder, 0o700) }
    let found = try await stage.find("Writer")
    let around = Around(stage, closed: [folder], daemons: ran ? ["org.example.daemon"] : [])
    let remover = Remover(layout: stage.layout, surroundings: around)
    let removal = try remover.remove(found, confirmed: chosen(found))
    #expect(removal.entries.contains { $0.job == "org.example.daemon" } == ran)
    // Bringing it back is refused here, because the file is of the user and not of root. What he was asked to start
    // is what counts.
    _ = try? remover.putBack(removal)
    #expect(around.calls.withLock { $0 }.contains("starting org.example.daemon.plist") == ran)
  }

  @Test func theAdministratorEndsTheMemoryBeforeTheApplicationComes() throws {
    let stage = try Stage()
    let settings = try stage.file("from/Library/Preferences/a.plist")
    let application = try stage.bundle("from/Applications/A.app", "org.example.a")
    let moves = try [settings, application].map { path in
      let (parent, name) = Move.split(path)
      return Move(
        from: path, to: path.replacing("/from/", with: "/to/"),
        identity: try Folder(parent).identity(of: name))
    }
    var states: [Bool] = []
    try Errand(home: stage.layout.home, moves: moves).carryOut(
      end: { _ in false }, start: { _ in },
      forget: { states += moves.map { FileManager.default.fileExists(atPath: $0.to) } })
    #expect(states == [true, false])
  }

  @Test func saysWhenTheAdministratorStoppedHalfway() async throws {
    let stage = try writer()
    let place = "\(stage.root)/Applications"
    #expect(unsafe chmod(place, 0o500) == 0)
    defer { unsafe chmod(place, 0o700) }
    let around = Around(stage, closed: [place], isCutOff: true)
    let remover = Remover(layout: stage.layout, surroundings: around)
    let finding = try await stage.find("Writer")
    let refusal = #expect(throws: Refusal.self) {
      try remover.remove(finding, confirmed: chosen(finding))
    }
    guard case .stuck = refusal else {
      Issue.record("\(String(describing: refusal))")
      return
    }
    #expect(remover.removals().all.count == 1)
  }

  @Test func bringsNothingBackWhenTheApplicationCannotCome() async throws {
    let stage = try writer()
    let finding = try await stage.find("Writer")
    let removal = try Remover(layout: stage.layout, surroundings: Around(stage))
      .remove(finding, confirmed: chosen(finding))
    let before = try files(stage)
    let application = "\(stage.root)/Applications/Writer.app"
    let around = Around(
      stage,
      whenForgetting: {
        try? FileManager.default.createDirectory(
          atPath: application, withIntermediateDirectories: false)
      })
    let remover = Remover(layout: stage.layout, surroundings: around)
    #expect(throws: Refusal.self) { try remover.putBack(removal) }
    try FileManager.default.removeItem(atPath: application)
    #expect(try files(stage) == before)
    #expect(remover.isThere(removal))
  }

  @Test func refusesWhatStays() async throws {
    let stage = try writer()
    try stage.link("\(library)/Logs/org.example.writer", to: "/tmp")
    let finding = try await stage.find("Writer")
    let remover = Remover(layout: stage.layout, surroundings: Around(stage))
    #expect(throws: Refusal.notInList("\(stage.root)/\(library)/Logs/org.example.writer")) {
      try remover.remove(finding, confirmed: finding.items)
    }
    #expect(throws: Refusal.nothingChosen) { try remover.remove(finding, confirmed: []) }
  }

  @Test func refusesWhatIsOnAnotherDisk() async throws {
    let stage = try writer()
    let finding = try await stage.find("Writer")
    let real = try #require(finding.items.first)
    let far = Item(
      path: real.path, kind: real.kind,
      identity: FileIdentity(
        device: real.identity.device + 1, number: 1, born: 1, kind: .folder, owner: getuid()),
      standing: .chosen, evidence: "x")
    let other = Finding(
      application: finding.application, items: [far], sameName: [], unseen: [], obstacle: nil)
    let remover = Remover(layout: stage.layout, surroundings: Around(stage))
    #expect(throws: Refusal.otherDisk(real.path)) { try remover.remove(other, confirmed: [far]) }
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
    let agent = RunningProgram(process: 3, path: "/x/Writer.app/Contents/MacOS/helper")
    let idle = Remover(layout: stage.layout, surroundings: Around(stage, running: [widget, agent]))
    let without = chosen(finding).filter { $0.kind != .agent }
    #expect(throws: Refusal.running(["helper"])) { try idle.check(finding, without) }
    #expect(try idle.remove(finding, confirmed: chosen(finding)).state == .removed)
  }

  @Test func asksAnAdministratorOnlyForWhatNeedsHim() async throws {
    let stage = try writer()
    let before = try files(stage)
    let folder = "\(stage.root)/Applications"
    #expect(unsafe chmod(folder, 0o500) == 0)
    defer { unsafe chmod(folder, 0o700) }
    let around = Around(stage, closed: [folder])
    let remover = Remover(layout: stage.layout, surroundings: around)
    let finding = try await stage.find("Writer")
    let removal = try remover.remove(finding, confirmed: chosen(finding))
    #expect(remover.remaining(of: removal).isEmpty)
    _ = try remover.putBack(removal)
    #expect(try files(stage) == before)
    #expect(
      around.calls.withLock { $0 }.filter { $0.hasPrefix("adm") }
        == ["administrator 1", "administrator 1"])
  }

  @Test func changesNothingWhenTheAdministratorSaysNo() async throws {
    let stage = try writer()
    let before = try files(stage)
    let folder = "\(stage.root)/Applications"
    #expect(unsafe chmod(folder, 0o500) == 0)
    defer { unsafe chmod(folder, 0o700) }
    let remover = Remover(layout: stage.layout, surroundings: Around(stage))
    let finding = try await stage.find("Writer")
    #expect(throws: Refusal.noAdministrator) {
      try remover.remove(finding, confirmed: chosen(finding))
    }
    #expect(try files(stage) == before)
    #expect(remover.removals().all.isEmpty)
  }

  @Test func theAdministratorMovesNothingElse() throws {
    let stage = try Stage()
    let root = stage.root
    let home = stage.layout.home
    let stageFolder = "\(home)/Library/Application Support/goneclean/removing/X/W"
    func check(_ from: String, _ to: String, owner: UInt32 = 0) throws {
      let identity = FileIdentity(device: 1, number: 1, born: 1, kind: .folder, owner: owner)
      try Errand(home: home, moves: [Move(from: from, to: to, identity: identity)])
        .check(stage.layout)
    }
    let application = "\(root)/Applications/A.app"
    let daemon = "\(root)/Library/LaunchDaemons/a.plist"
    try check(application, stageFolder + application, owner: 501)
    try check(stageFolder + application, application, owner: 501)
    try check(daemon, stageFolder + daemon)
    try check("\(home)/.Trash/W\(daemon)", daemon)
    for (from, to) in [
      ("/etc/hosts", stageFolder + "/etc/hosts"),
      (daemon, "/tmp/x\(daemon)"),
      (application, stageFolder + daemon),
      ("\(home)/.Trash/W\(application)", daemon),
      ("\(home)/.Trash/../../evil\(daemon)", daemon),
      ("\(home)/Documents/x", stageFolder + "\(home)/Documents/x"),
      ("\(root)/Library/LaunchDaemons", stageFolder + "\(root)/Library/LaunchDaemons"),
      (daemon, application),
    ] {
      #expect(throws: Errand.Problem.self) { try check(from, to) }
    }
    #expect(throws: Errand.Problem.notAllowed(daemon)) {
      try check("\(home)/.Trash/W\(daemon)", daemon, owner: 501)
    }
  }

  @Test func theAdministratorMovesAllOrNothing() async throws {
    let stage = try writer()
    let finding = try await stage.find("Writer")
    let before = try files(stage)
    let stageFolder = "\(stage.root)/stage"
    try stage.file("stage/x")
    var moves = finding.items.map {
      Move(from: $0.path, to: stageFolder + $0.path, identity: $0.identity)
    }
    moves.append(Move(from: "/none/x", to: stageFolder + "/none/x", identity: moves[0].identity))
    #expect(throws: (any Error).self) {
      try Errand(home: stage.layout.home, moves: moves).carryOut(
        end: { _ in false }, start: { _ in })
    }
    #expect(try files(stage).filter { !$0.key.hasPrefix("stage") } == before)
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
