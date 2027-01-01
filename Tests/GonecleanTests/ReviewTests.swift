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
    #expect(text.contains("is not found in the Trash") && !text.contains("anymore"))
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
  // MARK: The second review

  @Test func saysThatTheTrashCannotBeReadAndNotThatItIsNotFound() async throws {
    let stage = try writer()
    let remover = Remover(layout: stage.layout, surroundings: Quiet())
    let found = try await stage.find("Writer")
    let removal = try remover.remove(found, confirmed: chosen(found))
    let trash = "\(stage.layout.home)/.Trash"
    #expect(unsafe chmod(trash, 0o000) == 0)
    defer { unsafe chmod(trash, 0o700) }
    #expect(remover.availability(of: removal) == .unreadable)
    #expect(!remover.isThere(removal))
    let refusal = #expect(throws: Refusal.self) { try remover.putBack(removal) }
    let text = refusal?.description ?? ""
    #expect(text.contains("Full Disk Access") && !text.contains("not found"))
    unsafe chmod(trash, 0o700)
    #expect(remover.availability(of: removal) == .there)
  }

  @Test func saysNotFoundWhenItIsReallyNotThere() async throws {
    let stage = try writer()
    let remover = Remover(layout: stage.layout, surroundings: Quiet())
    let found = try await stage.find("Writer")
    let removal = try remover.remove(found, confirmed: chosen(found))
    try FileManager.default.removeItem(atPath: removal.folder)
    #expect(remover.availability(of: removal) == .notFound)
  }

  @Test func findsTheFolderByItsBookmarkWhereverItWent() async throws {
    let stage = try writer()
    let remover = Remover(layout: stage.layout, surroundings: Quiet())
    let found = try await stage.find("Writer")
    var removal = try remover.remove(found, confirmed: chosen(found))
    let elsewhere = "\(stage.root)/home/Elsewhere"
    try FileManager.default.createDirectory(atPath: elsewhere, withIntermediateDirectories: true)
    try FileManager.default.moveItem(
      atPath: removal.folder,
      toPath: "\(elsewhere)/\((removal.folder as NSString).lastPathComponent)")
    #expect(remover.isThere(removal))
    removal.folderBookmark = nil
    #expect(!remover.isThere(removal))
  }

  @Test func findsTheFolderByWhatItIsWhenTheNameChanged() async throws {
    let stage = try writer()
    let remover = Remover(layout: stage.layout, surroundings: Quiet())
    let found = try await stage.find("Writer")
    var removal = try remover.remove(found, confirmed: chosen(found))
    try FileManager.default.moveItem(atPath: removal.folder, toPath: removal.folder + " 3")
    removal.folderBookmark = nil
    #expect(remover.isThere(removal))
  }

  @Test func anotherVolumeIsNotTheSameThing() {
    func identity(_ volume: String?) -> FileIdentity {
      FileIdentity(device: 1, number: 2, born: 3, kind: .file, owner: 4, volume: volume)
    }
    #expect(identity("a") != identity("b"))
    #expect(identity("a") == identity("a"))
    #expect(identity("a") == identity(nil))
    #expect(
      FileIdentity(device: 1, number: 2, born: 3, kind: .file, owner: 4, volume: "a")
        == FileIdentity(device: 9, number: 2, born: 3, kind: .file, owner: 4, volume: "a"))
  }

  @Test func doesNotHoldBackForAServiceOfRootInsideTheApplication() async throws {
    let stage = try Stage()
    let path = try stage.bundle("Applications/Writer.app", "org.example.writer")
    try stage.list(
      "Library/LaunchDaemons/org.example.daemon.plist",
      ["Label": "org.example.daemon", "Program": "\(path)/Contents/MacOS/program"])
    let program = RunningProgram(process: 77, path: "\(path)/Contents/MacOS/program")
    let found = try await stage.find("Writer")
    let daemon = found.items.filter { $0.kind == .daemon }
    #expect(daemon.count == 1 && daemon[0].standing == .chosen)
    let with = Remover(
      layout: stage.layout,
      surroundings: Quiet(running: [program], processes: ["org.example.daemon": 77]))
    try with.check(found, chosen(found))
    #expect(throws: Refusal.self) {
      try with.check(found, chosen(found).filter { $0.kind != .daemon })
    }
  }

  // MARK: Copies

  @Test func keepsWhatACopyThatLaunchServicesKnowsStillUses() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Twice.app", "org.example.twice")
    let copy = try stage.bundle("Downloads/Twice.app", "org.example.twice")
    try stage.file("\(library)/Preferences/org.example.twice.plist")
    let inventory = await Inventory.read(
      stage.layout, signatures: stage.signatures,
      registered: { $0 == "org.example.twice" ? [copy] : [] })
    let found = Finder(layout: stage.layout, inventory: inventory, itself: "x")
      .find(inventory.applications.first { $0.path.hasSuffix("/Applications/Twice.app") }!)
    #expect(
      found.standings(in: stage)["\(library)/Preferences/org.example.twice.plist"]
        == .kept(.shared(["Twice"])))
  }

  @Test func findsACopyInsideAVeryLargeApplication() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Deep.app", "org.example.deep")
    try stage.bundle("Applications/Large.app", "org.example.large")
    try stage.bundle("Applications/Large.app/Contents/SharedSupport/Deep.app", "org.example.deep")
    for number in 0..<4100 {
      try stage.file("Applications/Large.app/Contents/Resources/f\(number)", "")
    }
    try stage.file("\(library)/Preferences/org.example.deep.plist")
    let found = try await finding(stage, "Deep")
    #expect(
      found.standings(in: stage)["\(library)/Preferences/org.example.deep.plist"]
        == .kept(.shared(["Deep"])))
  }

  @Test func saysWhenItDidNotLookThroughAnApplicationCompletely() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Large.app", "org.example.large")
    for number in 0..<5 {
      try stage.file("Applications/Large.app/Contents/Resources/d\(number)/f", "")
    }
    let inventory = await Inventory.read(
      stage.layout, signatures: stage.signatures, nestedLimit: 3)
    #expect(inventory.unseen.contains { $0.code == FileProblem.tooMuch })
    let found = Finder(layout: stage.layout, inventory: inventory, itself: "x")
      .find(inventory.applications[0])
    #expect(found.unseen.contains { $0.description.contains("too much to look through") })
  }

  @Test func startsEndedJobsAgainWhenTheOwnFolderCannotBeWritten() async throws {
    let stage = try writer()
    let quiet = Quiet()
    let remover = Remover(layout: stage.layout, surroundings: quiet)
    let found = try await stage.find("Writer")
    let support = "\(stage.layout.home)/Library/Application Support"
    try FileManager.default.createDirectory(atPath: support, withIntermediateDirectories: true)
    #expect(unsafe chmod(support, 0o500) == 0)
    defer { unsafe chmod(support, 0o700) }
    let job = Restart(label: "org.example.agent", path: "/x/org.example.agent.plist")
    #expect(throws: Refusal.self) {
      try remover.remove(found, confirmed: chosen(found), ended: [job])
    }
    #expect(quiet.started.all == [job.path])
  }

  @Test func writesTheRecordBeforeAnythingIsEndedAndTakesItBack() async throws {
    let stage = try writer()
    let quiet = Quiet()
    let remover = Remover(layout: stage.layout, surroundings: quiet)
    let found = try await stage.find("Writer")
    let job = Restart(label: "org.example.agent", path: "/x/org.example.agent.plist")
    let pending = try remover.begin(found, confirmed: chosen(found), jobs: [job])
    #expect(remover.removals().all.count == 1)
    #expect(quiet.started.all.isEmpty)
    #expect(FileManager.default.fileExists(atPath: "\(stage.root)/Applications/Writer.app"))
    remover.abandon(pending)
    #expect(quiet.started.all == [job.path])
    #expect(remover.removals().all.isEmpty)
    #expect(FileManager.default.fileExists(atPath: "\(stage.root)/Applications/Writer.app"))
  }

  @Test func findsCopiesInTheHomeFolderWithoutSpotlight() throws {
    let stage = try Stage()
    let downloaded = try stage.bundle("home/Downloads/old/Twice.app", "org.example.twice")
    try stage.bundle("home/Library/Caches/Cached.app", "org.example.cached")
    try stage.bundle("home/.Trash/Gone.app", "org.example.gone")
    try stage.bundle("home/code/node_modules/Module.app", "org.example.module")
    let found = Copies.search([stage.layout.home], skipping: ["Library"])
    #expect(found.paths == [downloaded])
    #expect(found.isComplete)
  }

  @Test func saysWhenItCouldNotLookEverywhereForCopies() throws {
    let stage = try Stage()
    for number in 0..<5 { try stage.file("home/Documents/d\(number)/f") }
    #expect(!Copies.search([stage.layout.home], limit: 3).isComplete)
    let closed = "\(stage.layout.home)/Documents/d0"
    #expect(unsafe chmod(closed, 0o000) == 0)
    defer { unsafe chmod(closed, 0o700) }
    #expect(!Copies.search([stage.layout.home]).isComplete)
  }

  @Test func doesNotWaitForEverWhenMacOSDoesNotAnswer() {
    let began = ContinuousClock.now
    let slow = Copies.within(0.2) { found in
      found("/first.app")
      Thread.sleep(forTimeInterval: 3)
      return true
    }
    #expect(ContinuousClock.now - began < .seconds(2))
    #expect(slow.paths == ["/first.app"] && !slow.isComplete)
    let quick = Copies.within(2) { found in
      found("/first.app")
      return true
    }
    #expect(quick.paths == ["/first.app"] && quick.isComplete)
  }

  @Test func theNoteAboutMissingCopiesIsShort() {
    #expect(Words.reason(.unsure).count <= 20)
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
  let running: [RunningProgram]
  let processes: [String: Int32]

  init(running: [RunningProgram] = [], processes: [String: Int32] = [:]) {
    self.running = running
    self.processes = processes
  }

  func programs(inside path: String) -> [RunningProgram] { running }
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
  func process(ofJob label: String) -> Int32? { processes[label] }
  func start(jobAt path: String) -> Bool {
    started.add(path)
    return true
  }
  func forgetSettings() -> Bool { true }
  func register(_ application: String) {}
  func moveAsAdministrator(_ errand: Errand) throws -> [String] { [] }
}
