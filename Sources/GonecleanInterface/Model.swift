package import AppKit
package import GonecleanCore
package import GonecleanFiles
import Observation

/// What the window shows, and what happens when something in it is used.
@Observable
package final class Model {
  package enum Page: String, CaseIterable, Identifiable {
    case applications = "Applications"
    case leftovers = "Leftovers"
    case builtIn = "macOS"
    case removed = "Removed"
    package var id: String { rawValue }
  }

  package enum Order: String, CaseIterable, Identifiable {
    case name = "Name"
    case size = "Size"
    case used = "Last Used"
    package var id: String { rawValue }
  }

  package struct Row: Identifiable {
    package let application: Application
    package var lastUse: Date?
    package var size: Measure?
    package var id: String { application.path }
  }

  /// Things with a check box, and the sizes of them as far as they are known.
  package struct Choice {
    package let items: [Item]
    package var isChosen: Set<String>
    package var sizes: [String: Measure] = [:]

    init(_ items: [Item], chosen standing: Item.Standing) {
      self.items = items
      isChosen = Set(items.filter { $0.standing == standing && !$0.hasDocuments }.map(\.path))
    }

    package var confirmed: [Item] { items.filter { isChosen.contains($0.path) } }

    /// The space of what is chosen, once all of it is known.
    package var size: Measure? {
      let known = confirmed.compactMap { sizes[$0.path] }
      return known.count == confirmed.count ? known.reduce(Measure(), +) : nil
    }
  }

  package struct Gone: Identifiable {
    package let removal: Removal
    package let availability: Remover.Availability
    package var isThere: Bool { availability == .there }
    package var id: UUID { removal.id }
  }

  package var page = Page.applications { didSet { if page != oldValue { open() } } }
  package var order = Order.name
  package var search = ""
  package var selection: String? {
    didSet { if selection != oldValue { open() } }
  }
  package var chosenLeftover: String? {
    didSet { if chosenLeftover != oldValue { open() } }
  }
  package var chosenBuiltIn: String? {
    didSet { if chosenBuiltIn != oldValue { open() } }
  }
  package var chosenRemoval: UUID? { didSet { problem = nil } }

  package private(set) var rows: [Row]?
  package private(set) var gone: [Gone] = []
  package private(set) var finding: Finding?
  package private(set) var leftovers: [Leftover]?
  package private(set) var choice: Choice?
  package private(set) var builtIn: [Application]?
  package private(set) var presence: Presence?
  package private(set) var hasFullAccess = true
  /// What is happening now, such as `Moving to the Trash`.
  package private(set) var work: String?
  package private(set) var problem: String?
  /// Whether the way out of the problem is to quit the application.
  package private(set) var canQuit = false

  private let desk: any Desk
  private var inventory: Inventory?
  private var opening: Task<Void, Never>?
  private var measuring: Task<Void, Never>?

  package init(desk: any Desk) { self.desk = desk }

  package var home: String { desk.home }

  package var shown: [Row] {
    let words = search.trimmingCharacters(in: .whitespaces)
    let found = (rows ?? []).filter {
      words.isEmpty || $0.application.name.localizedCaseInsensitiveContains(words)
        || $0.application.identifier?.text.localizedCaseInsensitiveContains(words) == true
    }
    return switch order {
    case .name: found
    case .size: found.sorted { ($0.size?.bytes ?? -1) > ($1.size?.bytes ?? -1) }
    case .used: found.sorted { ($0.lastUse ?? .distantPast) < ($1.lastUse ?? .distantPast) }
    }
  }

  package var isBusy: Bool { work != nil }

  package var canRemove: Bool {
    !isBusy && choice?.confirmed.isEmpty == false
      && (page == .applications && finding != nil && finding?.obstacle == nil
        || page == .leftovers && leftover != nil)
  }

  package var leftover: Leftover? { leftovers?.first { $0.id == chosenLeftover } }

  package var builtInApplication: Application? { builtIn?.first { $0.path == chosenBuiltIn } }

  package var removal: Gone? { gone.first { $0.id == chosenRemoval } }

  package var canPutBack: Bool { page == .removed && !isBusy && removal?.isThere == true }

  // MARK: Reading

  package func refresh() async {
    measuring?.cancel()
    hasFullAccess = await desk.hasFullAccess()
    let inventory = await desk.inventory()
    self.inventory = inventory
    var fresh: [Row] = []
    for application in inventory.applications
    where application.source != .macOS && desk.isShown(application) {
      let old = rows?.first { $0.id == application.path }
      fresh.append(
        Row(
          application: application, lastUse: await desk.lastUse(of: application.path),
          size: old?.size))
    }
    rows = fresh
    builtIn = inventory.applications.filter(desk.isBuiltIn)
    await refreshRemovals()
    if let selection, !fresh.contains(where: { $0.id == selection }) { self.selection = nil }
    open()
    leftovers = await desk.leftovers(in: inventory)
    if let chosenLeftover, leftover?.id != chosenLeftover { self.chosenLeftover = nil }
    if page == .leftovers { open() }
    measureAll()
  }

  private func refreshRemovals() async {
    gone = await desk.removals().filter { $0.removal.state != .putBack }.map {
      Gone(removal: $0.removal, availability: $0.availability)
    }
    if let chosenRemoval, !gone.contains(where: { $0.id == chosenRemoval }) {
      self.chosenRemoval = nil
    }
  }

  /// Reads what is selected on this page.
  private func open() {
    opening?.cancel()
    problem = nil
    canQuit = false
    switch page {
    case .removed: return
    case .builtIn:
      presence = nil
      guard let application = builtInApplication else { return }
      opening = Task { [desk] in
        let found = await desk.presence(of: application)
        if !Task.isCancelled { presence = found }
      }
    case .leftovers:
      choice = leftover.map { Choice($0.items, chosen: .offered) }
      opening = Task { await measureChoice() }
    case .applications:
      guard let inventory, let row = rows?.first(where: { $0.id == selection }) else {
        finding = nil
        choice = nil
        return
      }
      if finding?.application.path != selection {
        finding = nil
        choice = nil
      }
      opening = Task { [desk] in
        let found = await desk.find(row.application, in: inventory)
        if Task.isCancelled { return }
        finding = found
        choice = Choice(found.items, chosen: .chosen)
        await measureChoice()
      }
    }
  }

  private func measureChoice() async {
    for item in choice?.items ?? [] {
      let measure = await size(of: item)
      if Task.isCancelled { return }
      choice?.sizes[item.path] = measure
    }
  }

  private func size(of item: Item) async -> Measure {
    // Looking into the container of another program makes macOS ask for permission.
    if !hasFullAccess, [.container, .sharedContainer].contains(item.kind) {
      return Measure(unread: 1)
    }
    return await desk.measure(item.path)
  }

  /// One after the other, so that the Mac stays free for its user.
  private func measureAll() {
    guard let inventory else { return }
    let applications = (rows ?? []).filter { $0.size == nil }.map(\.application)
    measuring = Task { [desk] in
      for application in applications {
        let finding = await desk.find(application, in: inventory)
        var whole = Measure()
        for item in finding.items where item.standing == .chosen || item.kind == .application {
          if Task.isCancelled { return }
          whole = whole + (await size(of: item))
        }
        if Task.isCancelled { return }
        if let index = rows?.firstIndex(where: { $0.id == application.path }) {
          rows?[index].size = whole
        }
      }
    }
  }

  // MARK: Choosing

  package func isChosen(_ item: Item) -> Bool { choice?.isChosen.contains(item.path) == true }

  package func choose(_ item: Item, _ isOn: Bool) {
    guard !isBusy else { return }
    if case .kept = item.standing { return }
    if isOn { choice?.isChosen.insert(item.path) } else { choice?.isChosen.remove(item.path) }
  }

  // MARK: Doing

  package func remove() async {
    guard canRemove, let confirmed = choice?.confirmed else { return }
    measuring?.cancel()
    work = "Moving to the Trash"
    problem = nil
    canQuit = false
    do {
      let removal: Removal
      if page == .leftovers, let leftover {
        removal = try await desk.remove(leftover, confirmed: confirmed)
      } else if let finding {
        removal = try await desk.remove(finding.application, confirmed: confirmed)
      } else {
        work = nil
        return
      }
      work = nil
      let start = page
      await refresh()
      chosenRemoval = removal.id
      // Somebody who went to another page in the meantime stays there.
      if page == start { page = .removed }
      warn(removal)
    } catch {
      work = nil
      await refresh()
      report(error)
    }
  }

  /// Takes the selected application of macOS out of sight, or brings back what was there.
  package func setHidden(_ isHidden: Bool) async {
    guard page == .builtIn, !isBusy, let application = builtInApplication else { return }
    work = isHidden ? "Hiding" : "Showing"
    problem = nil
    do {
      presence = try await isHidden ? desk.hide(application) : desk.show(application)
      work = nil
    } catch {
      work = nil
      presence = await desk.presence(of: application)
      report(error)
    }
  }

  package func quit() async {
    guard let application = finding?.application, !isBusy else { return }
    work = "Quitting"
    problem = nil
    canQuit = false
    let isDone = await desk.quit(application)
    work = nil
    if !isDone {
      problem = "\(Words.plain(application.name)) did not quit"
      canQuit = true
    }
  }

  package func putBack() async {
    guard canPutBack, let removal else { return }
    work = "Putting back"
    problem = nil
    do {
      let done = try await desk.putBack(removal.removal)
      work = nil
      await refresh()
      if let path = done.entries.first(where: { $0.kind == .application })?.path {
        selection = path
        if page == .removed { page = .applications }
      } else {
        chosenLeftover = done.identifier
        if page == .removed { page = .leftovers }
      }
      warn(done)
    } catch {
      work = nil
      await refreshRemovals()
      report(error)
    }
  }

  private func warn(_ removal: Removal) {
    guard let warning = removal.warnings?.first else { return }
    problem = warning.prefix(1).uppercased() + warning.dropFirst()
  }

  private func report(_ error: any Error) {
    opening?.cancel()
    let text = "\(error)"
    problem = text.prefix(1).uppercased() + text.dropFirst()
    if case .running = error as? Refusal { canQuit = true }
  }

  package func icon(of path: String) -> NSImage { desk.icon(of: path) }
  package func reveal(_ path: String) { desk.reveal(path) }
  package func openAccessSettings() { desk.openAccessSettings() }
  package func openLoginItemsSettings() { desk.openLoginItemsSettings() }
}
