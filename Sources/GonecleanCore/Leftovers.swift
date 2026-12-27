import Foundation
package import GonecleanFiles

/// What an application left behind that is not there anymore.
package struct Leftover: Sendable, Identifiable {
  package let identifier: Identifier
  package let items: [Item]
  /// Applications of the same maker that are still there.
  package let ofSameMaker: [String]

  package init(identifier: Identifier, items: [Item], ofSameMaker: [String]) {
    self.identifier = identifier
    self.items = items
    self.ofSameMaker = ofSameMaker
  }

  package var id: String { identifier.text }
  package var name: String { identifier.text }

  package var makerNote: String? {
    ofSameMaker.isEmpty ? nil : "same maker as \(Words.names(ofSameMaker))"
  }
}

/// Finds things with the identifier of an application that is nowhere. It only reads.
package struct LeftoverFinder: Sendable {
  package let layout: Layout
  package let inventory: Inventory
  package let readsContainers: Bool
  /// Whether macOS knows a program with this identifier in some place that the inventory does not have.
  private let isKnown: @Sendable (Identifier) -> Bool

  private static let longestJob = 1 << 20

  package init(
    layout: Layout, inventory: Inventory, readsContainers: Bool = true,
    isKnown: @escaping @Sendable (Identifier) -> Bool
  ) {
    self.readsContainers = readsContainers
    self.layout = layout
    self.inventory = inventory
    self.isKnown = isKnown
  }

  private struct Candidate {
    let identifier: Identifier
    let path: String
    let kind: Kind
    let identity: FileIdentity
    let hasDocuments: Bool
  }

  package struct Result: Sendable {
    package let leftovers: [Leftover]
    package let unseen: [FileProblem]
  }

  package func find() -> Result {
    var candidates: [Candidate] = []
    var unseen = inventory.unseen
    for place in Place.ofUser {
      let path = "\(layout.home)/Library/\(place.folder)"
      let folder: Folder
      let names: [String]
      do throws(FileProblem) {
        folder = try Folder(path)
        names = try folder.names()
      } catch {
        if !error.isMissing { unseen.append(error) }
        continue
      }
      for name in names {
        var identifier = identifier(of: name, in: place, folder)
        if place.kind == .container, Container.isNumbered(name) {
          do throws(FileProblem) {
            identifier = try Container.identifier(of: name, in: folder, mayRead: readsContainers)
          } catch { unseen.append(error) }
        }
        guard let identifier, !isClaimed(identifier),
          !isClaimed(identifier.bare),
          let identity = try? folder.identity(of: name), identity.kind != .link
        else { continue }
        candidates.append(
          Candidate(
            identifier: identifier.bare, path: "\(path)/\(name)", kind: place.kind,
            identity: identity,
            hasDocuments: place.kind == .container && readsContainers
              && Container.hasDocuments(name, in: folder)))
      }
    }
    // The shortest identifier stands for the application, and those below it for its parts.
    var groups: [(Identifier, [Candidate])] = []
    for candidate in candidates.sorted(by: {
      ($0.identifier.folded.utf8.count, $0.path) < ($1.identifier.folded.utf8.count, $1.path)
    }) {
      let index = groups.firstIndex {
        $0.0.folded == candidate.identifier.folded || candidate.identifier.isBelow($0.0)
      }
      if let index {
        groups[index].1.append(candidate)
      } else {
        groups.append((candidate.identifier, [candidate]))
      }
    }
    let clouds = clouds()
    let leftovers = groups.filter { group in
      !group.1.contains { isKnown($0.identifier) }
    }.map { identifier, candidates in
      let syncs = clouds.contains { $0.hasSuffix(identifier.folded) }
      return Leftover(
        identifier: identifier,
        items: candidates.map { candidate in
          let isStore = [.data, .container, .sharedContainer].contains(candidate.kind)
          return Item(
            path: candidate.path, kind: candidate.kind, identity: candidate.identity,
            standing: syncs && isStore
              ? .kept(.syncs) : isClosed(candidate.kind) ? .kept(.access) : .offered,
            evidence: candidate.identifier.text, hasDocuments: candidate.hasDocuments)
        },
        ofSameMaker: identifier.maker.map { maker in
          inventory.applications.filter { $0.identifier?.folded.hasPrefix(maker) == true }.map(
            \.name)
        } ?? [])
    }
    return Result(leftovers: leftovers.sorted { $0.id < $1.id }, unseen: unseen)
  }

  private func isClosed(_ kind: Kind) -> Bool {
    !readsContainers && [.container, .sharedContainer].contains(kind)
  }

  private func identifier(of name: String, in place: Place, _ folder: Folder) -> Identifier? {
    let isJob = place.forms.contains { if case .job = $0 { true } else { false } }
    guard isJob else {
      // A name of two words with a dot could be anything.
      return place.identifiers(in: name).map(\.0).first {
        $0.bare.text.split(separator: ".").count >= 3
      }
    }
    // A job is left behind when the program that it starts is gone.
    guard name.hasSuffix(".plist"),
      let job = (try? folder.read(name, limit: Self.longestJob)).flatMap(Job.init),
      let program = job.programs.first, !FileManager.default.fileExists(atPath: program)
    else { return nil }
    return Identifier(job.label)
  }

  private func isClaimed(_ identifier: Identifier) -> Bool {
    if identifier.isOfApple || identifier.isGroupOfApple { return true }
    return inventory.applications.contains { application in
      application.claims(identifier) || application.groups.contains(identifier)
        || application.unprovenGroups.contains(identifier)
        || application.jobs.contains(identifier.text)
        || application.parts.contains { identifier.isBelow($0.identifier) }
        || application.groups.contains { identifier.isBelow($0) }
        // What an application could not say may be this.
        || application.isUnclear
          && identifier.maker.map {
            application.identifier?.folded.hasPrefix($0) == true
          } == true
    }
  }

  /// The identifiers that have documents in iCloud on this Mac.
  private func clouds() -> [String] {
    let folder = try? Folder("\(layout.home)/Library/Mobile Documents")
    return ((try? folder?.names()) ?? []).map { $0.lowercased().replacing("~", with: ".") }
  }
}
