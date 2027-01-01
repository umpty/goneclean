import Foundation
package import GonecleanFiles

/// Every application that is known, because what one of them uses is not taken away with another.
package struct Inventory: Sendable {
  package let applications: [Application]
  /// Folders with applications that could not be read.
  package let unseen: [FileProblem]
  /// Applications inside others. They are not listed, but what they use is not free.
  package let nested: [Application]
  /// Whether it was possible to look for copies outside the folders for applications. When it was not, nothing that
  /// a copy might use can be taken.
  package let isComplete: Bool

  package init(
    applications: [Application], unseen: [FileProblem] = [], nested: [Application] = [],
    isComplete: Bool = true
  ) {
    self.applications = applications
    self.unseen = unseen
    self.nested = nested
    self.isComplete = isComplete
  }

  private static let deepest = 3

  /// Reads the folders for applications, and the places that something else knows of.
  package static func read(
    _ layout: Layout, signatures: any SignatureReader, elsewhere: [String] = [],
    isSearchComplete: Bool = true, registered: @Sendable (String) -> [String] = { _ in [] },
    nestedLimit: Int = 3000
  ) async -> Inventory {
    var found: [String: Bool] = [:]
    var unseen: [FileProblem] = []
    func look(in path: String, isOfSystem: Bool, depth: Int) {
      let folder: Folder
      let names: [String]
      do throws(FileProblem) {
        folder = try Folder(path)
        names = try folder.names()
      } catch {
        if !error.isMissing { unseen.append(error) }
        return
      }
      for name in names where !name.hasPrefix(".") {
        guard let identity = try? folder.identity(of: name) else { continue }
        let place = "\(path)/\(name)"
        if name.hasSuffix(".app") {
          guard identity.kind == .link else {
            found[place] = isOfSystem || identity.isProtected
            continue
          }
          // Not for removal, but what it leads to uses its data all the same.
          do throws(FileProblem) {
            let target = try place.withoutLinks()
            if found[target] == nil { found[target] = isOfSystem || target.hasPrefix("/System/") }
          } catch {
            if !error.isMissing { unseen.append(error) }
          }
        } else if identity.kind == .folder, depth < deepest {
          look(in: place, isOfSystem: isOfSystem, depth: depth + 1)
        }
      }
    }
    for path in layout.ofSystem { look(in: path, isOfSystem: true, depth: 0) }
    for path in layout.applications { look(in: path, isOfSystem: false, depth: 0) }
    let trash = "\(layout.home)/.Trash/"
    for place in elsewhere where !place.hasPrefix(trash) {
      // What is gone in the meantime uses nothing.
      guard let path = try? place.withoutLinks(), found[path] == nil else { continue }
      found[path] = path.hasPrefix("/System/")
    }

    let casks = casks(in: layout.caskrooms)
    let results = await withTaskGroup(of: (String, Application?).self) { group in
      for (path, isOfSystem) in found {
        group.addTask {
          (
            path,
            Application.read(
              at: path, signatures: signatures, casks: casks, isOfSystem: isOfSystem)
          )
        }
      }
      var results: [(String, Application?)] = []
      for await result in group { results.append(result) }
      return results
    }
    // An application that cannot be read may use anything.
    unseen += results.filter { $0.1 == nil && Application.isOne(at: $0.0) }.map {
      FileProblem(path: $0.0, code: EFTYPE)
    }
    .sorted { $0.path < $1.path }
    var applications = results.compactMap(\.1)
    // Copies that LaunchServices knows, wherever they lie. Spotlight may not know them, or be off.
    var known = Set(applications.map(\.path))
    for application in applications {
      guard let identifier = application.identifier else { continue }
      for place in registered(identifier.text) where !place.hasPrefix(trash) {
        guard let path = try? place.withoutLinks(), !path.dropLast(4).contains(".app/"),
          known.insert(path).inserted
        else { continue }
        if let copy = Application.read(at: path, signatures: signatures, casks: casks) {
          applications.append(copy)
        }
      }
    }
    var inside: [Application] = []
    for application in applications {
      let (paths, problems) = nestedApplications(in: application.path, limit: nestedLimit)
      unseen += problems
      for path in paths where found[path] == nil {
        if let one = Application.read(at: path, signatures: signatures, casks: casks) {
          inside.append(one)
        } else if Application.isOne(at: path) {
          unseen.append(FileProblem(path: path, code: EFTYPE))
        }
      }
    }
    return Inventory(
      applications: applications.sorted {
        ($0.name.lowercased(), $0.path) < ($1.name.lowercased(), $1.path)
      },
      unseen: unseen, nested: inside, isComplete: isSearchComplete)
  }

  private static let nestedPlaces = [
    "Applications", "Resources", "SharedSupport", "Library", "Frameworks",
  ]

  /// Applications that lie inside an application, in the places where one is kept. The most that is looked at is
  /// bounded, so that a very large application costs little.
  private static func nestedApplications(in path: String, limit: Int) -> ([String], [FileProblem]) {
    var found: [String] = []
    var problems: [FileProblem] = []
    var visited = 0
    var isCut = false
    func look(in place: String, depth: Int) {
      let folder: Folder
      let names: [String]
      do throws(FileProblem) {
        folder = try Folder(place)
        names = try folder.names()
      } catch {
        if !error.isMissing { problems.append(error) }
        return
      }
      for name in names {
        guard let identity = try? folder.identity(of: name), identity.kind == .folder else {
          continue
        }
        // Only folders count: an application with thousands of files is not a reason to stop.
        visited += 1
        if visited > limit {
          isCut = true
          return
        }
        if name.hasSuffix(".app") {
          found.append("\(place)/\(name)")
        } else if depth < 4 {
          look(in: "\(place)/\(name)", depth: depth + 1)
        }
      }
    }
    for name in nestedPlaces { look(in: "\(path)/Contents/\(name)", depth: 0) }
    if isCut { problems.append(FileProblem(path: path, code: FileProblem.tooMuch)) }
    return (found, problems)
  }

  /// Which application came from which cask: Homebrew keeps a link to each application that it installed.
  private static func casks(in rooms: [String]) -> [String: String] {
    var found: [String: String] = [:]
    for room in rooms {
      guard let folder = try? Folder(room), let tokens = try? folder.names() else { continue }
      for token in tokens where !token.hasPrefix(".") {
        guard let cask = try? folder.folder(token), let versions = try? cask.names() else {
          continue
        }
        for version in versions where !version.hasPrefix(".") {
          guard let content = try? cask.folder(version), let names = try? content.names() else {
            continue
          }
          for name in names where name.hasSuffix(".app") {
            if let target = try? content.target(of: name) { found[target] = "\(room)/\(token)" }
          }
        }
      }
    }
    return found
  }

  package enum Search: Equatable, Sendable {
    case found(Int)
    case none
    case several([String])
  }

  /// Finds an application by its path, its identifier or its whole name. A part of a name finds nothing.
  package func search(_ word: String) -> Search {
    let wanted = word.count > 1 && word.hasSuffix("/") ? String(word.dropLast()) : word
    let folded = wanted.lowercased()
    let tests: [(Application) -> Bool] = [
      { $0.path == wanted },
      { $0.identifier?.folded == folded },
      { $0.name.lowercased() == folded || $0.name.lowercased() + ".app" == folded },
    ]
    for test in tests {
      let matches = applications.indices.filter { test(applications[$0]) }
      if matches.count == 1 { return .found(matches[0]) }
      if matches.count > 1 { return .several(matches.map { applications[$0].path }) }
    }
    return .none
  }
}
