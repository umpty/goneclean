import GonecleanCore
import GonecleanFiles
import SwiftUI

/// One application with everything that was found, in groups by what happens to it.
struct DetailView: View {
  let model: Model
  let finding: Finding

  private func items(_ matches: (Item.Standing) -> Bool) -> [Item] {
    finding.items.filter { matches($0.standing) }
  }

  var body: some View {
    VStack(spacing: 0) {
      Head(
        icon: model.icon(of: finding.application.path), name: finding.application.name,
        facts: [
          finding.application.version,
          finding.application.source == .other ? nil : Words.source(finding.application.source),
          finding.application.identifier?.text,
        ].compactMap(\.self))
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: Theme.Space.wide) {
          Group(title: "Belongs to it", items: items { $0 == .chosen }, model)
          Group(title: "May belong to it", items: items { $0 == .offered }, model)
          Group(
            title: "Stays",
            items: items { if case .kept = $0 { true } else { false } }, model)
          Places(
            title: "Has only the same name", places: finding.sameName.map { ($0, nil) }, model)
          Places(
            title: "Not looked at", places: finding.unseen.map { ($0.path, $0.reason) }, model)
        }
        .padding(Theme.Space.large)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      Divider()
      Bar(
        model: model, problem: note,
        state: finding.application.doubt.map { "Only the application is found: \($0)" }
      ) {
        if model.canQuit {
          Button("Quit \(Words.plain(finding.application.name))") { Task { await model.quit() } }
        }
        RemoveButton(model: model)
      }
    }
  }

  private var note: String? {
    if let problem = model.problem { return problem }
    if let obstacle = finding.obstacle {
      return "Cannot be removed: \(Words.obstacle(obstacle))"
    }
    return nil
  }
}

/// How much goes, and the button for it.
private struct RemoveButton: View {
  let model: Model

  var body: some View {
    Text(model.choice?.size.map(Words.size) ?? "").monospacedDigit().foregroundStyle(Color.quiet)
    Button("Move to Trash") { Task { await model.remove() } }
      .keyboardShortcut(.delete, modifiers: .command)
      .buttonStyle(.borderedProminent)
      .disabled(!model.canRemove)
  }
}

/// What one application left behind.
struct LeftoverView: View {
  let model: Model
  let leftover: Leftover

  var body: some View {
    VStack(spacing: 0) {
      Head(
        icon: model.icon(of: leftover.items.first?.path ?? ""), name: leftover.name,
        facts: [leftover.makerNote].compactMap(\.self))
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: Theme.Space.wide) {
          Group(
            title: "Left behind", items: leftover.items.filter { $0.standing == .offered }, model)
          Group(title: "Stays", items: leftover.items.filter { $0.standing != .offered }, model)
        }
        .padding(Theme.Space.large)
      }
      Divider()
      Bar(model: model, problem: model.problem) { RemoveButton(model: model) }
    }
  }
}

struct Head: View {
  let icon: NSImage
  let name: String
  let facts: [String]

  var body: some View {
    HStack(spacing: Theme.Space.medium) {
      Image(nsImage: icon).resizable().frame(width: Theme.Size.head, height: Theme.Size.head)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: Theme.Space.tiny) {
        Text(Words.plain(name)).font(.title2.weight(.semibold)).lineLimit(1)
          .truncationMode(.middle).accessibilityAddTraits(.isHeader)
        HStack(spacing: Theme.Space.medium) {
          ForEach(Array(facts.enumerated()), id: \.offset) {
            Text(Words.plain($0.element)).lineLimit(1).truncationMode(.middle)
          }
        }
        .foregroundStyle(Color.quiet)
      }
      Spacer(minLength: 0)
    }
    .padding(Theme.Space.large)
  }
}

/// Rows with a check box, a place and a size.
private struct Group: View {
  let title: String
  let items: [Item]
  let model: Model

  init(title: String, items: [Item], _ model: Model) {
    self.title = title
    self.items = items
    self.model = model
  }

  var body: some View {
    if !items.isEmpty {
      Plate(title: title) {
        ForEach(items, id: \.path) { item in
          if item.path != items.first?.path { Divider() }
          row(item)
        }
      }
    }
  }

  private func row(_ item: Item) -> some View {
    let isKept = if case .kept = item.standing { true } else { false }
    return HStack(spacing: Theme.Space.small) {
      Toggle(
        Words.kind(item.kind),
        isOn: Binding(get: { model.isChosen(item) }, set: { model.choose(item, $0) })
      )
      .toggleStyle(.checkbox)
      .labelsHidden()
      .disabled(isKept || model.isBusy)
      .frame(width: Theme.Size.check)
      Place(path: item.path, title: Words.kind(item.kind), model: model)
      if case .kept(let reason) = item.standing {
        Text(Words.plain(Words.reason(reason))).foregroundStyle(Color.quiet).lineLimit(1)
          .layoutPriority(1)
      } else if item.hasDocuments || item.needsAdministrator {
        Text(item.hasDocuments ? Words.documents : Words.password)
          .foregroundStyle(Color.quiet).lineLimit(1).layoutPriority(1)
      }
      Text(size(item)).monospacedDigit().foregroundStyle(Color.quiet)
        .frame(width: Theme.Size.sizeColumn, alignment: .trailing)
    }
    .padding(.horizontal, Theme.Space.medium)
    .padding(.vertical, Theme.Space.small)
  }

  private func size(_ item: Item) -> String {
    model.choice?.sizes[item.path].map(Words.size) ?? ""
  }
}

/// What a thing is, and below it where it is.
private struct Place: View {
  let path: String
  let title: String
  let model: Model

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(title)
      Text(short).font(.subheadline).foregroundStyle(Color.quiet).lineLimit(1)
        .truncationMode(.middle)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .help(Words.plain(path))
    .contextMenu {
      Button("Show in Finder") { model.reveal(path) }
    }
    .accessibilityElement(children: .combine)
    .accessibilityAction(named: "Show in Finder") { model.reveal(path) }
  }

  private var short: String { Words.place(path, home: model.home) }
}

/// Places that stay and have no check box.
private struct Places: View {
  let title: String
  let places: [(String, String?)]
  let model: Model

  init(title: String, places: [(String, String?)], _ model: Model) {
    self.title = title
    self.places = places
    self.model = model
  }

  var body: some View {
    if !places.isEmpty {
      Plate(title: title) {
        ForEach(Array(places.enumerated()), id: \.offset) { index, place in
          if index > 0 { Divider() }
          HStack(spacing: Theme.Space.small) {
            Place(
              path: place.0, title: Words.plain((place.0 as NSString).lastPathComponent),
              model: model
            )
            .layoutPriority(2)
            if let reason = place.1 {
              Text(Words.plain(reason)).foregroundStyle(Color.quiet).lineLimit(1)
                .truncationMode(.tail)
            }
            Button {
              model.reveal(place.0)
            } label: {
              Image(systemName: "arrow.forward.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Show in Finder")
            .help("Show in Finder")
          }
          .padding(.horizontal, Theme.Space.medium)
          .padding(.vertical, Theme.Space.small)
        }
      }
    }
  }
}

struct Plate<Content: View>: View {
  let title: String
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Space.small) {
      Text(title).font(.headline).accessibilityAddTraits(.isHeader)
      VStack(alignment: .leading, spacing: 0) { content }
        .background(Color.plate, in: .rect(cornerRadius: Theme.Radius.plate))
    }
  }
}

/// What happens now or went wrong on the left, and what can be done on the right.
struct Bar<Actions: View>: View {
  let model: Model
  let problem: String?
  var state: String?
  @ViewBuilder let actions: Actions

  var body: some View {
    HStack(spacing: Theme.Space.medium) {
      if let work = model.work {
        ProgressView().controlSize(.small)
        Text(work)
      } else if let problem {
        Text(problem).foregroundStyle(Color.problem).lineLimit(2).textSelection(.enabled)
          .help(problem)
      } else if let state {
        Text(state).foregroundStyle(Color.quiet).lineLimit(2).help(state)
      } else if !model.hasFullAccess {
        Text("No Full Disk Access").foregroundStyle(Color.quiet)
        Button("Open Settings") { model.openAccessSettings() }.buttonStyle(.link)
      }
      Spacer(minLength: 0)
      actions
    }
    .padding(.horizontal, Theme.Space.large)
    .frame(height: Theme.Size.bar)
  }
}

/// One removal, with everything that went along.
struct RemovalView: View {
  let model: Model
  let gone: Model.Gone

  var body: some View {
    VStack(spacing: 0) {
      Head(
        icon: model.icon(of: applicationInTrash), name: gone.removal.name,
        facts: [gone.removal.version, gone.removal.identifier].compactMap(\.self))
      Divider()
      ScrollView {
        Plate(title: title) {
          ForEach(Array(gone.removal.entries.enumerated()), id: \.offset) { index, entry in
            if index > 0 { Divider() }
            Place(path: entry.path, title: Words.kind(entry.kind), model: model)
              .padding(.horizontal, Theme.Space.medium)
              .padding(.vertical, Theme.Space.small)
          }
        }
        .padding(Theme.Space.large)
        notes
      }
      Divider()
      Bar(model: model, problem: model.problem) {
        Button("Put Back") { Task { await model.putBack() } }
          .keyboardShortcut(.delete, modifiers: [.command, .shift])
          .buttonStyle(.borderedProminent)
          .disabled(!model.canPutBack)
      }
    }
  }

  private var title: String {
    switch gone.availability {
    case .there: "In the Trash"
    case .notFound: "Not found in the Trash"
    case .unreadable: "The Trash cannot be read"
    }
  }

  /// What a person cannot know: bringing back after a restart needs access, and login items stay.
  private var notes: some View {
    VStack(alignment: .leading, spacing: Theme.Space.small) {
      if !model.hasFullAccess || gone.availability == .unreadable {
        HStack {
          Text("Put Back after a restart needs Full Disk Access").foregroundStyle(Color.quiet)
          Button("Open Settings") { model.openAccessSettings() }.buttonStyle(.link)
        }
      }
      HStack {
        Text("Login items stay").foregroundStyle(Color.quiet)
        Button("Open Login Items") { model.openLoginItemsSettings() }.buttonStyle(.link)
      }
    }
    .padding(.horizontal, Theme.Space.large)
    .padding(.bottom, Theme.Space.large)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var applicationInTrash: String {
    let path = gone.removal.entries.first { $0.kind == .application }?.path ?? ""
    return gone.removal.folder + path
  }
}

/// An application of macOS, and where it can be seen.
struct BuiltInView: View {
  let model: Model
  let application: Application

  private var states: [(String, String)] {
    guard let presence = model.presence else { return [] }
    let widgets = presence.widgets.values
    return [
      ("Dock", presence.isInDock ? "Shown" : "Not shown"),
      (
        widgets.count == 1 ? "Widget" : "Widgets",
        widgets.isEmpty ? "None" : widgets.contains(true) ? "On" : "Off"
      ),
      ("Apps and Spotlight", "Always shown"),
      ("Disk", "Always there"),
    ]
  }

  var body: some View {
    VStack(spacing: 0) {
      Head(
        icon: model.icon(of: application.path), name: application.name,
        facts: [application.version, "Part of macOS", application.identifier?.text]
          .compactMap(\.self))
      Divider()
      ScrollView {
        Plate(title: "Where it is") {
          ForEach(Array(states.enumerated()), id: \.offset) { index, state in
            if index > 0 { Divider() }
            HStack {
              Text(state.0)
              Spacer(minLength: Theme.Space.small)
              Text(state.1).foregroundStyle(Color.quiet)
            }
            .padding(.horizontal, Theme.Space.medium)
            .padding(.vertical, Theme.Space.small)
            .accessibilityElement(children: .combine)
          }
        }
        .padding(Theme.Space.large)
      }
      Divider()
      Bar(model: model, problem: model.problem) {
        Button("Show Again") { Task { await model.setHidden(false) } }
          .disabled(model.isBusy || model.presence?.canComeBack != true)
        Button("Hide") { Task { await model.setHidden(true) } }
          .buttonStyle(.borderedProminent)
          .disabled(model.isBusy || model.presence?.isHidden != false)
      }
    }
  }
}
