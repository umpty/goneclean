import Foundation
import GonecleanCore
import GonecleanFiles
import Testing

struct FolderTests {
  @Test func opensNothingBehindALink() throws {
    let stage = try Stage()
    try stage.file("real/inner/file")
    try stage.link("way", to: "\(stage.root)/real")
    #expect(throws: FileProblem(path: "\(stage.root)/way/inner", code: ELOOP)) {
      try Folder("\(stage.root)/way/inner")
    }
    let root = try Folder(stage.root)
    #expect(throws: FileProblem(path: "\(stage.root)/way/inner", code: ELOOP)) {
      try root.folder("way/inner")
    }
    #expect(try root.folder("real/inner").names() == ["file"])
    #expect(try root.identity(of: "way").kind == .link)
    #expect(try root.target(of: "way") == "\(stage.root)/real")
  }

  @Test(arguments: ["..", ".", "", "a/../b", "/tmp", "a//b", "a\0b"])
  func neverGoesUp(_ way: String) throws {
    let stage = try Stage()
    #expect(throws: FileProblem.self) { try Folder(stage.root).folder(way) }
    #expect(throws: FileProblem.self) { try Folder(stage.root).identity(of: way) }
  }

  @Test func readsOnlyPlainFilesBelowTheLimit() throws {
    let stage = try Stage()
    try stage.file("small", "12345")
    try stage.link("link", to: "\(stage.root)/small")
    #expect(unsafe mkfifo("\(stage.root)/pipe", 0o600) == 0)
    let root = try Folder(stage.root)
    #expect(try root.read("small", limit: 5) == Data("12345".utf8))
    #expect(throws: FileProblem(path: "\(stage.root)/small", code: EFBIG)) {
      try root.read("small", limit: 4)
    }
    #expect(throws: FileProblem(path: "\(stage.root)/link", code: ELOOP)) {
      try root.read("link", limit: 5)
    }
    #expect(throws: FileProblem(path: "\(stage.root)/pipe", code: EFTYPE)) {
      try root.read("pipe", limit: 5)
    }
  }

  @Test func measuresWithoutFollowingLinks() throws {
    let stage = try Stage()
    try stage.file("big/file", String(repeating: "x", count: 1_000_000))
    try stage.file("small/file", "x")
    try stage.link("small/link", to: "\(stage.root)/big")
    let small = Measure.of("\(stage.root)/small")
    #expect(small.bytes < 100_000 && small.unread == 0)
    #expect(unsafe link("\(stage.root)/big/file", "\(stage.root)/big/again") == 0)
    #expect(Measure.of("\(stage.root)/big").bytes < 1_100_000)
    #expect(Measure.of("\(stage.root)/none").unread == 1)
  }
}
