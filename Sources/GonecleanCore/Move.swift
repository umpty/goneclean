import Foundation
package import GonecleanFiles

/// One rename from a whole path to another one, of exactly one thing.
package struct Move: Codable, Equatable, Sendable {
  package let from: String
  package let to: String
  package let identity: FileIdentity
  /// What the folders on the way to the old place were like, for the ones that have to be made again.
  package let parents: [String: FolderFacts]?

  package init(
    from: String, to: String, identity: FileIdentity, parents: [String: FolderFacts]? = nil
  ) {
    self.from = from
    self.to = to
    self.identity = identity
    self.parents = parents
  }

  package var reversed: Move { Move(from: to, to: from, identity: identity, parents: parents) }

  package func like(_ parents: [String: FolderFacts]?) -> Move {
    Move(from: from, to: to, identity: identity, parents: parents)
  }

  package static func split(_ path: String) -> (parent: String, name: String) {
    ((path as NSString).deletingLastPathComponent, (path as NSString).lastPathComponent)
  }

  /// Renames, and looks afterwards whether it was the one that was meant.
  package func perform() throws {
    let (source, name) = Self.split(from)
    let (target, new) = Self.split(to)
    let folder = try Folder(source)
    guard try folder.identity(of: name) == identity else { throw Refusal.changed(from) }
    let other: Folder
    var made: [Folder] = []
    do throws(FileProblem) { other = try Folder(target) } catch {
      guard error.isMissing else { throw error }
      (other, made) = try Folder("/").make(String(target.dropFirst()))
    }
    try folder.move(name, to: other, as: new)
    guard try other.identity(of: new) == identity else {
      try other.move(new, to: folder, as: name)
      throw Refusal.changed(from)
    }
    Folder.restore(made, like: parents ?? [:])
  }

  /// Whether the user has no right to do it himself.
  package var needsAdministrator: Bool {
    let (source, name) = Self.split(from)
    guard let folder = try? Folder(source) else { return false }
    if !folder.mayChange() || Self.isClosed(name, in: folder, identity) { return true }
    // The folder that it goes to may have to be made first.
    guard let target = try? Folder(Self.split(to).parent) else { return false }
    return !target.mayChange()
  }

  /// A folder that goes to another one has to be changed itself, because it knows where it is.
  package static func isClosed(_ name: String, in folder: Folder, _ identity: FileIdentity) -> Bool
  {
    guard identity.kind == .folder, identity.owner != getuid() else { return false }
    return (try? folder.folder(name).mayChange()) != true
  }
}

/// What an administrator is asked to do, and nothing else. It is checked again where the rights are.
package struct Errand: Codable, Sendable {
  package let home: String
  package let moves: [Move]
  /// The services that go back to their place and ran before. Others stay as they were.
  package let starting: [String]

  package init(home: String, moves: [Move], starting: [String] = []) {
    self.home = home
    self.moves = moves
    self.starting = starting
  }

  package enum Problem: Error, Equatable { case notAllowed(String) }

  /// Between a place where applications keep things and the own folder or the Trash, and under the same whole path.
  package func check(_ layout: Layout) throws {
    let own = ["\(home)/Library/Application Support/goneclean/removing/", "\(home)/.Trash/"]
    for move in moves {
      let isLeaving = own.contains { move.to.hasPrefix($0) }
      let (place, kept) = isLeaving ? (move.from, move.to) : (move.to, move.from)
      let parent = Move.split(place).parent
      let isPlace =
        layout.applications.contains { parent == $0 || parent.hasPrefix($0 + "/") }
        || Place.ofEverybody.contains { parent == "\(layout.library)/\($0.folder)" }
        || Place.ofUser.contains { parent == "\(home)/Library/\($0.folder)" }
      // The folder and one more level, and then the path as it was.
      let isMirror = own.contains { kept.hasPrefix($0) } && kept.hasSuffix(place)
      guard isPlace, isMirror, Self.isWhole(place), Self.isWhole(kept) else {
        throw Problem.notAllowed(isPlace ? kept : place)
      }
      // Something that the user could write must not become a part of the system.
      if !isLeaving, place.hasPrefix(layout.library + "/"), move.identity.owner != 0 {
        throw Problem.notAllowed(place)
      }
      let user = (try? Folder(home).identity().owner) ?? 0
      try Self.checkMade(move.parents ?? [:], layout, user: user)
    }
  }

  /// A folder that has to be made must not be open to others, whatever the record says. In the library it belongs
  /// to root alone. For applications it may also belong to the user and be written by administrators, as the Finder
  /// and installers make it. One that is there is not touched.
  private static func checkMade(
    _ parents: [String: FolderFacts], _ layout: Layout, user: UInt32
  ) throws {
    // The same folders have more than one spelling on a Mac.
    func spelled(_ path: String) -> String {
      let lower = path.lowercased()
      let data = "/system/volumes/data/"
      return lower.hasPrefix(data) ? "/" + lower.dropFirst(data.count) : lower
    }
    func isBelow(_ path: String, _ folder: String) -> Bool {
      spelled(path).hasPrefix(spelled(folder) + "/")
    }
    let administrators: [UInt32] = [0, 80]
    for (path, facts) in parents {
      let isLibrary = isBelow(path, layout.library)
      guard isLibrary || layout.applications.contains(where: { isBelow(path, $0) }) else {
        continue
      }
      if (try? Folder(path)) != nil { continue }
      let isOwned = facts.owner == 0 || (!isLibrary && facts.owner == user)
      let isGroupClosed =
        facts.mode & 0o020 == 0 || (!isLibrary && administrators.contains(facts.group))
      let isOpened = facts.access?.contains(":allow") == true
      guard isOwned, isGroupClosed, facts.mode & 0o002 == 0, !isOpened else {
        throw Problem.notAllowed(path)
      }
    }
  }

  package static func isWhole(_ path: String) -> Bool {
    path.hasPrefix("/")
      && path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        .allSatisfy { Folder.isName(String($0)) }
  }

  /// All of it or nothing. `end` and `start` are for services of launchd.
  /// `forget` ends what macOS remembers of settings: before an application comes back that could read them, and at
  /// the end.
  /// Says which services were ended, by the place that they were at.
  @discardableResult
  package func carryOut(
    end: (String) -> Bool, start: (String) -> Void, forget: () -> Void = {}
  ) throws -> [String] {
    var done: [Move] = []
    var isRemembered = false
    var ended: [String] = []
    do {
      for move in moves {
        let isService = Move.split(move.from).parent.hasSuffix("/LaunchDaemons")
        if isService, let label = Self.label(at: move.from), end(label) { ended.append(move.from) }
        if isRemembered, move.to.hasSuffix(".app") {
          forget()
          isRemembered = false
        }
        try move.perform()
        done.append(move)
        if Move.split(move.from).parent.hasSuffix("/Preferences") { isRemembered = true }
      }
      if isRemembered { forget() }
    } catch {
      for move in done.reversed() { try move.reversed.perform() }
      if isRemembered { forget() }
      ended.forEach(start)
      throw error
    }
    for move in moves
    where Move.split(move.to).parent.hasSuffix("/LaunchDaemons")
      && !move.to.contains("/goneclean/removing/") && starting.contains(move.to)
    {
      start(move.to)
    }
    return ended
  }

  private static func label(at path: String) -> String? {
    let (parent, name) = Move.split(path)
    return (try? Folder(parent).read(name, limit: 1 << 20)).flatMap(Job.init)?.label
  }
}
