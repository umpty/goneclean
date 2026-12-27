import Foundation
import GonecleanCore
import GonecleanFiles
import Testing

struct FinderTests {
  private let library = "home/Library"

  @Test func findsWhatHasTheIdentifier() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Writer.app", "org.example.writer")
    let places = [
      "Application Support/org.example.writer/data", "Caches/org.example.writer/data",
      "Caches/org.example.writer.ShipIt/data", "Containers/org.example.writer/Data/x",
      "Preferences/org.example.writer.plist",
      "Preferences/org.example.writer.LSSharedFileList.plist",
      "Preferences/ByHost/org.example.writer.0A1B2C3D-0000-1111-2222-333344445555.plist",
      "HTTPStorages/org.example.writer/data", "HTTPStorages/org.example.writer.binarycookies",
      "Cookies/org.example.writer.binarycookies", "WebKit/org.example.writer/data",
      "Saved Application State/org.example.writer.savedState/data", "Logs/org.example.writer/log",
      "Application Scripts/org.example.writer/a",
      "Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments/org.example.writer.sfl3",
    ]
    for place in places { try stage.file("\(library)/\(place)") }
    let finding = try await stage.find("Writer")
    #expect(finding.items.count == places.count + 1)
    #expect(finding.items.allSatisfy { $0.standing == .chosen })
    #expect(finding.obstacle == nil && finding.doubt == nil && finding.unseen.isEmpty)
  }

  @Test func leavesEverythingWithOnlyTheSameName() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Notes.app", "org.example.notes")
    try stage.file("\(library)/Application Support/Notes/data")
    try stage.file("\(library)/Containers/Notes/data")
    try stage.file("\(library)/Preferences/Notes.plist")
    try stage.file("\(library)/Caches/com.other.Notes/data")
    try stage.file("\(library)/Preferences/com.apple.Notes.plist")
    let finding = try await stage.find("Notes")
    #expect(finding.items.map(\.kind) == [.application])
    #expect(finding.sameName == ["\(stage.layout.home)/Library/Application Support/Notes"])
  }

  @Test func namesTheFolderOfTheMakerAndLeavesIt() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Example Writer.app", "org.maker.writer")
    try stage.file("\(library)/Application Support/Example/Writer/data")
    try stage.file("\(library)/Caches/maker/Example Writer/data")
    let finding = try await stage.find("Example Writer")
    #expect(finding.items.count == 1)
    #expect(finding.sameName.count == 2)
  }

  @Test func doesNotTakeALongerWordForTheSame() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Note.app", "org.example.note")
    try stage.file("\(library)/Caches/org.example.notes/data")
    try stage.file("\(library)/Preferences/org.example.note-old.plist")
    try stage.file("\(library)/Preferences/org.example.plist")
    try stage.file("\(library)/Caches/org.example/data")
    #expect(try await stage.find("Note").items.count == 1)
  }

  @Test func onlyOffersWhatMerelyBeginsWithTheIdentifier() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Writer.app", "org.example.writer")
    try stage.file("\(library)/Preferences/org.example.writer.pro.plist")
    try stage.file("\(library)/Preferences/ORG.example.Writer.plist")
    let finding = try await stage.find("Writer")
    #expect(finding.items.dropFirst().map(\.standing) == [.offered, .offered])
  }

  @Test func leavesWhatAnotherApplicationOwnsMoreExactly() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Writer.app", "org.example.writer")
    try stage.bundle("Applications/Writer Pro.app", "org.example.writer.pro")
    try stage.bundle("Applications/Other.app", "org.other")
    try stage.bundle(
      "Applications/Other.app/Contents/PlugIns/Share.appex", "org.example.writer.share")
    try stage.file("\(library)/Preferences/org.example.writer.pro.plist")
    try stage.file("\(library)/Preferences/org.example.writer.pro.helper.plist")
    try stage.file("\(library)/Preferences/org.example.writer.share.plist")
    #expect(try await stage.find("Writer").items.count == 1)
    #expect(try await stage.find("Writer Pro").items.count == 3)
  }

  @Test func keepsEverythingThatACopyStillUses() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Writer.app", "org.example.writer")
    let copy = try stage.bundle("elsewhere/Writer old.app", "org.example.writer")
    try stage.file("\(library)/Preferences/org.example.writer.plist")
    let path = "\(stage.root)/Applications/Writer.app"
    let alone = try await stage.find(path)
    #expect(alone.items.last?.standing == .chosen)
    let shared = try await stage.find(path, elsewhere: [copy])
    #expect(shared.items.last?.standing == .kept(.shared(["Writer old"])))
  }

  @Test func findsTheContainersOfItsParts() async throws {
    let stage = try Stage()
    try stage.bundle(
      "Applications/Writer.app", "org.example.writer", trusted("org.example.writer"))
    let parts = "Applications/Writer.app/Contents"
    try stage.bundle("\(parts)/PlugIns/Share.appex", "org.example.writer.share")
    try stage.bundle(
      "\(parts)/Library/LoginItems/Start.app", "org.example.starter", trusted("org.example.starter")
    )
    try stage.bundle(
      "\(parts)/XPCServices/Update.xpc", "org.updates.installer", trusted("org.updates.installer"))
    try stage.bundle(
      "\(parts)/Library/LoginItems/Else.app", "org.example.else",
      trusted("org.example.else", team: "OTHER12345"))
    for name in [
      "org.example.writer.share", "org.example.starter", "org.updates.installer",
      "org.example.else",
    ] { try stage.file("\(library)/Containers/\(name)/Data/x") }
    let found = try await stage.find("Writer").standings(in: stage)
    #expect(
      found == [
        "Applications/Writer.app": .chosen,
        "\(library)/Containers/org.example.writer.share": .chosen,
        "\(library)/Containers/org.example.starter": .chosen,
      ])
  }

  @Test func keepsAGroupWhileAnotherApplicationUsesIt() async throws {
    let stage = try Stage()
    let groups = ["TEAM123456.org.example.shared", "group.org.example.only"]
    try stage.bundle(
      "Applications/Writer.app", "org.example.writer", trusted("org.example.writer", groups: groups)
    )
    try stage.bundle("Applications/Painter.app", "org.example.painter")
    try stage.bundle(
      "Applications/Painter.app/Contents/PlugIns/Share.appex", "org.example.painter.share",
      trusted("org.example.painter.share", groups: [groups[0]]))
    for group in groups { try stage.file("\(library)/Group Containers/\(group)/data") }
    try stage.file("\(library)/Group Containers/group.org.example.unknown/data")
    let found = try await stage.find("Writer").standings(in: stage)
    #expect(found["\(library)/Group Containers/\(groups[0])"] == .kept(.shared(["Painter"])))
    #expect(found["\(library)/Group Containers/\(groups[1])"] == .chosen)
    #expect(found.count == 3)
  }

  @Test func keepsAGroupWhenAnotherApplicationCannotBeRead() async throws {
    let stage = try Stage()
    try stage.bundle(
      "Applications/Writer.app", "org.example.writer",
      trusted("org.example.writer", groups: ["group.org.example"]))
    stage.signatures.unreadable = [try stage.bundle("Applications/Closed.app", "org.closed.app")]
    try stage.file("\(library)/Group Containers/group.org.example/data")
    let finding = try await stage.find("Writer")
    #expect(finding.items.last?.standing == .kept(.shared(["Closed"])))
  }

  @Test func doesNotBelieveAGroupWithoutASignature() async throws {
    let stage = try Stage()
    try stage.bundle(
      "Applications/Thief.app", "org.thief.app",
      Signature(identifier: "org.thief.app", groups: ["group.org.victim", "group.com.apple.notes"]))
    try stage.file("\(library)/Group Containers/group.org.victim/data")
    try stage.file("\(library)/Group Containers/group.com.apple.notes/data")
    let found = try await stage.find("Thief").standings(in: stage)
    #expect(found["\(library)/Group Containers/group.org.victim"] == .offered)
    #expect(found["\(library)/Group Containers/group.com.apple.notes"] == .kept(.ofApple))
  }

  @Test func doesNotBelieveAnApplicationThatSaysItIsOfApple() async throws {
    let stage = try Stage()
    try stage.bundle(
      "Applications/Mail 2.app", "com.apple.mail", trusted("com.apple.mail", team: "THIEF12345"))
    try stage.file("\(library)/Containers/com.apple.mail/Data/x")
    let finding = try await stage.find("Mail 2")
    #expect(finding.items.map(\.kind) == [.application])
    #expect(finding.application.doubt?.contains("Apple") == true)
  }

  @Test func doesNotBelieveAnIdentifierThatTheSignatureDenies() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Thief.app", "org.victim.app", trusted("org.thief.app"))
    try stage.file("\(library)/Containers/org.victim.app/Data/x")
    #expect(try await stage.find("Thief").items.count == 1)
  }

  @Test(arguments: [
    "../../Documents", "Documents", "", ".", "..", "org..example", "org.example.", "org/example.a",
    "org.example.\u{202e}a", "org.exämple.a", "org.example.a\n",
  ])
  func usesNoIdentifierThatIsNone(_ text: String) async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Odd.app", text)
    try stage.file("home/Documents/letter")
    let finding = try await stage.find("Odd")
    #expect(finding.items.map(\.kind) == [.application])
    #expect(finding.application.identifier == nil && finding.application.doubt != nil)
  }

  @Test func keepsTheDataOfWhatSyncs() async throws {
    let stage = try Stage()
    try stage.bundle(
      "Applications/Writer.app", "org.example.writer",
      trusted("org.example.writer", groups: ["group.org.example.writer"], syncs: true))
    try stage.file("\(library)/Mobile Documents/iCloud~org~example~writer/Documents/letter")
    try stage.file("\(library)/Containers/org.example.writer/Data/x")
    try stage.file("\(library)/Group Containers/group.org.example.writer/x")
    try stage.file("\(library)/Application Support/org.example.writer/x")
    try stage.file("\(library)/Caches/org.example.writer/x")
    let found = try await stage.find("Writer").standings(in: stage)
    #expect(
      found == [
        "Applications/Writer.app": .chosen,
        "\(library)/Containers/org.example.writer": .kept(.syncs),
        "\(library)/Group Containers/group.org.example.writer": .kept(.syncs),
        "\(library)/Application Support/org.example.writer": .kept(.syncs),
        "\(library)/Caches/org.example.writer": .chosen,
      ])
  }

  @Test func readsWhoseContainerANumberIs() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Writer.app", "org.example.writer")
    let folder = "\(library)/Containers"
    let numbers = ["0A1B2C3D-0000-1111-2222-333344445555", "0A1B2C3D-0000-1111-2222-333344446666"]
    for (number, identifier) in zip(numbers, ["org.example.writer", "org.other.app"]) {
      try stage.list(
        "\(folder)/\(number)/.com.apple.containermanagerd.metadata.plist",
        ["MCMMetadataIdentifier": identifier])
    }
    let inventory = await stage.inventory()
    let finding = try await stage.find("Writer")
    #expect(finding.items.dropFirst().map(\.path) == ["\(stage.root)/\(folder)/\(numbers[0])"])
    let blind = Finder(
      layout: stage.layout, inventory: inventory, itself: "x", readsContainers: false
    ).find(finding.application)
    #expect(blind.items.count == 1 && blind.unseen.count == 2)
  }

  @Test func onlyOffersAContainerWithDocuments() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Writer.app", "org.example.writer")
    try stage.file("\(library)/Containers/org.example.writer/Data/Documents/.DS_Store")
    #expect(try await stage.find("Writer").items.last?.standing == .chosen)
    try stage.file("\(library)/Containers/org.example.writer/Data/Documents/novel")
    let item = try #require(try await stage.find("Writer").items.last)
    #expect(item.standing == .offered && item.hasDocuments)
  }

  @Test func followsNoLink() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Writer.app", "org.example.writer")
    try stage.file("home/Documents/org.example.writer/letter")
    let documents = "\(stage.root)/home/Documents"
    try stage.link("\(library)/Caches", to: documents)
    try stage.link("\(library)/Containers/org.example.writer", to: documents)
    let finding = try await stage.find("Writer")
    #expect(finding.unseen.map(\.path) == ["\(stage.root)/\(library)/Caches"])
    #expect(finding.unseen.allSatisfy { $0.isLink })
    #expect(
      finding.standings(in: stage) == [
        "Applications/Writer.app": .chosen,
        "\(library)/Containers/org.example.writer": .kept(.link),
      ])
  }

  @Test func keepsAGroupNextToABrokenApplication() async throws {
    let stage = try Stage()
    try stage.bundle(
      "Applications/Writer.app", "org.example.writer",
      trusted("org.example.writer", groups: ["group.org.example"]))
    try stage.file("Applications/Broken.app/Contents/Info.plist", "not a list")
    try stage.file("Applications/https+example.app/data")
    try stage.file("\(library)/Group Containers/group.org.example/data")
    let finding = try await stage.find("Writer")
    #expect(finding.items.last?.standing == .kept(.shared(["Broken.app"])))
    #expect(finding.unseen.map(\.path) == ["\(stage.root)/Applications/Broken.app"])
  }

  @Test func leavesAnApplicationThatIsALinkAndCountsWhatItLeadsTo() async throws {
    let stage = try Stage()
    let real = try stage.bundle("elsewhere/Writer.app", "org.example.writer")
    try stage.link("Applications/Writer.app", to: real)
    try stage.bundle("Applications/Copy.app", "org.example.writer")
    try stage.file("\(library)/Preferences/org.example.writer.plist")
    let finding = try await stage.find("Copy")
    #expect(finding.items.last?.standing == .kept(.shared(["Writer"])))
    #expect(try await stage.find(real).obstacle == .notInFolder)
  }

  @Test func findsJobsByWhatTheyStart() async throws {
    let stage = try Stage()
    let path = try stage.bundle("Applications/Writer.app", "org.example.writer")
    let other = try stage.bundle("Applications/Other.app", "org.other.app")
    let agents = "\(library)/LaunchAgents"
    try stage.list(
      "\(agents)/anything.plist",
      ["Label": "anything", "ProgramArguments": ["\(path)/Contents/MacOS/program", "-x"]])
    try stage.list("\(agents)/label.plist", ["Label": "org.example.writer", "Program": "/bin/ls"])
    try stage.list(
      "\(agents)/other.plist",
      ["Label": "org.example.writer.x", "Program": "\(other)/Contents/MacOS/program"])
    try stage.list(
      "\(agents)/up.plist",
      ["Label": "up", "Program": "\(path)/../Other.app/Contents/MacOS/program"])
    try stage.list(
      "\(agents)/argument.plist",
      ["Label": "argument", "ProgramArguments": ["/usr/bin/open", "\(path)/Contents"]])
    try stage.file("\(agents)/broken.plist", "not a list")
    let found = try await stage.find("Writer").standings(in: stage)
    #expect(
      found == [
        "Applications/Writer.app": .chosen, "\(agents)/anything.plist": .chosen,
        "\(agents)/label.plist": .chosen,
      ])
  }

  @Test func saysWhatNeedsAnAdministrator() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Writer.app", "org.example.writer")
    try stage.file("Library/Application Support/org.example.writer/x")
    try stage.file("Library/PrivilegedHelperTools/org.example.writer")
    let closed = "\(stage.root)/Library/PrivilegedHelperTools"
    #expect(unsafe chmod(closed, 0o500) == 0)
    defer { unsafe chmod(closed, 0o700) }
    let finding = try await stage.find("Writer")
    #expect(finding.items.allSatisfy { $0.standing == .chosen })
    #expect(finding.items.map(\.needsAdministrator) == [false, false, true])
  }

  @Test func leavesContainersWithoutFullAccess() async throws {
    let stage = try Stage()
    try stage.bundle(
      "Applications/Writer.app", "org.example.writer",
      trusted("org.example.writer", groups: ["group.org.example"]))
    try stage.file("\(library)/Containers/org.example.writer/Data/x")
    try stage.file("\(library)/Group Containers/group.org.example/x")
    let inventory = await stage.inventory()
    let blind = Finder(
      layout: stage.layout, inventory: inventory, itself: "x", readsContainers: false)
    let finding = blind.find(inventory.applications[0])
    #expect(finding.items.map(\.standing) == [.chosen, .kept(.access), .kept(.access)])
  }

  @Test func takesTheReceiptOfHomebrewAlong() async throws {
    let stage = try Stage()
    let path = try stage.bundle("Applications/Writer.app", "org.example.writer")
    try stage.link("Caskroom/writer/1.0/Writer.app", to: path)
    try stage.file("Caskroom/writer/.metadata/INSTALL_RECEIPT.json", "{}")
    var finding = try await stage.find("Writer")
    #expect(finding.application.source == .homebrew)
    #expect(finding.standings(in: stage)["Caskroom/writer"] == .chosen)
    let second = try stage.bundle("Applications/Reader.app", "org.example.reader")
    try stage.link("Caskroom/writer/1.0/Reader.app", to: second)
    finding = try await stage.find("Writer")
    #expect(finding.standings(in: stage)["Caskroom/writer"] == .kept(.shared(["Reader"])))
  }

  @Test func refusesWhatMayNotGo() async throws {
    let stage = try Stage()
    try stage.bundle("System/Applications/Stocks.app", "com.apple.stocks")
    try stage.bundle("Applications/goneclean.app", "io.github.umpty.goneclean")
    try stage.bundle("Applications/Net.app", "org.net.app")
    try stage.bundle(
      "Applications/Net.app/Contents/Library/SystemExtensions/x.systemextension", "org.net.app.x")
    #expect(try await stage.find("Stocks").obstacle == .ofMacOS)
    #expect(try await stage.find("goneclean").obstacle == .itself)
    #expect(try await stage.find("Net").obstacle == .systemExtension)
  }

  @Test func saysWhatItCouldNotRead() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Writer.app", "org.example.writer")
    try stage.file("\(library)/Caches/org.example.writer/x")
    let closed = "\(stage.root)/\(library)/Caches"
    #expect(unsafe chmod(closed, 0) == 0)
    defer { unsafe chmod(closed, 0o700) }
    let finding = try await stage.find("Writer")
    #expect(finding.unseen.map(\.path) == [closed])
    #expect(finding.unseen.allSatisfy { $0.isRefused })
  }

  @Test func changesNothing() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Writer.app", "org.example.writer")
    try stage.file("\(library)/Caches/org.example.writer/x")
    let before = try stage.snapshot()
    let finding = try await stage.find("Writer")
    _ = Report(finding, hasFullAccess: true)
    #expect(try stage.snapshot() == before)
  }

  @Test func findsAnApplicationOnlyByItsWholeName() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Writer.app", "org.example.writer")
    try stage.bundle("Applications/Tools/Writer.app", "org.other.writer")
    let inventory = await stage.inventory()
    #expect(inventory.search("Write") == .none)
    #expect(
      inventory.search("ORG.other.writer") == .found(0)
        || inventory.search("ORG.other.writer") == .found(1))
    guard case .several(let paths) = inventory.search("writer.app") else {
      Issue.record("found one of two")
      return
    }
    #expect(paths.count == 2)
  }
}

extension Finding {
  fileprivate var doubt: String? { application.doubt }
}
