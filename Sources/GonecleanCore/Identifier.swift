/// The identifier of an application, one of its parts or a group, such as `org.example.editor`.
///
/// A single word is not one. It could be the name of anything.
package struct Identifier: Hashable, Sendable, CustomStringConvertible {
  package let text: String

  private static let longest = 200

  package init?(_ text: String) {
    let parts = text.split(separator: ".", omittingEmptySubsequences: false)
    let isPlain = text.utf8.allSatisfy {
      switch $0 {
      case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
        UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."), UInt8(ascii: "-"),
        UInt8(ascii: "_"):
        true
      default: false
      }
    }
    guard isPlain, text.utf8.count <= Self.longest, parts.count >= 2,
      parts.allSatisfy({ !$0.isEmpty })
    else { return nil }
    self.text = text
  }

  package var description: String { text }
  package var folded: String { text.lowercased() }
  package var isOfApple: Bool { folded.hasPrefix("com.apple.") }
  package var isGroupOfApple: Bool {
    folded.hasPrefix("group.com.apple.") || isOfApple || folded.contains(".com.apple.")
  }

  /// Without the team and the word that a group begins with: `TEAM123456.group.org.example` is of `org.example`.
  package var bare: Identifier {
    var parts = text.split(separator: ".")[...]
    let team = parts.first ?? ""
    if team.utf8.count == 10, team.allSatisfy({ $0.isNumber || $0.isUppercase }) {
      parts = parts.dropFirst()
    }
    if parts.first == "group" { parts = parts.dropFirst() }
    return Identifier(parts.joined(separator: ".")) ?? self
  }

  /// `org.example.editor.helper` is below `org.example.editor`, and `org.example.editor2` is not.
  package func isBelow(_ other: Identifier) -> Bool {
    folded.hasPrefix(other.folded + ".")
  }

  /// What all identifiers of the same maker begin with, or nothing when that is the name of a host for everybody.
  package var maker: String? {
    let parts = folded.split(separator: ".")
    let hosts: Set<String> = [
      "com.github", "io.github", "com.gitlab", "io.gitlab", "org.sourceforge", "net.sourceforge",
      "co.uk", "com.electron",
    ]
    let start = parts.prefix(2).joined(separator: ".")
    guard parts.count >= 3 else { return nil }
    guard hosts.contains(start) else { return start + "." }
    return parts.count >= 4 ? parts.prefix(3).joined(separator: ".") + "." : nil
  }
}
