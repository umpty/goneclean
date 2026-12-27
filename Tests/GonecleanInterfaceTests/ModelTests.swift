import Foundation
import GonecleanCore
import GonecleanFiles
import GonecleanInterface
import Testing

struct ModelTests {
  private func opened(_ desk: FakeDesk) async throws -> Model {
    let model = Model(desk: desk)
    await model.refresh()
    model.selection = desk.applications.first?.path
    let end = Date(timeIntervalSinceNow: 60)
    while model.choice?.size == nil, Date.now < end { try await Task.sleep(for: .milliseconds(5)) }
    return model
  }

  private func desk() -> FakeDesk {
    let desk = FakeDesk()
    let writer = application("Writer", "org.example.writer")
    desk.applications = [writer, application("Reader", "org.example.reader")]
    desk.findings[writer.path] = Finding(
      application: writer,
      items: [
        item(writer.path, .application), item("/c", .cache), item("/o", .settings, .offered),
        item("/k", .container, .kept(.syncs)),
      ], sameName: [], unseen: [], obstacle: nil)
    return desk
  }

  @Test func removesOnlyWhatIsChosen() async throws {
    let desk = desk()
    let model = try await opened(desk)
    let items = try #require(model.finding?.items)
    #expect(items.map(model.isChosen) == [true, true, false, false])
    model.choose(items[1], false)
    model.choose(items[2], true)
    model.choose(items[3], true)
    await model.remove()
    #expect(desk.asked == [["/Applications/Writer.app", "/o"]])
    #expect(model.page == .removed && model.removal?.removal.name == "Writer")
    #expect(model.rows?.map(\.application.name) == ["Reader"])
    #expect(model.canPutBack)
    await model.putBack()
    #expect(model.page == .applications && model.selection == "/Applications/Writer.app")
    #expect(model.gone.isEmpty)
  }

  @Test func leavesAPersonOnThePageThatHeWentTo() async throws {
    let desk = desk()
    let model = try await opened(desk)
    desk.reading = { model.page = .builtIn }
    await model.remove()
    #expect(model.page == .builtIn && model.chosenRemoval != nil)
    desk.reading = nil
    model.page = .removed
    desk.reading = { model.page = .leftovers }
    await model.putBack()
    #expect(model.page == .leftovers && model.problem == nil)
  }

  @Test func saysWhyNothingWasRemoved() async throws {
    let desk = desk()
    let model = try await opened(desk)
    desk.refusal = .running(["Writer"])
    await model.remove()
    #expect(model.problem == "Writer still runs, quit it first")
    #expect(model.canQuit && model.page == .applications && !model.isBusy)
    desk.quits = false
    await model.quit()
    #expect(model.problem == "Writer did not quit" && model.canQuit)
    desk.quits = true
    await model.quit()
    #expect(model.problem == nil && !model.canQuit)
  }

  @Test func removesNothingWhenThatIsNotPossible() async throws {
    let desk = desk()
    let writer = desk.applications[0]
    desk.findings[writer.path] = Finding(
      application: writer, items: [item(writer.path, .application)], sameName: [], unseen: [],
      obstacle: .systemExtension)
    let model = try await opened(desk)
    #expect(!model.canRemove)
    await model.remove()
    #expect(desk.asked.isEmpty)
  }

  @Test func searchesAndSorts() async throws {
    let desk = desk()
    desk.applications.append(application("Never", "org.other.never"))
    desk.sizes["/Applications/Reader.app"] = Measure(bytes: 9_000_000)
    let model = try await opened(desk)
    let end = Date(timeIntervalSinceNow: 60)
    while model.rows?.contains(where: { $0.size == nil }) == true, Date.now < end {
      try await Task.sleep(for: .milliseconds(5))
    }
    model.order = .size
    #expect(model.shown.first?.application.name == "Reader")
    model.order = .used
    #expect(model.shown.first?.application.name == "Never")
    model.search = "EXAMPLE.wri"
    #expect(model.shown.map(\.application.name) == ["Writer"])
  }

  @Test func removesWhatIsLeftBehind() async throws {
    let desk = desk()
    let identifier = try #require(Identifier("org.gone.app"))
    desk.left = [
      Leftover(
        identifier: identifier,
        items: [
          item("/a", .cache, .offered), item("/b", .settings, .offered),
          item("/k", .container, .kept(.syncs)),
        ], ofSameMaker: [])
    ]
    let model = try await opened(desk)
    model.page = .leftovers
    #expect(!model.canRemove)
    model.chosenLeftover = "org.gone.app"
    let items = try #require(model.leftover?.items)
    #expect(items.map(model.isChosen) == [true, true, false])
    model.choose(items[1], false)
    await model.remove()
    #expect(desk.asked == [["/a"]])
    #expect(model.page == .removed && model.leftovers?.isEmpty == true)
  }

  @Test func doesNotLookIntoContainersWithoutAccess() async throws {
    let desk = desk()
    desk.access = false
    let model = try await opened(desk)
    let end = Date(timeIntervalSinceNow: 60)
    while model.rows?.contains(where: { $0.size == nil }) == true, Date.now < end {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(desk.measured.contains("/c") && !desk.measured.contains("/k"))
    #expect(model.choice?.sizes["/k"] == Measure(unread: 1))
  }

  @Test func hidesAnApplicationOfMacOS() async throws {
    let desk = desk()
    desk.applications.append(application("Chess", "com.apple.Chess", source: .macOS))
    let model = try await opened(desk)
    #expect(model.rows?.contains { $0.application.name == "Chess" } == false)
    model.page = .builtIn
    model.chosenBuiltIn = "/Applications/Chess.app"
    desk.refusal = .noAdministrator
    await model.setHidden(true)
    #expect(model.problem != nil && model.presence?.isHidden == false && !model.isBusy)
    #expect(!model.canRemove)
    desk.refusal = nil
    await model.setHidden(true)
    #expect(model.problem == nil && model.presence?.isHidden == true)
    await model.setHidden(false)
    #expect(model.presence?.isInDock == true)
  }
}
