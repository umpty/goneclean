import Foundation
package import GonecleanFiles

/// What is printed about a finding, for people and for programs.
package struct Report: Encodable, Sendable {
  package struct Line: Encodable, Sendable {
    package let path: String
    package let kind: Kind
    package let bytes: Int64
    package let unread: Int
    /// `chosen`, `offered` or `kept`.
    package let standing: String
    package let reason: String?
    package let evidence: String
    package let hasDocuments: Bool
    package let needsAdministrator: Bool
  }

  package struct Unseen: Encodable, Sendable {
    package let path: String
    package let reason: String
  }

  package let name: String
  package let path: String
  package let identifier: String?
  package let version: String?
  package let obstacle: String?
  package let doubt: String?
  package let items: [Line]
  package let sameName: [String]
  package let unseen: [Unseen]
  package let sees: Bool

  package init(
    _ finding: Finding, chosen: Set<String>? = nil, hasFullAccess: Bool,
    measure: (Item) -> Measure = { Measure.of($0.path) }
  ) {
    let application = finding.application
    name = application.name
    path = application.path
    identifier = application.identifier?.text
    version = application.version
    obstacle = finding.obstacle.map(Words.obstacle)
    doubt = application.doubt
    sees = hasFullAccess
    items = finding.items.map { item in
      // Looking into the container of another program makes macOS ask for permission.
      let isClosed = !hasFullAccess && [.container, .sharedContainer].contains(item.kind)
      let size = isClosed ? Measure(unread: 1) : measure(item)
      let (standing, reason): (String, String?) =
        switch item.standing {
        case .chosen where chosen?.contains(item.path) == false: ("kept", "you keep it")
        case .chosen: ("chosen", nil)
        case .offered: (chosen?.contains(item.path) == true ? "chosen" : "offered", nil)
        case .kept(let reason): ("kept", Words.reason(reason))
        }
      return Line(
        path: item.path, kind: item.kind, bytes: size.bytes, unread: size.unread,
        standing: standing, reason: reason, evidence: item.evidence,
        hasDocuments: item.hasDocuments, needsAdministrator: item.needsAdministrator)
    }
    sameName = finding.sameName
    unseen = finding.unseen.map { Unseen(path: $0.path, reason: $0.reason) }
  }

  private enum CodingKeys: String, CodingKey {
    case name, path, identifier, version, obstacle, doubt, items, sameName, unseen
    case sees = "hasFullAccess"
  }

  package func text(home: String) -> String {
    func short(_ path: String) -> String {
      Words.place(path, home: home)
    }
    func size(_ line: Line) -> String {
      Words.size(Measure(bytes: line.bytes, unread: line.unread))
    }
    var lines = [
      Words.plain([name, version, identifier].compactMap(\.self).joined(separator: "  "))
    ]
    if let obstacle { lines.append("Cannot be removed: \(obstacle).") }
    if let doubt { lines.append("Nothing but the application is found: \(doubt).") }
    for (standing, title) in [
      ("chosen", "Belongs to it"), ("offered", "May belong to it, only goes when you say so"),
      ("kept", "Stays"),
    ] {
      let group = items.filter { $0.standing == standing }
      guard !group.isEmpty else { continue }
      let sizes = group.map(size)
      let width = sizes.map(\.count).max() ?? 0
      lines += ["", "\(title):"]
      for (line, size) in zip(group, sizes) {
        let space = String(repeating: " ", count: width - size.count)
        let notes = [
          line.reason, line.hasDocuments ? Words.documents : nil,
          line.needsAdministrator && standing != "kept" ? Words.password : nil,
        ].compactMap(\.self)
        let note = notes.isEmpty ? "" : "  (\(Words.plain(notes.joined(separator: ", "))))"
        lines.append("  \(space)\(size)  \(short(line.path))\(note)")
      }
    }
    if !sameName.isEmpty {
      lines += ["", "Has only the same name, stays:"] + sameName.map { "  \(short($0))" }
    }
    if !unseen.isEmpty {
      lines +=
        ["", "Not looked at:"]
        + unseen.map { "  \(short($0.path)): \(Words.plain($0.reason))" }
    }
    if !sees {
      lines += ["", "Without Full Disk Access the size of containers is not known."]
    }
    return lines.joined(separator: "\n")
  }
}
