import Foundation
import GonecleanFiles
import Synchronization

/// Applications that lie where neither Spotlight nor LaunchServices has to know them, such as one that was
/// downloaded and never opened.
package enum Copies {
  private static let deepest = 3

  /// Runs a search beside this thread. macOS holds back a program for as long as its question about a folder is not
  /// answered, so after the given time the search counts as not complete, with what was found until then.
  package static func within(
    _ seconds: Double,
    _ search: @escaping @Sendable (_ found: (String) -> Void) -> Bool
  ) -> (paths: [String], isComplete: Bool) {
    let paths = Found()
    let done = DispatchSemaphore(value: 0)
    // A thread of its own: a shared queue that is full would let the time pass before the search began.
    Thread.detachNewThread {
      let isComplete = search { paths.add($0) }
      paths.finish(isComplete)
      done.signal()
    }
    _ = done.wait(timeout: .now() + seconds)
    return paths.now()
  }

  private final class Found: Sendable {
    private let state = Mutex<(paths: [String], isComplete: Bool)>(([], false))
    func add(_ path: String) { state.withLock { $0.paths.append(path) } }
    func finish(_ isComplete: Bool) { state.withLock { $0.isComplete = isComplete } }
    func now() -> (paths: [String], isComplete: Bool) { state.withLock { $0 } }
  }
  /// Folders that are one thing to the person, and that macOS may ask about.
  private static let closedPackages: Set<String> = [
    "app", "photoslibrary", "photolibrary", "musiclibrary", "tvlibrary",
  ]

  /// Looks a few folders deep below the roots. It is not complete when a folder was refused or there were too many.
  /// `skipping` are names directly below a root.
  package static func search(
    _ roots: [String], skipping: Set<String> = [], limit: Int = 60_000,
    found: (String) -> Void = { _ in }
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
          found(place)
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
