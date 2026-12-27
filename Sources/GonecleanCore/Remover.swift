package import Foundation
import GonecleanFiles

/// Moves what was chosen to the Trash in one folder, and puts it back.
package struct Remover: Sendable {
  package let layout: Layout
  package let surroundings: any Surroundings
  private let now: @Sendable () -> Date

  private static let record = "goneclean.json"
  private static let longestRecord = 16 << 20

  package init(
    layout: Layout, surroundings: any Surroundings, now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.layout = layout
    self.surroundings = surroundings
    self.now = now
  }

  private var own: String { "Library/Application Support/goneclean" }

  // MARK: Removing

  /// Moves the paths that somebody confirmed. `finding` was made just now and `confirmed` is what was shown, so a
  /// change in between is noticed before anything is moved.
  package func remove(_ finding: Finding, confirmed: [Item]) throws(Refusal) -> Removal {
    try check(finding, confirmed)
    return try carryOut(Subject(finding.application), confirmed)
  }

  /// The same for what an application left behind that is gone already.
  package func remove(_ leftover: Leftover, confirmed: [Item]) throws(Refusal) -> Removal {
    try check(leftover, confirmed)
    return try carryOut(
      Subject(name: leftover.name, identifier: leftover.identifier.text, version: nil), confirmed)
  }

  /// What the removal is remembered as.
  private struct Subject {
    let name: String
    let identifier: String?
    let version: String?

    init(name: String, identifier: String?, version: String?) {
      self.name = name
      self.identifier = identifier
      self.version = version
    }

    init(_ application: Application) {
      self.init(
        name: application.name, identifier: application.identifier?.text,
        version: application.version)
    }
  }

  /// Everything that can be known before the first change. A dry run asks the same.
  package func check(_ finding: Finding, _ confirmed: [Item]) throws(Refusal) {
    if let obstacle = finding.obstacle { throw .obstacle(obstacle) }
    try compare(confirmed, with: finding.items)
    try checkRunning(finding.application.path)
    try checkRights(confirmed)
  }

  package func check(_ leftover: Leftover, _ confirmed: [Item]) throws(Refusal) {
    try compare(confirmed, with: leftover.items)
    try checkRights(confirmed)
  }

  private func compare(_ confirmed: [Item], with items: [Item]) throws(Refusal) {
    guard !confirmed.isEmpty else { throw .nothingChosen }
    let fresh = Dictionary(
      items.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
    for item in confirmed {
      guard let now = fresh[item.path] else { throw .changed(item.path) }
      if case .kept = now.standing { throw .notInList(item.path) }
      guard now.identity == item.identity else { throw .changed(item.path) }
    }
  }

  private func checkRights(_ confirmed: [Item]) throws(Refusal) {
    do throws(FileProblem) {
      let disk = try Folder("\(layout.home)/Library").identity().device
      for item in confirmed {
        guard item.identity.device == disk else { throw FileProblem(path: item.path, code: EXDEV) }
        let parent = try Folder(Self.split(item.path).parent)
        // A folder that goes to another one has to be changed itself, because it knows where it is.
        var isOpen = item.identity.kind != .folder || item.identity.owner == getuid()
        if !isOpen { isOpen = try Folder(item.path).mayChange() }
        guard parent.mayChange(), isOpen else { throw FileProblem(path: item.path, code: EACCES) }
      }
    } catch {
      if error.code == EXDEV { throw .otherDisk(error.path) }
      if error.code == EACCES { throw .needsAdministrator(error.path) }
      throw .failed(error.description)
    }
  }

  private func carryOut(_ subject: Subject, _ confirmed: [Item]) throws(Refusal) -> Removal {
    let home: Folder
    let stage: Folder
    let id = UUID()
    do throws(FileProblem) {
      home = try Folder(layout.home)
      stage = try home.making(
        "\(own)/removing/\(id.uuidString)/\(folderName(subject.name))")
    } catch {
      throw .failed(error.description)
    }

    // Data first and the application last: if this ends in the middle, the application is still there.
    let ordered =
      confirmed.filter { $0.kind != .application } + confirmed.filter { $0.kind == .application }
    var removal: Removal
    do {
      removal = Removal(
        format: Removal.format, id: id, date: now(), name: subject.name,
        identifier: subject.identifier, version: subject.version,
        state: .moving,
        entries: ordered.map {
          .init(path: $0.path, kind: $0.kind, identity: $0.identity, job: nil)
        },
        folder: stage.path, folderIdentity: try stage.identity())
      try remember(removal)
    } catch {
      clear(stage.path)
      throw .failed("\(error)")
    }

    do {
      for index in removal.entries.indices {
        let entry = removal.entries[index]
        if entry.kind == .agent, let label = label(of: entry), surroundings.end(job: label) {
          removal.entries[index].job = label
          try remember(removal)
        }
        try move(entry, into: stage)
      }
      try stage.write(try removal.data(), as: Self.record)
      removal.folder = try surroundings.trash(stage.path)
      removal.state = .removed
      try remember(removal)
    } catch {
      let text = "\(error)"
      do { try moveBack(removal, from: removal.folder) } catch { throw .stuck(text, id) }
      settle(removal)
      forget(removal)
      throw error as? Refusal ?? .failed(text)
    }
    clear("\(layout.home)/\(own)/removing/\(id.uuidString)")
    if removal.entries.contains(where: { $0.kind == .settings }) { surroundings.forgetSettings() }
    return removal
  }

  /// Things that are still at their old place after a removal, because something made them again.
  package func remaining(of removal: Removal) -> [String] {
    removal.entries.map(\.path).filter { exists($0) }
  }

  private func checkRunning(_ path: String) throws(Refusal) {
    let running = surroundings.programs(inside: path).filter { !$0.isOfMacOS }
    guard running.isEmpty else {
      let names = Set(running.map { ($0.path as NSString).lastPathComponent })
      throw .running(names.sorted())
    }
  }

  private func folderName(_ name: String) -> String {
    let date = now().formatted(
      .verbatim(
        "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
        timeZone: .current, calendar: Calendar(identifier: .gregorian)))
    return "\(name.replacing(":", with: "-").prefix(60)) \(date)"
  }

  private func label(of entry: Removal.Entry) -> String? {
    let (parent, name) = Self.split(entry.path)
    return (try? Folder(parent).read(name, limit: 1 << 20)).flatMap(Job.init)?.label
  }

  /// Moves one thing, and looks afterwards whether it was the one that was meant.
  private func move(_ entry: Removal.Entry, into stage: Folder) throws {
    let (parent, name) = Self.split(entry.path)
    let from = try Folder(parent)
    let to = try stage.making(String(parent.dropFirst()))
    guard try from.identity(of: name) == entry.identity else { throw Refusal.changed(entry.path) }
    try from.move(name, to: to, as: name)
    guard try to.identity(of: name) == entry.identity else {
      try to.move(name, to: from, as: name)
      throw Refusal.changed(entry.path)
    }
  }

  // MARK: Putting back

  /// Puts everything back, or nothing. What was made at an old place in the meantime is never replaced.
  package func putBack(_ removal: Removal) throws(Refusal) -> Removal {
    guard removal.format <= Removal.format else { throw .newer }
    guard removal.state != .putBack else { throw .alreadyBack }
    let folder = try locate(removal)
    var occupied: [String] = []
    for entry in removal.entries {
      guard Self.isWhole(entry.path) else { throw .notInList(entry.path) }
      let (parent, name) = Self.split(entry.path)
      let there: FileIdentity?
      do throws(FileProblem) { there = try Folder(parent).identity(of: name) } catch {
        guard error.isMissing else { throw .failed(error.description) }
        there = nil
      }
      let kept: FileIdentity?
      do throws(FileProblem) { kept = try Folder(folder + parent).identity(of: name) } catch {
        guard error.isMissing else { throw .failed(error.description) }
        kept = nil
      }
      // After a crash some things never left.
      if there == entry.identity { continue }
      guard kept == entry.identity else { throw .gone(folder + entry.path) }
      if there != nil { occupied.append(entry.path) }
    }
    guard occupied.isEmpty else { throw .occupied(occupied) }

    var moved: [Removal.Entry] = []
    do {
      for entry in removal.entries.reversed() where try moveBack(entry, from: folder) {
        moved.append(entry)
      }
    } catch {
      let text = "\(error)"
      do {
        let stage = try Folder(folder)
        for entry in moved { try move(entry, into: stage) }
      } catch { throw .stuck(text, removal.id) }
      throw .failed(text)
    }
    settle(removal)
    var done = removal
    done.state = .putBack
    do { try remember(done) } catch { throw .failed("\(error)") }
    clear(folder, removal.entries)
    clear("\(layout.home)/\(own)/removing/\(removal.id.uuidString)")
    return done
  }

  /// Whether it can still be put back, as far as the Trash can be read.
  package func isThere(_ removal: Removal) -> Bool { (try? locate(removal)) != nil }

  /// Where the folder is now: in the Trash, or still at the place where it was filled.
  private func locate(_ removal: Removal) throws(Refusal) -> String {
    var places = [removal.folder]
    let name = (removal.folder as NSString).lastPathComponent
    places.append("\(layout.home)/\(own)/removing/\(removal.id.uuidString)/\(name)")
    places.append("\(layout.home)/.Trash/\(name)")
    var refused: FileProblem?
    for place in places {
      do throws(FileProblem) {
        let identity = try Folder(place).identity()
        if identity == removal.folderIdentity { return place }
      } catch {
        if !error.isMissing { refused = error }
      }
    }
    if let refused { throw .failed(refused.description) }
    throw .gone(removal.folder)
  }

  /// Says whether there was something to move.
  private func moveBack(_ entry: Removal.Entry, from folder: String) throws -> Bool {
    let (parent, name) = Self.split(entry.path)
    let from: Folder
    do throws(FileProblem) {
      from = try Folder(folder + parent)
      _ = try from.identity(of: name)
    } catch {
      if error.isMissing { return false }
      throw error
    }
    let to: Folder
    do throws(FileProblem) { to = try Folder(parent) } catch {
      guard error.isMissing else { throw error }
      to = try Folder("/").making(String(parent.dropFirst()))
    }
    guard try from.identity(of: name) == entry.identity else {
      throw Refusal.changed(folder + entry.path)
    }
    try from.move(name, to: to, as: name)
    return true
  }

  private func moveBack(_ removal: Removal, from folder: String) throws {
    for entry in removal.entries.reversed() { _ = try moveBack(entry, from: folder) }
  }

  /// What macOS has to know after things are back.
  private func settle(_ removal: Removal) {
    if removal.entries.contains(where: { $0.kind == .settings }) { surroundings.forgetSettings() }
    for entry in removal.entries where entry.kind == .application {
      surroundings.register(entry.path)
    }
    for entry in removal.entries where entry.job != nil {
      _ = surroundings.start(jobAt: entry.path)
    }
  }

  // MARK: Memory

  /// Every removal that is remembered, the newest first, and the files that could not be read.
  package func removals() -> (all: [Removal], broken: [String]) {
    var all: [Removal] = []
    var broken: [String] = []
    guard let folder = try? Folder("\(layout.home)/\(own)/removals"),
      let names = try? folder.names()
    else { return ([], []) }
    for name in names where name.hasSuffix(".json") && !name.hasPrefix(".") {
      if let data = try? folder.read(name, limit: Self.longestRecord),
        let removal = try? Removal.read(data), "\(removal.id.uuidString).json" == name
      {
        all.append(removal)
      } else {
        broken.append("\(folder.path)/\(name)")
      }
    }
    return (all.sorted { $0.date > $1.date }, broken)
  }

  private func remember(_ removal: Removal) throws {
    let folder = try Folder(layout.home).making("\(own)/removals")
    try folder.write(try removal.data(), as: "\(removal.id.uuidString).json")
  }

  private func forget(_ removal: Removal) {
    clear(removal.folder, removal.entries)
    clear("\(layout.home)/\(own)/removing/\(removal.id.uuidString)")
    try? Folder("\(layout.home)/\(own)/removals").removeOwnFile("\(removal.id.uuidString).json")
  }

  /// Takes away the folders that were made for these things, as far as they are empty, and the own record.
  private func clear(_ folder: String, _ entries: [Removal.Entry] = []) {
    var made: Set<String> = []
    for entry in entries {
      var parent = Self.split(entry.path).parent
      while parent != "/", !parent.isEmpty {
        made.insert(folder + parent)
        parent = Self.split(parent).parent
      }
    }
    // The longest path is the deepest one. What is not empty refuses, and stays.
    for path in made.sorted(by: { $0.utf8.count > $1.utf8.count }) {
      try? Folder(Self.split(path).parent).removeEmpty(Self.split(path).name)
    }
    try? Folder(folder).removeOwnFile(Self.record)
    try? Folder(Self.split(folder).parent).removeEmpty(Self.split(folder).name)
  }

  // MARK: Paths

  private func exists(_ path: String) -> Bool {
    let (parent, name) = Self.split(path)
    return (try? Folder(parent).identity(of: name)) != nil
  }

  private static func isWhole(_ path: String) -> Bool {
    path.hasPrefix("/")
      && path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        .allSatisfy { Folder.isName(String($0)) }
      && path.dropFirst().contains("/")
  }

  private static func split(_ path: String) -> (parent: String, name: String) {
    ((path as NSString).deletingLastPathComponent, (path as NSString).lastPathComponent)
  }
}
