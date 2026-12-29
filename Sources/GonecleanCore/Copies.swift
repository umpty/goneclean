import Foundation
import GonecleanFiles

/// Applications that lie where neither Spotlight nor LaunchServices has to know them, such as one that was
/// downloaded and never opened.
package enum Copies {
  private static let deepest = 3
  /// Folders that are one thing to the person, and that macOS may ask about.
  private static let closedPackages: Set<String> = [
    "app", "photoslibrary", "photolibrary", "musiclibrary", "tvlibrary",
  ]

  /// Looks a few folders deep below the roots. It is not complete when a folder was refused or there were too many.
  /// `skipping` are names directly below a root.
  package static func search(
    _ roots: [String], skipping: Set<String> = [], limit: Int = 60_000
  ) -> (paths: [String], isComplete: Bool) {
    var paths: [String] = []
    var isComplete = true
    var visited = 0
    func look(in path: String, depth: Int) {
      let folder: Folder
      let names: [String]
      do throws(FileProblem) {
        folder = try Folder(path)
        names = try folder.names()
      } catch {
        if !error.isMissing, !error.isLink { isComplete = false }
        return
      }
      for name in names where !name.hasPrefix(".") && name != "node_modules" {
        if depth == 0, skipping.contains(name) { continue }
        guard let identity = try? folder.identity(of: name), identity.kind == .folder else {
          continue
        }
        let place = "\(path)/\(name)"
        if name.hasSuffix(".app") {
          paths.append(place)
        } else if depth < deepest, !closedPackages.contains((name as NSString).pathExtension) {
          visited += 1
          guard visited <= limit else {
            isComplete = false
            return
          }
          look(in: place, depth: depth + 1)
        }
      }
    }
    for root in roots { look(in: root, depth: 0) }
    return (paths, isComplete)
  }
}
