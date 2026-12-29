package import Foundation
import GonecleanFiles

/// Moves what was chosen to the Trash in one folder, and puts it back.
package struct Remover: Sendable {
  package let layout: Layout
  package let surroundings: any Surroundings
  private let now: @Sendable () -> Date

  private static let remembers =
    "macOS may still remember other settings, log out once before you open it"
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
  /// `ended` are the jobs that were ended to let the application quit. They run again, whatever comes of this.
  package func remove(
    _ finding: Finding, confirmed: [Item], ended: [Restart] = []
  ) throws(Refusal) -> Removal {
    do { try check(finding, confirmed) } catch {
      restart(ended)
      throw error
    }
    return try carryOut(Subject(finding.application), confirmed, ended: ended)
  }

  /// Starts jobs again that were ended so that an application could quit.
  package func restart(_ ended: [Restart]) {
    for job in ended { _ = surroundings.start(jobAt: job.path) }
  }

  /// The same for what an application left behind that is gone already.
  package func remove(_ leftover: Leftover, confirmed: [Item]) throws(Refusal) -> Removal {
    try check(leftover, confirmed)
    return try carryOut(
      Subject(name: leftover.name, identifier: leftover.identifier.text, version: nil), confirmed,
      ended: [])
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
  /// `isQuitting` says that the application is asked to quit later, so that it may still run.
  package func check(
    _ finding: Finding, _ confirmed: [Item], isQuitting: Bool = false
  ) throws(Refusal) {
    if let obstacle = finding.obstacle { throw .obstacle(obstacle) }
    try compare(confirmed, with: finding.items)
    if !isQuitting { try checkRunning(finding.application.path, confirmed) }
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
      if let other = confirmed.first(where: { $0.identity.device != disk }) {
        throw FileProblem(path: other.path, code: EXDEV)
      }
    } catch {
      if error.code == EXDEV { throw .otherDisk(error.path) }
      throw .failed(error.description)
    }
  }

  /// A removal whose record is written and in which nothing has moved yet.
  package struct Pending: Sendable {
    fileprivate let removal: Removal
    fileprivate let stage: Folder
    fileprivate let jobs: [Restart]
  }

  private func carryOut(
    _ subject: Subject, _ confirmed: [Item], ended: [Restart]
  ) throws(Refusal) -> Removal {
    let pending: Pending
    do { pending = try prepare(subject, confirmed, ended: ended) } catch {
      restart(ended)
      throw error
    }
    return try perform(pending)
  }

  /// Writes the record, and does nothing else. `jobs` are the jobs that will be ended by the caller next, so that
  /// the record knows about them before they are.
  package func begin(
    _ finding: Finding, confirmed: [Item], jobs: [Restart]
  ) throws(Refusal) -> Pending {
    try check(finding, confirmed, isQuitting: true)
    return try prepare(Subject(finding.application), confirmed, ended: jobs)
  }

  /// Takes back everything that `begin` did: the jobs run again and the record goes.
  package func abandon(_ pending: Pending) {
    restart(pending.jobs)
    forget(pending.removal)
    clear(pending.stage.path)
    clear("\(layout.home)/\(own)/removing/\(pending.removal.id.uuidString)")
  }

  /// Moves everything, after the application was asked to quit.
  package func perform(_ pending: Pending, of finding: Finding) throws(Refusal) -> Removal {
    do {
      try checkRunning(
        finding.application.path,
        finding.items.filter { pending.removal.entries.map(\.path).contains($0.path) })
    } catch {
      abandon(pending)
      throw error
    }
    return try perform(pending)
  }

  private func prepare(
    _ subject: Subject, _ confirmed: [Item], ended: [Restart]
  ) throws(Refusal) -> Pending {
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
      removal.parents = Self.parents(of: ordered.map(\.path))
      removal.restarts = ended.isEmpty ? nil : ended
      try remember(removal)
    } catch {
      clear(stage.path)
      clear("\(layout.home)/\(own)/removing/\(id.uuidString)")
      throw .failed("\(error)")
    }
    return Pending(removal: removal, stage: stage, jobs: ended)
  }

  private func perform(_ pending: Pending) throws(Refusal) -> Removal {
    var removal = pending.removal
    let stage = pending.stage
    let id = removal.id
    do {
      for index in removal.entries.indices {
        let entry = removal.entries[index]
        if entry.kind == .agent, let label = label(at: entry.path), surroundings.end(job: label) {
          removal.entries[index].job = label
        }
      }
      try remember(removal)
      let stopped = try carry(removal.entries.map { $0.leaving(to: stage.path) }, removal)
      for index in removal.entries.indices where stopped.contains(removal.entries[index].path) {
        removal.entries[index].job = label(at: stage.path + removal.entries[index].path)
      }
      do {
        try stage.write(try removal.data(), as: Self.record)
        removal.folder = try surroundings.trash(stage.path)
        removal.folderBookmark = try? URL(filePath: removal.folder).bookmarkData()
        removal.state = .removed
        try remember(removal)
      } catch {
        let back = removal.entries.reversed().map { $0.leaving(to: removal.folder).reversed }
        do { try carry(back, removal) } catch let second {
          throw Refusal.stuck("\(error), \(second)", id)
        }
        throw error
      }
    } catch {
      if let refusal = error as? Refusal, case .stuck = refusal { throw refusal }
      settle(removal)
      forget(removal)
      throw error as? Refusal ?? .failed("\(error)")
    }
    clear("\(layout.home)/\(own)/removing/\(id.uuidString)")
    if removal.entries.contains(where: { $0.kind == .settings }), !surroundings.forgetSettings() {
      removal.warnings = [Self.remembers]
    }
    return removal
  }

  /// What the folders on the way to these paths are like now.
  private static func parents(of paths: [String]) -> [String: FolderFacts] {
    var found: [String: FolderFacts] = [:]
    for path in paths {
      var parent = split(path).parent
      while parent.count > 1, found[parent] == nil {
        if let facts = try? Folder(parent).facts() { found[parent] = facts }
        parent = split(parent).parent
      }
    }
    return found
  }

  /// Things that are still at their old place after a removal, because something made them again.
  package func remaining(of removal: Removal) -> [String] {
    removal.entries.map(\.path).filter { exists($0) }
  }

  /// The agents that go along are ended on the way, so they hold nothing back.
  private func checkRunning(_ path: String, _ confirmed: [Item]) throws(Refusal) {
    let agents = jobProcesses(confirmed)
    let running = surroundings.programs(inside: path).filter {
      !$0.isOfMacOS && !agents.contains($0.process)
    }
    guard running.isEmpty else {
      let names = Set(running.map { ($0.path as NSString).lastPathComponent })
      throw .running(names.sorted())
    }
  }

  /// The processes of the jobs that go along: agents of the user and services of root.
  package func jobProcesses(_ confirmed: [Item]) -> [Int32] {
    confirmed.filter { $0.kind == .agent || $0.kind == .daemon }.compactMap { label(at: $0.path) }
      .compactMap(surroundings.process)
  }

  private func folderName(_ name: String) -> String {
    let date = now().formatted(
      .verbatim(
        "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
        timeZone: .current, calendar: Calendar(identifier: .gregorian)))
    return "\(name.replacing(":", with: "-").prefix(60)) \(date)"
  }

  private func label(at path: String) -> String? {
    let (parent, name) = Self.split(path)
    return (try? Folder(parent).read(name, limit: 1 << 20)).flatMap(Job.init)?.label
  }

  /// Renames all of these or none. What needs an administrator comes last: when nobody gives the password, only
  /// things that need none have to go back.
  @discardableResult
  private func carry(_ moves: [Move], _ removal: Removal) throws -> [String] {
    var done: [Move] = []
    var stopped: [String] = []
    let closed = moves.filter(\.needsAdministrator)
    do {
      for move in moves where !closed.contains(move) {
        try move.perform()
        done.append(move)
      }
      guard !closed.isEmpty else { return [] }
      // What the administrator would make here would belong to him, and could not be read or cleared later.
      for move in closed where move.to.hasPrefix("\(layout.home)/\(own)/") {
        _ = try Folder(layout.home).making(
          String(Move.split(move.to).parent.dropFirst(layout.home.count + 1)))
      }
      // Only a service that ran before runs again afterwards.
      let starting = removal.entries.filter {
        $0.job != nil && Self.split($0.path).parent.hasSuffix("/LaunchDaemons")
      }.map(\.path)
      stopped = try surroundings.moveAsAdministrator(
        Errand(home: layout.home, moves: closed, starting: starting))
      // What somebody else says that he did is not believed.
      for move in closed {
        let (parent, name) = Move.split(move.to)
        guard try Folder(parent).identity(of: name) == move.identity else {
          throw Refusal.changed(move.from)
        }
      }
      return stopped
    } catch {
      do { for move in done.reversed() { try move.reversed.perform() } } catch let second {
        throw Refusal.stuck("\(error), \(second)", removal.id)
      }
      // The administrator does all or nothing. When it became something in between, that has to be said.
      for move in closed {
        let (parent, name) = Move.split(move.from)
        guard (try? Folder(parent).identity(of: name)) == move.identity else {
          throw Refusal.stuck("\(error), \(move.from) is not where it was", removal.id)
        }
      }
      throw error
    }
  }

  // MARK: Putting back

  /// Puts everything back, or nothing. What was made at an old place in the meantime is never replaced.
  package func putBack(_ removal: Removal) throws(Refusal) -> Removal {
    guard removal.format <= Removal.format else { throw .newer }
    guard removal.state != .putBack else { throw .alreadyBack }
    let folder = try locate(removal)
    var occupied: [String] = []
    var coming: [Move] = []
    for entry in removal.entries {
      guard Errand.isWhole(entry.path) else { throw .notInList(entry.path) }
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
      coming.append(entry.leaving(to: folder).reversed.like(removal.parents))
    }
    guard occupied.isEmpty else { throw .occupied(occupied) }

    let warnings: [String]
    do {
      warnings = try bringBack(coming, removal)
    } catch {
      throw error as? Refusal ?? .failed("\(error)")
    }
    var done = removal
    done.state = .putBack
    done.warnings = warnings.isEmpty ? nil : warnings
    do { try remember(done) } catch { throw .failed("\(error)") }
    clear(folder, removal.entries)
    clear("\(layout.home)/\(own)/removing/\(removal.id.uuidString)")
    return done
  }

  /// Settings come first and the application last. One that is opened before macOS reads its settings again would begin
  /// with none, and write those over the ones that are back.
  private func bringBack(_ coming: [Move], _ removal: Removal) throws -> [String] {
    let applications = Set(removal.entries.filter { $0.kind == .application }.map(\.path))
    // The password is asked for once, so what needs it goes together with the application.
    let last = coming.filter { applications.contains($0.to) || $0.needsAdministrator }
    let first = coming.filter { !last.contains($0) }
    guard !last.isEmpty, !first.isEmpty else {
      try carry(coming, removal)
      return settle(removal)
    }
    try carry(first, removal)
    let isForgotten =
      !removal.entries.contains { $0.kind == .settings } || surroundings.forgetSettings()
    do {
      try carry(last, removal)
    } catch {
      do { try carry(first.reversed().map(\.reversed), removal) } catch let second {
        throw Refusal.stuck("\(error), \(second)", removal.id)
      }
      _ = surroundings.forgetSettings()
      throw error
    }
    return (isForgotten ? [] : [Self.remembers]) + follow(removal)
  }

  /// Whether it can still be put back, as far as the Trash can be read.
  package func isThere(_ removal: Removal) -> Bool { availability(of: removal) == .there }

  /// Where the removal is. A Trash that cannot be read is not a Trash that is empty.
  package enum Availability: Equatable, Sendable { case there, notFound, unreadable }

  package func availability(of removal: Removal) -> Availability {
    do { _ = try locate(removal) } catch {
      if case .unreadable = error { return .unreadable }
      return .notFound
    }
    return .there
  }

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
    // The Trash may have given it another name, and a bookmark follows a folder that was moved.
    if let trash = try? Folder("\(layout.home)/.Trash"), let names = try? trash.names() {
      for name in names {
        if let identity = try? trash.identity(of: name), identity.kind == .folder,
          identity == removal.folderIdentity
        {
          return "\(layout.home)/.Trash/\(name)"
        }
      }
    }
    if let data = removal.folderBookmark {
      var isStale = false
      if let url = try? URL(
        resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
        bookmarkDataIsStale: &isStale),
        let place = try? url.path(percentEncoded: false).withoutLinks(),
        (try? Folder(place).identity()) == removal.folderIdentity
      {
        return place
      }
    }
    if let refused {
      throw refused.isRefused ? .unreadable(refused.path) : .failed(refused.description)
    }
    throw .gone(removal.folder)
  }

  /// What macOS has to know after things are back.
  @discardableResult
  private func settle(_ removal: Removal) -> [String] {
    var warnings: [String] = []
    if removal.entries.contains(where: { $0.kind == .settings }), !surroundings.forgetSettings() {
      warnings.append(Self.remembers)
    }
    return warnings + follow(removal)
  }

  /// The application is registered and its agents run again.
  private func follow(_ removal: Removal) -> [String] {
    var warnings: [String] = []
    for entry in removal.entries where entry.kind == .application {
      surroundings.register(entry.path)
    }
    for entry in removal.entries {
      // A service of root is started by the administrator, with what came back from him.
      if Self.split(entry.path).parent.hasSuffix("/LaunchDaemons") { continue }
      guard let job = entry.job, !surroundings.start(jobAt: entry.path) else { continue }
      warnings.append("the agent \(Words.plain(job)) starts at the next login")
    }
    for job in removal.restarts ?? [] where !surroundings.start(jobAt: job.path) {
      warnings.append("the agent \(Words.plain(job.label)) starts at the next login")
    }
    return warnings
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

  private static func split(_ path: String) -> (parent: String, name: String) {
    ((path as NSString).deletingLastPathComponent, (path as NSString).lastPathComponent)
  }
}
