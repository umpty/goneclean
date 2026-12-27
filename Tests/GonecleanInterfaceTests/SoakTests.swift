import AppKit
import GonecleanCore
import GonecleanInterface
import GonecleanSystem
import Testing

/// `GONECLEAN_SOAK` is the number of minutes. The window is used all the time on a Mac in a folder, and never shown.
struct SoakTests {
  private nonisolated static let minutes = Double(
    ProcessInfo.processInfo.environment["GONECLEAN_SOAK"] ?? "")

  private func write(_ path: String, _ data: Data) throws {
    let file = URL(filePath: path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: file)
  }

  @Test(.enabled(if: minutes != nil))
  func memoryStaysFlatWithEverythingGoingOn() async throws {
    let minutes = try #require(Self.minutes)
    let place = FileManager.default.temporaryDirectory.appending(path: "goneclean-\(UUID())")
    let path = place.path(percentEncoded: false)
    let root = path.hasPrefix("/var/") ? "/private\(path)" : path
    defer { try? FileManager.default.removeItem(atPath: root) }
    for number in 0..<150 {
      let identifier = "org.example.program\(number)"
      let list = try PropertyListSerialization.data(
        fromPropertyList: ["CFBundleIdentifier": identifier], format: .xml, options: 0)
      try write("\(root)/Applications/Program \(number).app/Contents/Info.plist", list)
      for folder in ["Caches", "Application Support", "Logs"] {
        try write("\(root)/home/Library/\(folder)/\(identifier)/file", Data(count: 10_000))
        try write("\(root)/home/Library/\(folder)/org.gone.program\(number)/file", Data(count: 10))
      }
    }
    let model = Model(desk: SystemDesk(layout: .below(root), itself: "x"))
    let main = MainWindow(model: model)
    await model.refresh()
    let start = Date.now
    var nextReport = start
    var (early, last): (UInt64, UInt64) = (0, 0)
    var turns = 0
    while Date.now < start.addingTimeInterval(minutes * 60) {
      let rows = try #require(model.rows)
      model.page = .applications
      model.selection = rows[turns % rows.count].id
      while model.choice?.size == nil { try await Task.sleep(for: .milliseconds(20)) }
      draw(main)
      await model.remove()
      try #require(model.problem == nil && model.canPutBack)
      draw(main)
      await model.putBack()
      try #require(model.problem == nil && model.gone.isEmpty)
      model.page = .leftovers
      model.chosenLeftover = model.leftovers?[turns % 100].id
      draw(main)
      turns += 1
      guard Date.now >= nextReport else { continue }
      last = Usage.bytes
      if early == 0, Date.now > start.addingTimeInterval(minutes * 12) { early = last }
      print(
        "soak \(Int(Date.now.timeIntervalSince(start))) s, \(turns) removals, \(last / 1_000_000) MB, \(Usage.seconds) s of processor time"
      )
      nextReport = nextReport.addingTimeInterval(minutes * 6)
    }
    #expect(last < early + early / 5)
  }

  private func draw(_ main: MainWindow) {
    autoreleasepool {
      main.window.contentView?.layoutSubtreeIfNeeded()
      main.window.contentView?.displayIfNeeded()
    }
    #expect(!main.window.isVisible)
  }
}
