import Foundation
import GonecleanCore
import GonecleanFiles
import Testing

struct LeftoverTests {
  private let library = "home/Library"

  private func find(_ stage: Stage, known: Set<String> = []) async -> LeftoverFinder.Result {
    LeftoverFinder(layout: stage.layout, inventory: await stage.inventory()) {
      known.contains($0.text)
    }.find()
  }

  @Test func findsOnlyWhatNobodyClaims() async throws {
    let stage = try Stage()
    try stage.bundle(
      "Applications/Here.app", "org.here.app",
      trusted("org.here.app", groups: ["TEAM123456.org.here"]))
    try stage.bundle("Applications/Here.app/Contents/XPCServices/U.xpc", "org.updates.service")
    let present = [
      "Preferences/org.here.app.plist", "Preferences/org.here.app.old.plist",
      "Group Containers/TEAM123456.org.here/x", "Caches/org.updates.service/x",
      "Caches/com.apple.something/x", "Group Containers/group.com.apple.notes/x",
      "Application Support/Some Name/x", "Caches/two.words/x", "Caches/org.known.app/x",
    ]
    for path in present { try stage.file("\(library)/\(path)") }
    #expect(await find(stage, known: ["org.known.app"]).leftovers.isEmpty)

    try stage.file("\(library)/Preferences/org.gone.app.plist")
    try stage.file("\(library)/Caches/org.gone.app.helper/x")
    try stage.file("\(library)/Caches/org.gone.apple/x")
    try stage.link("\(library)/Caches/org.link.app", to: "\(stage.root)/home")
    let found = await find(stage, known: ["org.known.app"]).leftovers
    #expect(found.map(\.id) == ["org.gone.app", "org.gone.apple"])
    #expect(found.first?.items.count == 2)
    #expect(found.flatMap(\.items).allSatisfy { $0.standing == .offered })
  }

  @Test func namesWhatIsLeftOfTheSameMaker() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Here.app", "org.maker.here")
    try stage.file("\(library)/Caches/org.maker.gone/x")
    #expect(await find(stage).leftovers.first?.ofSameMaker == ["Here"])
  }

  @Test func keepsWhatSyncs() async throws {
    let stage = try Stage()
    try stage.file("\(library)/Mobile Documents/iCloud~org~gone~app/letter")
    try stage.file("\(library)/Containers/org.gone.app/x")
    try stage.file("\(library)/Preferences/org.gone.app.plist")
    let items = await find(stage).leftovers.flatMap(\.items)
    #expect(items.map(\.standing) == [.kept(.syncs), .offered])
    #expect(!items.contains { $0.path.contains("Mobile Documents") })
  }

  @Test func findsAJobWhoseProgramIsGone() async throws {
    let stage = try Stage()
    let agents = "\(library)/LaunchAgents"
    try stage.list("\(agents)/a.plist", ["Label": "org.gone.job", "Program": "/does/not/exist"])
    try stage.list("\(agents)/b.plist", ["Label": "org.other.job", "Program": "/bin/ls"])
    try stage.list("\(agents)/c.plist", ["Label": "org.third.job"])
    #expect(await find(stage).leftovers.map(\.id) == ["org.gone.job"])
  }

  @Test func doesNotCallTheDataOfAnUnclearMakerLeftOver() async throws {
    let stage = try Stage()
    stage.signatures.unreadable = [try stage.bundle("Applications/Here.app", "org.maker.here")]
    try stage.file("\(library)/Caches/org.maker.gone/x")
    #expect(await find(stage).leftovers.isEmpty)
  }
}
