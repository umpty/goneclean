import Foundation
import Testing

private final class Anchor {}

struct Answer {
  let status: Int32
  let output: String
  let diagnostics: String
}

/// Runs the real program on a made up Mac in a folder.
func goneclean(_ arguments: String..., root: String, into output: FileHandle? = nil) throws
  -> Answer
{
  let bundle = Bundle(for: Anchor.self).bundleURL
  let products = bundle.pathExtension == "xctest" ? bundle.deletingLastPathComponent() : bundle
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: directory) }
  let outputFile = directory.appending(path: "output")
  let diagnosticsFile = directory.appending(path: "diagnostics")
  try Data().write(to: outputFile)
  try Data().write(to: diagnosticsFile)
  let process = Process()
  process.executableURL = products.appending(path: "goneclean")
  process.arguments = arguments
  process.environment = ProcessInfo.processInfo.environment.merging(["GONECLEAN_ROOT": root]) { $1 }
  process.standardInput = FileHandle.nullDevice
  process.standardOutput = try output ?? FileHandle(forWritingTo: outputFile)
  process.standardError = try FileHandle(forWritingTo: diagnosticsFile)
  try process.run()
  process.waitUntilExit()
  return Answer(
    status: process.terminationStatus,
    output: try String(contentsOf: outputFile, encoding: .utf8),
    diagnostics: try String(contentsOf: diagnosticsFile, encoding: .utf8))
}

/// A folder with one application, removed at the end.
final class Root {
  let path: String

  init() throws {
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "goneclean-\(UUID().uuidString)")
    path = folder.path(percentEncoded: false)
    try add("Applications/Writer.app", "org.example.writer")
    try write("home/Library/Caches/org.example.writer/data", "cache")
    try write("home/Library/Preferences/org.example.writer.pro.plist", "settings")
    try write("home/Library/Application Support/Writer/data", "same name")
    try write("home/Documents/org.example.writer/letter", "mine")
  }

  deinit { try? FileManager.default.removeItem(atPath: path) }

  func write(_ place: String, _ text: String) throws {
    let file = URL(filePath: path).appending(path: place)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
  }

  func add(_ place: String, _ identifier: String) throws {
    let facts = ["CFBundleIdentifier": identifier, "CFBundleShortVersionString": "1.0"]
    let data = try PropertyListSerialization.data(fromPropertyList: facts, format: .xml, options: 0)
    try write("\(place)/Contents/Info.plist", String(decoding: data, as: UTF8.self))
  }
}

struct CommandTests {
  @Test func showsWhatBelongsToAnApplication() throws {
    let root = try Root()
    let answer = try goneclean("show", "Writer", root: root.path)
    #expect(answer.status == 0)
    #expect(answer.output.contains("~/Library/Caches/org.example.writer"))
    #expect(answer.output.contains("May belong to it"))
    #expect(
      answer.output.contains(
        "Has only the same name, stays:\n  ~/Library/Application Support/Writer"))
    #expect(!answer.output.contains("Documents"))
    #expect(answer.diagnostics.contains("not this Mac"))
  }

  @Test func writesJSON() throws {
    let root = try Root()
    let answer = try goneclean("show", "Writer", "--json", root: root.path)
    let object = try #require(
      try JSONSerialization.jsonObject(with: Data(answer.output.utf8)) as? [String: Any])
    let items = try #require(object["items"] as? [[String: Any]])
    #expect(items.map { $0["standing"] as? String } == ["chosen", "offered", "chosen"])
    #expect(object["identifier"] as? String == "org.example.writer")
  }

  @Test func listsApplications() throws {
    let root = try Root()
    try root.add("Applications/Folder/Big.app", "org.example.big")
    try root.write(
      "home/Library/Caches/org.example.big/data", String(repeating: "x", count: 500_000))
    try root.add("System/Applications/Chess.app", "com.apple.Chess")
    let answer = try goneclean("list", "--sort", "size", root: root.path)
    #expect(answer.status == 0)
    let lines = answer.output.split(separator: "\n")
    #expect(lines.count == 2 && lines[0].hasPrefix("Big") && lines[0].contains("Other"))
    #expect(
      try goneclean("list", "--macos", "--sort", "used", root: root.path).output.contains("Chess"))
    let json = try goneclean("list", "--json", root: root.path).output.split(separator: "\n")
    #expect(json.count == 2 && json.allSatisfy { $0.hasPrefix("{") })
  }

  @Test func failsForWhatIsNotThere() throws {
    let root = try Root()
    let answer = try goneclean("show", "Wri\u{1b}ter", root: root.path)
    #expect(answer.status == 1 && answer.output.isEmpty)
    #expect(answer.diagnostics.contains("no application is called Wri\\u{1b}ter"))
    try root.add("Applications/Folder/Writer.app", "org.other.writer")
    let double = try goneclean("show", "Writer", root: root.path)
    #expect(double.status == 1 && double.diagnostics.contains("Folder/Writer.app"))
    #expect(try goneclean("list", root: "/does/not/exist").status == 1)
    #expect(try goneclean("list", root: "relative").status == 1)
  }

  @Test func answersHelpVersionAndMistakes() throws {
    let root = try Root()
    let version = try goneclean("--version", root: root.path)
    #expect(version.output.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?\n/) != nil)
    let help = try goneclean("--help", root: root.path)
    #expect(
      help.status == 0 && help.output.contains("Exit codes: 0 success, 1 failure, 2 wrong usage."))
    for word in ["--unknown", "unknown"] {
      let answer = try goneclean(word, root: root.path)
      #expect(answer.status == 2 && answer.output.isEmpty && !answer.diagnostics.isEmpty)
    }
    #expect(try goneclean("show", root: root.path).status == 2)
    #expect(try goneclean("list", "--sort", "colour", root: root.path).status == 2)
  }

  @Test func failsWhenOutputCannotBeWritten() throws {
    let root = try Root()
    let answer = try goneclean(
      "list", root: root.path, into: FileHandle(forReadingFrom: URL(filePath: "/dev/null")))
    #expect(answer.status == 1)
    #expect(answer.diagnostics.contains("cannot write the output"))
  }

  /// All files that are not of goneclean itself, with their content.
  private func files(_ root: Root) throws -> [String: Data] {
    var all: [String: Data] = [:]
    for path in try FileManager.default.subpathsOfDirectory(atPath: root.path)
    where !path.contains("Support/goneclean") {
      all[path] = FileManager.default.contents(atPath: "\(root.path)/\(path)") ?? Data()
    }
    return all
  }

  @Test func removesAndPutsBack() throws {
    let root = try Root()
    let before = try files(root)
    let dry = try goneclean("remove", "Writer", "--dry-run", root: root.path)
    #expect(dry.status == 0 && dry.diagnostics.contains("nothing was changed"))
    #expect(try files(root) == before)

    let done = try goneclean("remove", "Writer", "--yes", root: root.path)
    #expect(done.status == 0 && done.output.contains("Moved 2 things to the Trash."))
    #expect(done.output.hasPrefix(dry.output))
    let after = try files(root).keys.filter { !$0.hasPrefix("home/.Trash") }
    #expect(!after.contains { $0.hasPrefix("Applications/Writer.app") })
    #expect(after.contains("home/Library/Preferences/org.example.writer.pro.plist"))
    #expect(after.contains("home/Documents/org.example.writer/letter"))
    #expect(try goneclean("history", root: root.path).output.contains("in the Trash"))

    let words = try #require(done.output.split(separator: "goneclean ").last).split(
      whereSeparator: \.isWhitespace)
    let back = try goneclean(String(words[0]), String(words[1]), root: root.path)
    #expect(back.status == 0 && back.output == "Put back Writer: 2 things\n")
    #expect(try files(root).filter { !$0.key.hasPrefix("home/.Trash") } == before)
    let history = try goneclean("history", "--json", root: root.path)
    #expect(history.output.contains("\"state\":\"put back\""))
    #expect(try goneclean("put-back", root: root.path).status == 1)
  }

  @Test func takesAndKeepsWhatIsSaid() throws {
    let root = try Root()
    let library = "\(root.path)/home/Library"
    let offered = "\(library)/Preferences/org.example.writer.pro.plist"
    let cache = "\(library)/Caches/org.example.writer"
    for wrong in [
      "\(library)/Application Support/Writer", "\(root.path)/home/Documents", "/", cache,
    ] {
      let answer = try goneclean("remove", "Writer", "--yes", "--with", wrong, root: root.path)
      #expect(answer.status == 1 && answer.diagnostics.contains("is not in the list"))
    }
    let done = try goneclean(
      "remove", "Writer", "--yes", "--with", offered, "--keep", cache, root: root.path)
    #expect(done.status == 0 && done.output.contains("(you keep it)"))
    #expect(!FileManager.default.fileExists(atPath: offered))
    #expect(FileManager.default.fileExists(atPath: cache))
  }

  @Test func leavesDocumentsUnlessTheyAreNamed() throws {
    let root = try Root()
    try root.write("home/Library/Containers/org.gone.app/Data/Documents/novel", "mine")
    try root.write("home/Library/Caches/org.gone.app/data", "old")
    let container = "\(root.path)/home/Library/Containers/org.gone.app".real
    #expect(try goneclean("leftovers", root: root.path).output.contains("(has documents in it"))
    let first = try goneclean("leftovers", "--remove", "org.gone.app", "--yes", root: root.path)
    #expect(
      first.output.contains("Moved 1 thing") && FileManager.default.fileExists(atPath: container))
    let second = try goneclean(
      "leftovers", "--remove", "org.gone.app", "--yes", "--with", container, root: root.path)
    #expect(second.status == 0 && !FileManager.default.fileExists(atPath: container))
  }

  @Test func hidesAnApplicationOfMacOS() throws {
    let root = try Root()
    try root.add("System/Applications/Chess.app", "com.apple.Chess")
    let dock =
      ["persistent-apps": [["tile-data": ["bundle-identifier": "com.apple.Chess"]]], "size": 4]
      as [String: Any]
    let data = try PropertyListSerialization.data(fromPropertyList: dock, format: .xml, options: 0)
    try root.write(
      "home/Library/Preferences/com.apple.dock.plist", String(decoding: data, as: UTF8.self))
    #expect(try goneclean("hide", "Chess", "-n", root: root.path).output == "Chess: in the Dock\n")
    #expect(try goneclean("hide", "Chess", root: root.path).output == "Chess: not in the Dock\n")
    #expect(
      try goneclean("hide", "Chess", "--undo", root: root.path).output == "Chess: in the Dock\n")
    #expect(try goneclean("hide", "Writer", root: root.path).status == 1)
    #expect(
      try goneclean("remove", "Chess", "--yes", root: root.path).diagnostics.contains(
        "part of macOS"))
  }

  @Test func doesNotRemoveWithoutAnAnswer() throws {
    let root = try Root()
    let answer = try goneclean("remove", "Writer", root: root.path)
    #expect(answer.status == 2 && answer.diagnostics.contains("--yes"))
    #expect(try goneclean("put-back", "ab", root: root.path).status == 2)
    #expect(try goneclean("put-back", "abcdef", root: root.path).status == 1)
  }

  @Test func removesWhatIsLeftBehind() throws {
    let root = try Root()
    try root.write("home/Library/Caches/org.gone.app/data", "old")
    let before = try files(root)
    let list = try goneclean("leftovers", root: root.path)
    #expect(list.output == "org.gone.app\n  ~/Library/Caches/org.gone.app\n")
    #expect(try goneclean("leftovers", "--json", root: root.path).output.contains("\"identifier\""))
    #expect(try goneclean("leftovers", "--remove", "org.gone.app", root: root.path).status == 2)
    #expect(
      try goneclean("leftovers", "--remove", "org.gone", "--yes", root: root.path).status == 1)
    #expect(
      try goneclean("leftovers", "--remove", "org.gone.app", "-n", root: root.path).status == 0)
    #expect(try files(root) == before)
    let done = try goneclean("leftovers", "--remove", "org.gone.app", "--yes", root: root.path)
    #expect(done.status == 0 && done.output.contains("Moved 1 thing"))
    #expect(try goneclean("leftovers", root: root.path).output.isEmpty)
    #expect(try goneclean("put-back", root: root.path).status == 0)
    #expect(try files(root).filter { !$0.key.hasPrefix("home/.Trash") } == before)
  }
}

extension String {
  /// The temporary folder of macOS is behind a link.
  fileprivate var real: String { hasPrefix("/var/") ? "/private\(self)" : self }
}
