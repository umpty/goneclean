import AppKit
import GonecleanCore
import GonecleanFiles
import GonecleanInterface
import Testing

/// Draws the window without showing it. With GONECLEAN_PICTURES set, the pictures are written into that folder.
@Suite(.serialized)
struct ViewTests {
  private static let looks: [(NSAppearance.Name, String)] = [(.aqua, "light"), (.darkAqua, "dark")]

  private func settle(_ window: NSWindow) {
    window.layoutIfNeeded()
    // SwiftUI follows in the next turns of the run loop.
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
  }

  private func draw(_ main: MainWindow, _ name: String, size: CGSize? = nil) throws {
    let window = main.window
    if let size { window.setContentSize(size) }
    for (look, suffix) in Self.looks {
      window.appearance = NSAppearance(named: look)
      settle(window)
      let content = try #require(window.contentView)
      // SAFETY: AppKit keeps the frame of the window for as long as its content is in it.
      let view = unsafe content.superview ?? content
      let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      window.effectiveAppearance.performAsCurrentDrawingAppearance {
        if let context = NSGraphicsContext(bitmapImageRep: picture) {
          NSGraphicsContext.saveGraphicsState()
          NSGraphicsContext.current = context
          NSColor.windowBackgroundColor.setFill()
          view.bounds.fill()
          NSGraphicsContext.restoreGraphicsState()
        }
        view.cacheDisplay(in: view.bounds, to: picture)
      }
      if let folder = ProcessInfo.processInfo.environment["GONECLEAN_PICTURES"] {
        try picture.representation(using: .png, properties: [:])?.write(
          to: URL(filePath: folder).appending(path: "\(name)-\(suffix).png"))
      }
      #expect(!window.isVisible)
    }
  }

  private func filled() -> FakeDesk {
    let desk = FakeDesk()
    desk.applications = [
      application("Draftboard", "org.example.draftboard", source: .homebrew),
      application("Ledger", "org.example.ledger", source: .store),
      application("Never Opened", "org.example.never"),
      application("Photo Sorter With a Very Long Name That Does Not Fit", "org.example.sorter"),
      application("Tunnel", nil),
    ]
    let writer = desk.applications[0]
    let library = "\(desk.home)/Library"
    desk.sizes[writer.path] = Measure(bytes: 412_300_000)
    desk.sizes["\(library)/Containers/org.example.draftboard"] = Measure(
      bytes: 1_204_000_000, unread: 2)
    desk.findings[writer.path] = Finding(
      application: writer,
      items: [
        item(writer.path, .application),
        item("\(library)/Containers/org.example.draftboard", .container),
        item("\(library)/Caches/org.example.draftboard", .cache),
        item("\(library)/Preferences/org.example.draftboard.plist", .settings),
        item("\(library)/LaunchAgents/org.example.draftboard.sync.plist", .agent),
        item("/opt/homebrew/Caskroom/draftboard", .receipt),
        item("\(library)/Preferences/org.example.draftboard.beta.plist", .settings, .offered),
        item(
          "\(library)/Group Containers/TEAM123456.org.example.shared", .sharedContainer,
          .kept(.shared(["Ledger"]))),
        Item(
          path: "/Library/LaunchDaemons/org.example.draftboard.plist", kind: .daemon,
          identity: identity, standing: .chosen, evidence: "x", needsAdministrator: true),
      ],
      sameName: ["\(library)/Application Support/Draftboard"],
      unseen: [FileProblem(path: "\(library)/Cookies", code: EPERM)], obstacle: nil)
    return desk
  }

  private func opened(_ desk: FakeDesk, _ name: String?) async throws -> MainWindow {
    let main = MainWindow(model: Model(desk: desk))
    await main.model.refresh()
    if let name {
      main.model.selection = "/Applications/\(name).app"
      try await wait { main.model.choice?.size != nil }
    }
    return main
  }

  private func wait(for isDone: () -> Bool) async throws {
    let end = Date(timeIntervalSinceNow: 60)
    while !isDone(), Date.now < end { try await Task.sleep(for: .milliseconds(10)) }
    #expect(isDone())
  }

  @Test func drawsAnApplication() async throws {
    let main = try await opened(filled(), "Draftboard")
    try draw(main, "application")
    try draw(main, "application-small", size: CGSize(width: 780, height: 480))
  }

  @Test func drawsTheOtherStates() async throws {
    let first = MainWindow(model: Model(desk: filled()))
    try draw(first, "loading")
    try draw(try await opened(FakeDesk(), nil), "empty")
    let desk = filled()
    desk.access = false
    let main = try await opened(desk, "Tunnel")
    try draw(main, "doubt")
    main.model.search = "zzz"
    main.model.selection = nil
    try draw(main, "no-results")
    main.model.search = ""
    main.model.selection = "/Applications/Draftboard.app"
    try await wait { main.model.choice?.size != nil }
    try draw(main, "no-access")
    desk.refusal = .running(["Draftboard"])
    await main.model.remove()
    try draw(main, "running")
  }

  @Test func drawsWhatIsLeftBehind() async throws {
    let desk = filled()
    let library = "\(desk.home)/Library"
    desk.left = try [
      "org.gone.painter", "org.example.old", "com.long.maker.of.a.program.with.no.end",
    ].map {
      Leftover(
        identifier: try #require(Identifier($0)),
        items: [
          item("\(library)/Preferences/\($0).plist", .settings, .offered),
          item("\(library)/Caches/\($0)", .cache, .offered),
          item("\(library)/Containers/\($0)", .container, .kept(.syncs)),
        ], ofSameMaker: $0 == "org.example.old" ? ["Draftboard", "Ledger"] : [])
    }
    let main = try await opened(desk, nil)
    main.model.page = .leftovers
    main.model.chosenLeftover = "org.example.old"
    try await wait { main.model.choice?.size != nil }
    try draw(main, "leftovers")
  }

  @Test func drawsAnApplicationOfMacOS() async throws {
    let desk = filled()
    desk.applications.append(application("Chess", "com.apple.Chess", source: .macOS))
    desk.shelf.widgets = [try #require(Identifier("com.apple.Chess.widget")): true]
    let main = try await opened(desk, nil)
    main.model.page = .builtIn
    main.model.chosenBuiltIn = "/Applications/Chess.app"
    try await wait { main.model.presence != nil }
    try draw(main, "macos")
    await main.model.setHidden(true)
    try draw(main, "macos-hidden")
  }

  @Test func drawsWhatWasRemoved() async throws {
    let desk = filled()
    let main = try await opened(desk, "Draftboard")
    await main.model.remove()
    try draw(main, "removed")
    desk.refusal = .occupied(["/Applications/Draftboard.app"])
    await main.model.putBack()
    try draw(main, "occupied")
  }
}
