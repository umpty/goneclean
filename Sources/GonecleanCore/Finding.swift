import Foundation
package import GonecleanFiles

/// One thing on the disk that belongs to an application, or may.
package struct Item: Sendable {
  package enum Reason: Equatable, Sendable {
    /// The names of the other applications that use it.
    case shared([String])
    case syncs
    case ofApple
    case link
    /// Only a program with Full Disk Access may move the container of another one.
    case access
    /// It could not be looked for another copy of the application, which may use it.
    case unsure
  }

  package enum Standing: Equatable, Sendable {
    /// It has the identifier of the application, and nothing else uses it.
    case chosen
    /// It only begins like that, so somebody has to say that it goes too.
    case offered
    /// It stays, whatever is asked.
    case kept(Reason)
  }

  package let path: String
  package let kind: Kind
  package let identity: FileIdentity
  package let standing: Standing
  /// What it was found by.
  package let evidence: String
  /// Whether somebody may have made documents in it, so that it only goes when he says so.
  package let hasDocuments: Bool
  /// Whether it only moves with the password of an administrator.
  package let needsAdministrator: Bool

  package init(
    path: String, kind: Kind, identity: FileIdentity, standing: Standing, evidence: String,
    hasDocuments: Bool = false, needsAdministrator: Bool = false
  ) {
    self.needsAdministrator = needsAdministrator
    self.hasDocuments = hasDocuments
    self.path = path
    self.kind = kind
    self.identity = identity
    self.standing = standing
    self.evidence = evidence
  }
}

/// Everything that was found for one application.
package struct Finding: Sendable {
  /// Why the application as a whole stays.
  package enum Obstacle: Equatable, Sendable {
    case ofMacOS, itself, systemExtension, notInFolder
  }

  package let application: Application
  package let items: [Item]
  /// Folders with only the name of the application. They stay, because a name proves nothing.
  package let sameName: [String]
  package let unseen: [FileProblem]
  package let obstacle: Obstacle?

  package init(
    application: Application, items: [Item], sameName: [String], unseen: [FileProblem],
    obstacle: Obstacle?
  ) {
    self.application = application
    self.items = items
    self.sameName = sameName
    self.unseen = unseen
    self.obstacle = obstacle
  }
}

/// Finds what belongs to an application. It only reads.
package struct Finder: Sendable {
  package let layout: Layout
  package let inventory: Inventory
  /// The identifier of this program.
  package let itself: String
  /// Without Full Disk Access, macOS asks its user before a program may look into the container of another one.
  package let readsContainers: Bool

  private static let longestJob = 1 << 20

  package init(
    layout: Layout, inventory: Inventory, itself: String, readsContainers: Bool = true
  ) {
    self.readsContainers = readsContainers
    self.layout = layout
    self.inventory = inventory
    self.itself = itself
  }

  private var unread: [String] {
    inventory.unseen.map { ($0.path as NSString).lastPathComponent }.filter { $0.hasSuffix(".app") }
  }

  private enum Match {
    case own, below
    case shared([String])
  }

  package func find(_ application: Application) -> Finding {
    var items: [Item] = []
    var sameName: [String] = []
    var unseen = inventory.unseen
    let others = (inventory.applications + inventory.nested).filter {
      $0.path != application.path && !$0.path.hasPrefix(application.path + "/")
    }

    let parent = (application.path as NSString).deletingLastPathComponent
    let last = (application.path as NSString).lastPathComponent
    let holder = try? Folder(parent)
    let identity = try? holder?.identity(of: last)
    if let holder, let identity {
      items.append(
        Item(
          path: application.path, kind: .application, identity: identity,
          standing: identity.kind == .folder ? .chosen : .kept(.link),
          evidence: application.identifier?.text ?? "its path",
          needsAdministrator: Self.isClosed(last, in: holder, identity)))
    }

    let names = Set([application.name.lowercased()]).union(application.alsoCalled)
    for (library, places) in [
      ("\(layout.home)/Library", Place.ofUser), (layout.library, Place.ofEverybody),
    ] {
      for place in places {
        let path = "\(library)/\(place.folder)"
        let folder: Folder
        let entries: [String]
        do throws(FileProblem) {
          folder = try Folder(path)
          entries = try folder.names()
        } catch {
          if !error.isMissing { unseen.append(error) }
          continue
        }
        for entry in entries {
          var found: (Match, String)?
          if place.forms.contains(where: { if case .job = $0 { true } else { false } }) {
            found = matchJob(entry, in: folder, application, others, &unseen)
          } else {
            found = match(entry, in: place, application, others)
          }
          if found == nil, place.kind == .container, Container.isNumbered(entry) {
            do throws(FileProblem) {
              let name = try Container.identifier(of: entry, in: folder, mayRead: readsContainers)
              if let name, let match = self.match(name, application, others) {
                found = (match, name.text)
              }
            } catch { unseen.append(error) }
          }
          guard let (match, evidence) = found else {
            if names.contains(entry.lowercased()), [.data, .cache, .logs].contains(place.kind) {
              sameName.append("\(path)/\(entry)")
            }
            continue
          }
          let identity: FileIdentity
          do throws(FileProblem) { identity = try folder.identity(of: entry) } catch {
            if !error.isMissing { unseen.append(error) }
            continue
          }
          var standing = standing(
            match, evidence, place.kind, identity, application)
          if !inventory.isComplete, standing == .chosen || standing == .offered {
            standing = .kept(.unsure)
          }
          let hasDocuments =
            place.kind == .container && readsContainers && Container.hasDocuments(entry, in: folder)
          if hasDocuments, standing == .chosen { standing = .offered }
          items.append(
            Item(
              path: "\(path)/\(entry)", kind: place.kind, identity: identity, standing: standing,
              evidence: evidence, hasDocuments: hasDocuments,
              needsAdministrator: Self.isClosed(entry, in: folder, identity)))
        }
      }
    }
    if let cask = receipt(of: application, others) { items.append(cask) }
    sameName += nested(application)
    return Finding(
      application: application, items: items, sameName: sameName, unseen: unseen,
      obstacle: obstacle(application, identity))
  }

  /// Data that lies in a folder of the maker, such as `Example/Writer` of an application called Example Writer.
  private func nested(_ application: Application) -> [String] {
    let words = application.name.split(separator: " ", maxSplits: 1).map(String.init)
    let maker = application.identifier?.text.split(separator: ".").dropFirst().first
    var pairs: [(String, String)] = []
    if words.count == 2 { pairs.append((words[0], words[1])) }
    if let maker {
      pairs.append((String(maker), application.name))
      for name in application.alsoCalled.sorted() where name != application.name.lowercased() {
        pairs.append((String(maker), name))
      }
    }
    var found: [String] = []
    for library in ["Application Support", "Caches", "Logs"] {
      for (outer, inner) in pairs {
        let path = "\(layout.home)/Library/\(library)/\(outer)"
        if (try? Folder(path).identity(of: inner)) != nil { found.append("\(path)/\(inner)") }
      }
    }
    return found
  }

  private func obstacle(_ application: Application, _ identity: FileIdentity?)
    -> Finding.Obstacle?
  {
    if application.source == .macOS || identity?.isProtected == true { return .ofMacOS }
    if application.identifier?.text == itself { return .itself }
    if application.hasSystemExtension { return .systemExtension }
    guard identity != nil,
      layout.applications.contains(where: { application.path.hasPrefix($0 + "/") })
    else { return .notInFolder }
    return nil
  }

  static func isClosed(_ name: String, in folder: Folder, _ identity: FileIdentity) -> Bool {
    !folder.mayChange() || Move.isClosed(name, in: folder, identity)
  }

  private func standing(
    _ match: Match, _ evidence: String, _ kind: Kind, _ identity: FileIdentity,
    _ application: Application
  ) -> Item.Standing {
    if identity.kind == .link { return .kept(.link) }
    if case .shared(let names) = match { return .kept(.shared(names)) }
    if kind == .sharedContainer || kind == .scripts,
      let group = Identifier(evidence), group.isGroupOfApple,
      group.folded != application.identifier?.folded
    {
      return .kept(.ofApple)
    }
    // The store of a program that syncs is part of what is in iCloud, and may hold what is not there yet.
    if application.syncs, [.data, .container, .sharedContainer].contains(kind) {
      return .kept(.syncs)
    }
    if !readsContainers, [.container, .sharedContainer].contains(kind) { return .kept(.access) }
    if case .below = match { return .offered }
    return .chosen
  }

  private func match(
    _ entry: String, in place: Place, _ application: Application, _ others: [Application]
  ) -> (Match, String)? {
    var weak: (Match, String)?
    for (identifier, isGroup) in place.identifiers(in: entry) {
      let match =
        isGroup
        ? self.match(group: identifier, application, others)
        : self.match(
          identifier, application, others, foldsCase: place.kind == .recents)
      guard let match else { continue }
      guard case .below = match else {
        return (match, identifier.text)
      }
      weak = weak ?? (match, identifier.text)
    }
    return weak
  }

  private func match(
    _ identifier: Identifier, _ application: Application, _ others: [Application],
    foldsCase: Bool = false
  ) -> Match? {
    guard let main = application.identifier else { return nil }
    // macOS writes the list of recent documents with small letters, and that is still the same name.
    let isOwn =
      identifier == main || application.own.contains(identifier)
      || (foldsCase && identifier.folded == main.folded)
    let isBelow = identifier.isBelow(main) || identifier.folded == main.folded
    guard isOwn || isBelow else { return nil }
    var shared: [String] = []
    for other in others {
      let isExact =
        other.identifier?.folded == identifier.folded
        || other.parts.contains { $0.identifier.folded == identifier.folded }
      if isExact {
        // A name that only begins like this application is the name of the other one.
        if !isOwn { return nil }
        shared.append(other.name)
      } else if !isOwn, let theirs = other.identifier, identifier.isBelow(theirs) {
        if theirs.text.utf8.count > main.text.utf8.count { return nil }
        if theirs.folded == main.folded { shared.append(other.name) }
      }
    }
    if !shared.isEmpty { return .shared(shared) }
    return isOwn ? .own : .below
  }

  private func match(
    group: Identifier, _ application: Application, _ others: [Application]
  ) -> Match? {
    let isProven = application.groups.contains(group)
    guard isProven || application.unprovenGroups.contains(group) else { return nil }
    var shared = others.filter {
      $0.groups.contains(group) || $0.unprovenGroups.contains(group)
    }.map(\.name)
    // What could not be read may use the group as well.
    if shared.isEmpty { shared = others.filter(\.isUnclear).map(\.name) + unread }
    if !shared.isEmpty { return .shared(shared) }
    return isProven ? .own : .below
  }

  /// A job belongs to the application when it starts a program inside of it, or has its label.
  private func matchJob(
    _ entry: String, in folder: Folder, _ application: Application, _ others: [Application],
    _ unseen: inout [FileProblem]
  ) -> (Match, String)? {
    guard entry.hasSuffix(".plist") else { return nil }
    let data: Data
    do throws(FileProblem) { data = try folder.read(entry, limit: Self.longestJob) } catch {
      if !error.isMissing, !error.isLink { unseen.append(error) }
      return nil
    }
    guard let job = Job(data) else { return nil }
    if job.starts(in: application.path) { return (.own, "starts \(application.name)") }
    // It has the name of this application and starts another one.
    if others.contains(where: { job.starts(in: $0.path) }) { return nil }
    guard let label = Identifier(job.label) else { return nil }
    if application.identifier != nil, application.jobs.contains(job.label) {
      let sharing = others.filter { $0.jobs.contains(job.label) }.map(\.name)
      return (sharing.isEmpty ? .own : .shared(sharing), label.text)
    }
    return match(label, application, others).map { ($0, label.text) }
  }

  /// What Homebrew keeps about it. It goes along, or Homebrew believes that the application is still there.
  private func receipt(of application: Application, _ others: [Application]) -> Item? {
    guard let cask = application.cask else { return nil }
    let name = (cask as NSString).lastPathComponent
    guard
      let identity = try? Folder((cask as NSString).deletingLastPathComponent).identity(of: name)
    else { return nil }
    let sharing = others.filter { $0.cask == cask }.map(\.name)
    return Item(
      path: cask, kind: .receipt, identity: identity,
      standing: identity.kind == .link
        ? .kept(.link) : sharing.isEmpty ? .chosen : .kept(.shared(sharing)),
      evidence: "cask \(name)")
  }
}
