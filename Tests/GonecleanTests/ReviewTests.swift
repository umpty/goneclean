import Foundation
import GonecleanCore
import GonecleanFiles
import Testing

/// The faults that the first independent review found.
struct ReviewTests {
  private let library = "home/Library"

  private func finding(_ stage: Stage, _ word: String, isComplete: Bool = true) async throws
    -> Finding
  {
    let inventory = await Inventory.read(
      stage.layout, signatures: stage.signatures, isSearchComplete: isComplete)
    guard case .found(let index) = inventory.search(word) else { throw Stage.Missing(word: word) }
    return Finder(layout: stage.layout, inventory: inventory, itself: "io.github.umpty.goneclean")
      .find(inventory.applications[index])
  }

  // MARK: Another copy of the application

  @Test func keepsWhatAnApplicationInsideAnotherOneUses() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Inner.app", "org.example.inner")
    try stage.bundle("Applications/Suite.app", "org.example.suite")
    try stage.bundle("Applications/Suite.app/Contents/Applications/Inner.app", "org.example.inner")
    try stage.file("\(library)/Preferences/org.example.inner.plist")
    let found = try await finding(stage, "Inner")
    let standing = found.standings(in: stage)["\(library)/Preferences/org.example.inner.plist"]
    #expect(standing == .kept(.shared(["Inner"])))
  }

  @Test func keepsEverythingWhenNobodyCouldLookForAnotherCopy() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Twice.app", "org.example.twice")
    try stage.file("\(library)/Preferences/org.example.twice.plist")
    try stage.file("\(library)/Caches/org.example.twice/data")
    let found = try await finding(stage, "Twice", isComplete: false)
    let standings = found.standings(in: stage)
    #expect(standings["\(library)/Preferences/org.example.twice.plist"] == .kept(.unsure))
    #expect(standings["\(library)/Caches/org.example.twice"] == .kept(.unsure))
    #expect(standings["Applications/Twice.app"] == .chosen)
  }

  @Test func namesAFolderThatHasTheNameInsideTheApplication() async throws {
    let stage = try Stage()
    try stage.list(
      "Applications/iTerm.app/Contents/Info.plist",
      ["CFBundleIdentifier": "org.example.term", "CFBundleName": "iTerm2"])
    try stage.file("Applications/iTerm.app/Contents/MacOS/program")
    try stage.file("\(library)/Application Support/iTerm2/db")
    let found = try await finding(stage, "iTerm")
    #expect(found.sameName == ["\(stage.root)/\(library)/Application Support/iTerm2"])
  }

  @Test func takesTheRecentDocumentsThatMacOSWroteWithSmallLetters() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Editor.app", "org.example.CotEditor")
    let recents = "Application Support/com.apple.sharedfilelist/"
    let path = "\(library)/\(recents)com.apple.LSSharedFileList.ApplicationRecentDocuments"
    try stage.file("\(path)/org.example.coteditor.sfl4")
    let found = try await finding(stage, "Editor")
    #expect(found.standings(in: stage)["\(path)/org.example.coteditor.sfl4"] == .chosen)
  }

  // MARK: Where it lies after a restart

  private func writer() throws -> Stage {
    let stage = try Stage()
    try stage.bundle("Applications/Writer.app", "org.example.writer")
    try stage.file("\(library)/Preferences/org.example.writer.plist", "settings")
    try stage.file("\(library)/Caches/org.example.writer/data")
    return stage
  }

  private func chosen(_ finding: Finding) -> [Item] {
    finding.items.filter { $0.standing == .chosen }
  }

  /// What a restart does to a record: macOS gives every disk another number.
  private func afterARestart(_ removal: Removal) throws -> Removal {
    let text = String(decoding: try removal.data(), as: UTF8.self)
    let changed = text.replacing(/"device" : (\d+)/) { "\"device\" : \(Int($0.1)! + 4)" }
    #expect(changed != text)
    return try Removal.read(Data(changed.utf8))
  }

  @Test func putsBackAfterTheDisksGotOtherNumbers() async throws {
    let stage = try writer()
    let remover = Remover(layout: stage.layout, surroundings: Quiet())
    let found = try await stage.find("Writer")
    let removal = try remover.remove(found, confirmed: chosen(found))
    let done = try remover.putBack(try afterARestart(removal))
    #expect(done.state == .putBack)
    #expect(FileManager.default.fileExists(atPath: "\(stage.root)/Applications/Writer.app"))
  }

  @Test func findsTheFolderWhenTheTrashGaveItAnotherName() async throws {
    let stage = try writer()
    let remover = Remover(layout: stage.layout, surroundings: Quiet())
    let found = try await stage.find("Writer")
    let removal = try remover.remove(found, confirmed: chosen(found))
    let renamed = removal.folder + " 2"
    try FileManager.default.moveItem(atPath: removal.folder, toPath: renamed)
    #expect(remover.isThere(removal))
    _ = try remover.putBack(removal)
    #expect(FileManager.default.fileExists(atPath: "\(stage.root)/Applications/Writer.app"))
  }

  @Test func saysNotFoundAndNeverGone() async throws {
    let stage = try writer()
    let remover = Remover(layout: stage.layout, surroundings: Quiet())
    let found = try await stage.find("Writer")
    let removal = try remover.remove(found, confirmed: chosen(found))
    try FileManager.default.removeItem(atPath: removal.folder)
    let refusal = #expect(throws: Refusal.self) { try remover.putBack(removal) }
    let text = refusal?.description ?? ""
    #expect(text.contains("not found") && !text.contains("anymore") && !text.contains("gone"))
  }

  // MARK: A folder that is made again

  @Test func makesAFolderAgainAsItWas() async throws {
    let stage = try Stage()
    let maker = "\(stage.root)/Applications/Maker"
    try stage.bundle("Applications/Maker/Deep.app", "org.example.deep")
    #expect(unsafe chmod(maker, 0o750) == 0)
    #expect(unsafe setxattr(maker, "org.example.note", "x", 1, 0, 0) == 0)
    let remover = Remover(layout: stage.layout, surroundings: Quiet())
    let found = try await stage.find("Deep")
    let removal = try remover.remove(found, confirmed: chosen(found))
    try FileManager.default.removeItem(atPath: maker)
    _ = try remover.putBack(removal)
    let mode = try FileManager.default.attributesOfItem(atPath: maker)[.posixPermissions] as? Int
    #expect(mode == 0o750)
    #expect(unsafe getxattr(maker, "org.example.note", nil, 0, 0, 0) == 1)
  }

  // MARK: Services

  private func daemon(_ stage: Stage) throws -> Move {
    let plist = try stage.file("from/Library/LaunchDaemons/org.example.job.plist")
    try stage.list(
      "from/Library/LaunchDaemons/org.example.job.plist",
      ["Label": "org.example.job", "Program": "/bin/sleep"])
    let (parent, name) = Move.split(plist)
    return Move(
      from: plist, to: plist.replacing("/from/", with: "/to/"),
      identity: try Folder(parent).identity(of: name))
  }

  @Test func startsOnlyTheServicesThatRanBefore() throws {
    let stage = try Stage()
    let move = try daemon(stage)
    let started = Started()
    try Errand(home: stage.layout.home, moves: [move]).carryOut(
      end: { _ in false }, start: { started.add($0) })
    #expect(started.all.isEmpty)

    let again = try Stage()
    let other = try daemon(again)
    let wanted = Started()
    try Errand(home: again.layout.home, moves: [other], starting: [other.to]).carryOut(
      end: { _ in false }, start: { wanted.add($0) })
    #expect(wanted.all == [other.to])
  }

  @Test func saysWhichServicesItEnded() throws {
    let stage = try Stage()
    let move = try daemon(stage)
    let ended = try Errand(home: stage.layout.home, moves: [move]).carryOut(
      end: { $0 == "org.example.job" }, start: { _ in })
    #expect(ended == [move.from])
  }

  @Test func startsEndedJobsAgainWhenNothingIsRemoved() async throws {
    let stage = try writer()
    let quiet = Quiet()
    let remover = Remover(layout: stage.layout, surroundings: quiet)
    let found = try await stage.find("Writer")
    let job = Restart(label: "org.example.agent", path: "/x/org.example.agent.plist")
    #expect(throws: Refusal.self) { try remover.remove(found, confirmed: [], ended: [job]) }
    #expect(quiet.started.all == [job.path])
  }

  @Test func startsEndedJobsAgainAfterPuttingBack() async throws {
    let stage = try writer()
    let quiet = Quiet()
    let remover = Remover(layout: stage.layout, surroundings: quiet)
    let found = try await stage.find("Writer")
    let job = Restart(
      label: "org.example.agent", path: "\(stage.root)/Applications/Writer.app/Contents/job.plist")
    let removal = try remover.remove(found, confirmed: chosen(found), ended: [job])
    #expect(quiet.started.all.isEmpty)
    _ = try remover.putBack(removal)
    #expect(quiet.started.all == [job.path])
  }
}

private final class Started: @unchecked Sendable {
  private let lock = NSLock()
  private var paths: [String] = []
  func add(_ path: String) { lock.withLock { paths.append(path) } }
  var all: [String] { lock.withLock { paths } }
}

/// A Mac that does what it is asked and remembers which jobs were started.
private final class Quiet: Surroundings {
  let started = Started()

  func programs(inside path: String) -> [RunningProgram] { [] }
  func trash(_ path: String) throws -> String {
    let home =
      (path as NSString).deletingLastPathComponent.components(
        separatedBy: "/Library/Application Support/goneclean"
      ).first ?? ""
    let trash = "\(home)/.Trash"
    try FileManager.default.createDirectory(atPath: trash, withIntermediateDirectories: true)
    let place = "\(trash)/\((path as NSString).lastPathComponent)"
    try FileManager.default.moveItem(atPath: path, toPath: place)
    return place
  }
  func end(job label: String) -> Bool { false }
  func process(ofJob label: String) -> Int32? { nil }
  func start(jobAt path: String) -> Bool {
    started.add(path)
    return true
  }
  func forgetSettings() -> Bool { true }
  func register(_ application: String) {}
  func moveAsAdministrator(_ errand: Errand) throws -> [String] { [] }
}
