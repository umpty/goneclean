import GonecleanCore
import GonecleanFiles
import Testing

struct WordsTests {
  @Test func writesOutWhatDeceives() {
    #expect(Words.plain("a\nb") == "a\\u{a}b")
    #expect(Words.plain("\u{1b}[31mred") == "\\u{1b}[31mred")
    #expect(Words.plain("txt\u{202e}ppa") == "txt\\u{202e}ppa")
    #expect(Words.plain("a\u{200b}b\u{a0}c") == "a\\u{200b}b\\u{a0}c")
    #expect(Words.plain("Écrire 日本") == "Écrire 日本")
  }

  @Test(arguments: [
    (0, "0 bytes"), (999, "999 bytes"), (1000, "1.0 KB"), (4096, "4.1 KB"), (99_960, "100 KB"),
    (1_500_000, "1.5 MB"), (999_999, "1.0 MB"), (2_000_000_000_000, "2.0 TB"), (-5, "0 bytes"),
  ])
  func writesSizes(_ bytes: Int, _ text: String) {
    #expect(Words.size(Int64(bytes)) == text)
  }

  @Test func showsAHostileNameOnOneLine() async throws {
    let stage = try Stage()
    try stage.bundle("Applications/Evil\n  1 GB  ~/Documents.app", "org.evil.app")
    let finding = try await stage.find("org.evil.app")
    let text = Report(finding, hasFullAccess: true, home: stage.layout.home).text(
      home: stage.layout.home)
    #expect(!text.contains("\n  1 GB"))
    #expect(text.contains("Evil\\u{a}"))
  }
}
