import Foundation
import GonecleanCore
import GonecleanFiles
import Testing

struct ErrandTests {
  /// An errand that brings one thing back to a library, into a folder that is asked to be like `facts`.
  private func errand(_ stage: Stage, _ facts: FolderFacts) -> Errand {
    let folder = "\(stage.root)/Library/PrivilegedHelperTools"
    let place = "\(folder)/org.example.helper"
    let move = Move(
      from: "\(stage.layout.home)/.Trash/x\(place)", to: place,
      identity: FileIdentity(device: 1, number: 2, born: 3, kind: .file, owner: 0),
      parents: [folder: facts])
    return Errand(home: stage.layout.home, moves: [move])
  }

  private func facts(_ mode: UInt16, owner: UInt32 = 0, access: String? = nil) -> FolderFacts {
    FolderFacts(mode: mode, owner: owner, group: 0, flags: 0, access: access)
  }

  @Test func makesAFolderOfTheLibraryOnlyForRoot() throws {
    let stage = try Stage()
    try errand(stage, facts(0o755)).check(stage.layout)
    try errand(stage, facts(0o1755)).check(stage.layout)
    let deny = "!#acl 1\ngroup:ABCDEFAB:everyone:12:deny:delete\n"
    try errand(stage, facts(0o755, access: deny)).check(stage.layout)
    let allow = "!#acl 1\ngroup:ABCDEFAB:everyone:12:allow:write\n"
    let more = [
      facts(0o777), facts(0o775), facts(0o757), facts(0o755, owner: 501),
      facts(0o755, access: allow),
    ]
    for asked in more {
      #expect(throws: Errand.Problem.self) { try errand(stage, asked).check(stage.layout) }
    }
  }

  @Test func leavesAFolderThatIsThereAsItIs() throws {
    let stage = try Stage()
    try stage.file("Library/PrivilegedHelperTools/other")
    // Nothing is made, so what the record says about it does not matter.
    try errand(stage, facts(0o775)).check(stage.layout)
  }

  private func application(_ stage: Stage, _ facts: FolderFacts) -> Errand {
    let folder = "\(stage.root)/Applications/Vendor"
    let place = "\(folder)/Tool.app"
    let move = Move(
      from: "\(stage.layout.home)/.Trash/x\(place)", to: place,
      identity: FileIdentity(device: 1, number: 2, born: 3, kind: .folder, owner: 0),
      parents: [folder: facts])
    return Errand(home: stage.layout.home, moves: [move])
  }

  @Test func makesAFolderForApplicationsOnlyWithoutWritingForStrangers() throws {
    let stage = try Stage()
    let me = getuid()
    func folder(_ mode: UInt16, _ owner: UInt32, _ group: UInt32, _ access: String? = nil)
      -> FolderFacts
    {
      FolderFacts(mode: mode, owner: owner, group: group, flags: 0, access: access)
    }
    // As the Finder and installers make them.
    for usual in [folder(0o755, me, 80), folder(0o775, 0, 80), folder(0o755, 0, 0)] {
      try application(stage, usual).check(stage.layout)
    }
    let allow = "!#acl 1\ngroup:ABCDEFAB:everyone:12:allow:write\n"
    let more = [
      folder(0o777, me, 80), folder(0o757, 0, 0), folder(0o775, me, 20),
      folder(0o755, me + 1, 80), folder(0o755, 0, 0, allow),
    ]
    for asked in more {
      #expect(throws: Errand.Problem.self) { try application(stage, asked).check(stage.layout) }
    }
  }

  @Test func givesAFolderThatIsMadeAgainNoFlagThatLocksIt() throws {
    let stage = try Stage()
    let (_, made) = try Folder(stage.root).make("again")
    let path = "\(stage.root)/again"
    defer { unsafe chflags(path, 0) }
    let flags = UInt32(UF_IMMUTABLE | UF_APPEND | UF_HIDDEN)
    Folder.restore(
      made,
      like: [path: FolderFacts(mode: 0o755, owner: getuid(), group: getgid(), flags: flags)])
    var status = stat()
    #expect(unsafe lstat(path, &status) == 0)
    #expect(status.st_flags == UInt32(UF_HIDDEN))
  }
}
