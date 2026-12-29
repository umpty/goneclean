package import Foundation
package import GonecleanFiles

/// One removal, as it is remembered on the disk. It is written before the first change and says enough to undo it.
/// A job of launchd that was ended on the way and has to run again, by the file that starts it.
package struct Restart: Codable, Equatable, Sendable {
  package let label: String
  package let path: String

  package init(label: String, path: String) {
    self.label = label
    self.path = path
  }
}

/// What came of asking an application to quit.
package struct Quit: Sendable {
  package let isDone: Bool
  /// The jobs that ran and were ended first, so that they do not start it again.
  package let ended: [Restart]

  package init(isDone: Bool, ended: [Restart]) {
    self.isDone = isDone
    self.ended = ended
  }
}

package struct Removal: Codable, Sendable, Identifiable {
  package enum State: String, Codable, Sendable {
    /// Begun and not finished. After a crash some of it is moved.
    case moving
    case removed
    case putBack
  }

  package struct Entry: Codable, Equatable, Sendable {
    package let path: String
    package let kind: Kind
    package let identity: FileIdentity
    /// The job of launchd that ran, so that it is started again.
    package var job: String?

    package init(path: String, kind: Kind, identity: FileIdentity, job: String?) {
      self.path = path
      self.kind = kind
      self.identity = identity
      self.job = job
    }

    /// The way into a folder, under the whole old path.
    func leaving(to folder: String) -> Move {
      Move(from: path, to: folder + path, identity: identity)
    }
  }

  package static let format = 1

  package let format: Int
  package let id: UUID
  package let date: Date
  package let name: String
  package let identifier: String?
  package let version: String?
  package var state: State
  package var entries: [Entry]
  /// The folder that holds everything. In it each thing has its whole old path.
  package var folder: String
  package var folderIdentity: FileIdentity
  /// What did not follow, although everything is where it belongs.
  package var warnings: [String]?
  /// A second way to the folder, for when its name or its place in the Trash changed.
  package var folderBookmark: Data?
  /// What the folders on the way to each old place were like, for the ones that have to be made again.
  package var parents: [String: FolderFacts]?
  /// Jobs inside the application that were ended so that it could quit, and run again when it is back.
  package var restarts: [Restart]?

  package init(
    format: Int, id: UUID, date: Date, name: String, identifier: String?, version: String?,
    state: State, entries: [Entry], folder: String, folderIdentity: FileIdentity
  ) {
    self.format = format
    self.id = id
    self.date = date
    self.name = name
    self.identifier = identifier
    self.version = version
    self.state = state
    self.entries = entries
    self.folder = folder
    self.folderIdentity = folderIdentity
  }

  /// Enough of the identifier to type.
  package var shortName: String { String(id.uuidString.lowercased().prefix(8)) }

  package static func read(_ data: Data) throws -> Removal {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(Removal.self, from: data)
  }

  package func data() throws -> Data {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(self)
  }
}

/// A program that runs, and lies in an application.
package struct RunningProgram: Equatable, Sendable {
  package let process: Int32
  package let path: String

  package init(process: Int32, path: String) {
    self.process = process
    self.path = path
  }

  /// Extensions and services are started and ended by macOS, and do not hold an application back.
  package var isOfMacOS: Bool { path.contains(".appex/") || path.contains(".xpc/") }
}

/// What macOS does during a removal.
package protocol Surroundings: Sendable {
  func programs(inside path: String) -> [RunningProgram]
  /// Moves a folder to the Trash and says where it is now.
  func trash(_ path: String) throws -> String
  /// Ends a job of launchd, and says whether it was there.
  func end(job label: String) -> Bool
  /// The process of a job of launchd, while it runs.
  func process(ofJob label: String) -> Int32?
  /// Starts a job of launchd again.
  func start(jobAt path: String) -> Bool
  /// Tells macOS that settings on the disk are not the ones that it remembers.
  /// Says whether that is certain.
  func forgetSettings() -> Bool
  func register(_ application: String)
  /// Asks for the password of an administrator, for exactly these moves.
  /// Says which services of the errand were ended, by the place that they were at.
  func moveAsAdministrator(_ errand: Errand) throws -> [String]
}

/// Why nothing was removed or put back.
package enum Refusal: Error, Equatable, Sendable, CustomStringConvertible {
  case obstacle(Finding.Obstacle)
  case running([String])
  case notInList(String)
  case changed(String)
  case otherDisk(String)
  case noAdministrator
  case nothingChosen
  case failed(String)
  /// It failed, and not everything could be moved back. The removal is remembered and can be put back later.
  case stuck(String, UUID)
  case occupied([String])
  case gone(String)
  /// macOS does not let this program read the folder, which is not the same as the folder not being there.
  case unreadable(String)
  case alreadyBack
  case newer

  package var description: String {
    func list(_ paths: [String]) -> String {
      paths.map(Words.plain).joined(separator: ", ")
    }
    return switch self {
    case .obstacle(let obstacle): Words.obstacle(obstacle)
    case .running(let names): "\(list(names)) still runs, quit it first"
    case .notInList(let path): "\(Words.plain(path)) is not in the list of what may go"
    case .changed(let path):
      "\(Words.plain(path)) changed since the list was made. Nothing was changed"
    case .otherDisk(let path): "\(Words.plain(path)) is on another disk"
    case .noAdministrator: "no administrator allowed it. Nothing was changed"
    case .nothingChosen: "nothing is chosen"
    case .failed(let text): "\(Words.plain(text)). Nothing was changed"
    case .stuck(let text, let id):
      "\(Words.plain(text)), and not everything could be moved back. goneclean put-back \(id) tries again"
    case .occupied(let paths): "something else is there now: \(list(paths)). Nothing was changed"
    case .gone(let path): "\(Words.plain(path)) is not found in the Trash. Nothing was changed"
    case .unreadable(let path):
      "macOS does not let goneclean read \(Words.plain(path)), so nothing was put back. Turn on Full Disk Access for goneclean in System Settings, Privacy & Security, or move the folder out of the Trash yourself. Nothing was changed"
    case .alreadyBack: "it was put back already"
    case .newer: "a newer goneclean removed it, use that one"
    }
  }
}
