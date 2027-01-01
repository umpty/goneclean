import Foundation
import GonecleanCore
import Synchronization
import Testing

private final class Settings: ShelfSettings {
  struct State {
    var names: [String]
    var widgets: [String: Bool]
    var isStuck = false
    /// How long the Dock takes to show what it was told.
    var delay = 0.0
    var coming: (names: [String], at: Date)?
  }
  let state: Mutex<State>

  init(_ names: [String], widgets: [String: Bool] = [:]) {
    state = Mutex(State(names: names, widgets: widgets))
  }

  var names: [String] {
    state.withLock {
      if let coming = $0.coming, coming.at <= Date() { ($0.names, $0.coming) = (coming.names, nil) }
      return $0.names
    }
  }

  func dock() -> Data? {
    let tiles = names.map { ["tile-data": ["bundle-identifier": $0], "GUID": 7] as [String: Any] }
    return try? PropertyListSerialization.data(fromPropertyList: tiles, format: .xml, options: 0)
  }
  func setDock(_ tiles: Data) -> Bool {
    let list =
      unsafe (try? PropertyListSerialization.propertyList(from: tiles, format: nil))
      as? [[String: Any]] ?? []
    let names = list.compactMap {
      ($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String
    }
    state.withLock {
      if $0.isStuck { return }
      if $0.delay > 0 { $0.coming = (names, Date() + $0.delay) } else { $0.names = names }
    }
    return true
  }
  func isOn(widget: Identifier) -> Bool? { state.withLock { $0.widgets[widget.text] } }
  func set(widget: Identifier, isOn: Bool) -> Bool {
    state.withLock { $0.widgets[widget.text] = isOn }
    return true
  }
}

struct ShelfTests {
  private func chess() async throws -> (Stage, Application) {
    let stage = try Stage()
    let path = "System/Applications/Chess.app"
    try stage.bundle(path, "com.apple.Chess")
    try stage.list(
      "\(path)/Contents/PlugIns/W.appex/Contents/Info.plist",
      [
        "CFBundleIdentifier": "com.apple.Chess.widget",
        "NSExtension": ["NSExtensionPointIdentifier": "com.apple.widgetkit-extension"],
      ])
    try stage.bundle("\(path)/Contents/PlugIns/S.appex", "com.apple.Chess.share")
    return (stage, try await stage.find("Chess").application)
  }

  @Test func hidesAndBringsBackAtTheSamePlace() async throws {
    let (stage, chess) = try await chess()
    let settings = Settings(
      ["a.b", "com.apple.Chess", "c.d"], widgets: ["com.apple.Chess.widget": true])
    let shelf = Shelf(layout: stage.layout, settings: settings)
    #expect(!shelf.presence(of: chess).isHidden)
    #expect(try shelf.hide(chess).isHidden)
    #expect(settings.names == ["a.b", "c.d"])
    #expect(shelf.presence(of: chess).canComeBack)
    #expect(try shelf.hide(chess).isHidden)
    let back = try Shelf(layout: stage.layout, settings: settings).show(chess)
    #expect(settings.names == ["a.b", "com.apple.Chess", "c.d"])
    #expect(back.widgets.values.allSatisfy { $0 } && back.widgets.count == 1)
  }

  @Test func bringsBackOnlyWhatItTookAway() async throws {
    let (stage, chess) = try await chess()
    let settings = Settings(["a.b"], widgets: ["com.apple.Chess.widget": false])
    let shelf = Shelf(layout: stage.layout, settings: settings)
    #expect(try !shelf.hide(chess).canComeBack)
    #expect(try shelf.show(chess).isHidden)
    #expect(settings.names == ["a.b"])
  }

  @Test func saysWhenMacOSDidNotTakeIt() async throws {
    let (stage, chess) = try await chess()
    let settings = Settings(["com.apple.Chess"])
    settings.state.withLock { $0.isStuck = true }
    #expect(throws: Shelf.Problem.refused("the Dock")) {
      try Shelf(layout: stage.layout, settings: settings).hide(chess)
    }
  }

  @Test func waitsForADockThatTakesSecondsToShowTheChange() async throws {
    let (stage, chess) = try await chess()
    let settings = Settings(["a.b", "com.apple.Chess"])
    settings.state.withLock { $0.delay = 4.5 }
    let shelf = Shelf(layout: stage.layout, settings: settings)
    #expect(try !shelf.hide(chess).isInDock)
    #expect(try shelf.show(chess).isInDock)
    #expect(settings.names == ["a.b", "com.apple.Chess"])
  }

  @Test func hidesNothingThatCanBeRemoved() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Writer.app", "org.example.writer")
    let writer = try await stage.find("Writer").application
    #expect(throws: Shelf.Problem.notOfMacOS("Writer")) {
      try Shelf(layout: stage.layout, settings: Settings([])).hide(writer)
    }
  }

  @Test func bringsSeveralBackInTheOrderTheyHad() async throws {
    let stage = try Stage()
    for name in ["Notes", "Calendar", "Maps"] {
      try stage.bundle("System/Applications/\(name).app", "com.apple.\(name)")
    }
    var found: [Application] = []
    for name in ["Notes", "Calendar", "Maps"] {
      found.append(try await stage.find(name).application)
    }
    let settings = Settings([
      "com.apple.Notes", "x.y", "com.apple.Calendar", "com.apple.Maps", "z.z",
    ])
    let shelf = Shelf(layout: stage.layout, settings: settings)
    for application in found { _ = try shelf.hide(application) }
    #expect(settings.names == ["x.y", "z.z"])
    for application in found { _ = try shelf.show(application) }
    #expect(
      settings.names == ["com.apple.Notes", "x.y", "com.apple.Calendar", "com.apple.Maps", "z.z"])
    for application in found { _ = try shelf.hide(application) }
    for application in found.reversed() { _ = try shelf.show(application) }
    #expect(
      settings.names == ["com.apple.Notes", "x.y", "com.apple.Calendar", "com.apple.Maps", "z.z"])
  }
}
