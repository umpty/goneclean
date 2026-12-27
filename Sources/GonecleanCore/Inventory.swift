import Foundation
package import GonecleanFiles

/// Every application that is known, because what one of them uses is not taken away with another.
package struct Inventory: Sendable {
  package let applications: [Application]
  /// Folders with applications that could not be read.
  package let unseen: [FileProblem]

  package init(applications: [Application], unseen: [FileProblem] = []) {
    self.applications = applications
    self.unseen = unseen
  }

  private static let deepest = 3

  /// Reads the folders for applications, and the places that something else knows of.
  package static func read(
    _ layout: Layout, signatures: any SignatureReader, elsewhere: [String] = []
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
    let applications = results.compactMap(\.1)
    return Inventory(
      applications: applications.sorted {
        ($0.name.lowercased(), $0.path) < ($1.name.lowercased(), $1.path)
      },
      unseen: unseen)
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
