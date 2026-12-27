import GonecleanCore
import GonecleanFiles
import SwiftUI

/// The list on the left, and everything about the selected one on the right.
struct WindowView: View {
  @Bindable var model: Model

  var body: some View {
    NavigationSplitView {
      sidebar.navigationSplitViewColumnWidth(Theme.Size.list)
    } detail: {
      detail.frame(minWidth: Theme.Size.leastDetail, minHeight: Theme.Size.leastHeight)
    }
    .navigationTitle("goneclean")
  }

  private var sidebar: some View {
    VStack(spacing: 0) {
      Picker("Show", selection: $model.page) {
        ForEach(Model.Page.allCases) { Text($0.rawValue).tag($0) }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .padding(.horizontal, Theme.Space.medium)
      .padding(.bottom, Theme.Space.small)
      switch model.page {
      case .applications: ApplicationList(model: model)
      case .leftovers: LeftoverList(model: model)
      case .builtIn: BuiltInList(model: model)
      case .removed: RemovedList(model: model)
      }
    }
  }

  @ViewBuilder private var detail: some View {
    switch model.page {
    case .applications:
      if let finding = model.finding {
        DetailView(model: model, finding: finding)
      } else if model.selection != nil {
        ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        Quiet(text: model.rows == nil ? "" : "No application selected")
      }
    case .leftovers:
      if let leftover = model.leftover {
        LeftoverView(model: model, leftover: leftover)
      } else {
        Quiet(text: model.leftovers == nil ? "" : "Nothing selected")
      }
    case .builtIn:
      if let application = model.builtInApplication {
        BuiltInView(model: model, application: application)
      } else {
        Quiet(text: model.builtIn == nil ? "" : "No application selected")
      }
    case .removed:
      if let gone = model.removal {
        RemovalView(model: model, gone: gone)
      } else {
        Quiet(text: "Nothing selected")
      }
    }
  }
}

/// A place where nothing is, in one line.
struct Quiet: View {
  let text: String

  var body: some View {
    Text(text).foregroundStyle(Color.quiet).frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private struct ApplicationList: View {
  @Bindable var model: Model

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: Theme.Space.small) {
        SearchField(text: $model.search)
        Picker("Sort by", selection: $model.order) {
          ForEach(Model.Order.allCases) { Text($0.rawValue).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
      }
      .padding(.horizontal, Theme.Space.medium)
      .padding(.bottom, Theme.Space.small)
      if model.rows == nil {
        ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if model.shown.isEmpty {
        Quiet(text: model.search.isEmpty ? "No applications" : "No results")
      } else {
        List(model.shown, selection: $model.selection) { row in
          HStack(spacing: Theme.Space.small) {
            Image(nsImage: model.icon(of: row.id)).resizable()
              .frame(width: Theme.Size.icon, height: Theme.Size.icon)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
              Text(Words.plain(row.application.name)).lineLimit(1).truncationMode(.middle)
              Text(Self.use(row.lastUse)).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: Theme.Space.small)
            Text(row.size.map(Words.size) ?? "").monospacedDigit().foregroundStyle(.secondary)
          }
          .frame(height: Theme.Size.row)
          .help(Words.plain(row.id))
          .accessibilityElement(children: .combine)
        }
        .listStyle(.sidebar)
        .disabled(model.isBusy)
      }
    }
  }

  static func use(_ date: Date?) -> String {
    guard let date else { return "Not known" }
    return date.formatted(.dateTime.year().month(.abbreviated).day())
  }
}

/// The search field of AppKit, because the one of SwiftUI lives in the toolbar only.
private struct SearchField: NSViewRepresentable {
  @Binding var text: String

  func makeNSView(context: Context) -> NSSearchField {
    let field = NSSearchField()
    field.placeholderString = "Search"
    field.delegate = context.coordinator
    field.sendsSearchStringImmediately = true
    field.setAccessibilityLabel("Search")
    return field
  }

  func updateNSView(_ field: NSSearchField, context: Context) {
    if field.stringValue != text { field.stringValue = text }
  }

  func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

  final class Coordinator: NSObject, NSSearchFieldDelegate {
    private let text: Binding<String>

    init(text: Binding<String>) { self.text = text }

    func controlTextDidChange(_ notification: Notification) {
      if let field = notification.object as? NSSearchField { text.wrappedValue = field.stringValue }
    }
  }
}

private struct LeftoverList: View {
  @Bindable var model: Model

  var body: some View {
    if let leftovers = model.leftovers {
      if leftovers.isEmpty {
        Quiet(text: "Nothing left behind")
      } else {
        List(leftovers, selection: $model.chosenLeftover) { leftover in
          HStack(spacing: Theme.Space.small) {
            VStack(alignment: .leading, spacing: 0) {
              Text(leftover.name).lineLimit(1).truncationMode(.middle)
              if let note = leftover.makerNote {
                Text(Words.plain(note)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
              }
            }
            Spacer(minLength: Theme.Space.small)
            Text(Words.count(leftover.items.count)).monospacedDigit().foregroundStyle(.secondary)
          }
          .frame(height: Theme.Size.row)
          .help(leftover.name)
          .accessibilityElement(children: .combine)
        }
        .listStyle(.sidebar)
        .disabled(model.isBusy)
      }
    } else {
      ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}

private struct BuiltInList: View {
  @Bindable var model: Model

  var body: some View {
    List(model.builtIn ?? [], id: \.path, selection: $model.chosenBuiltIn) { application in
      HStack(spacing: Theme.Space.small) {
        Image(nsImage: model.icon(of: application.path)).resizable()
          .frame(width: Theme.Size.icon, height: Theme.Size.icon).accessibilityHidden(true)
        Text(Words.plain(application.name)).lineLimit(1)
      }
      .frame(height: Theme.Size.row)
      .accessibilityElement(children: .combine)
    }
    .listStyle(.sidebar)
    .disabled(model.isBusy)
  }
}

private struct RemovedList: View {
  @Bindable var model: Model

  var body: some View {
    if model.gone.isEmpty {
      Quiet(text: "Nothing removed")
    } else {
      List(model.gone, selection: $model.chosenRemoval) { gone in
        HStack(spacing: Theme.Space.small) {
          VStack(alignment: .leading, spacing: 0) {
            Text(Words.plain(gone.removal.name)).lineLimit(1).truncationMode(.middle)
            Text(gone.removal.date.formatted(date: .abbreviated, time: .shortened))
              .font(.subheadline).foregroundStyle(.secondary)
          }
          Spacer(minLength: Theme.Space.small)
          Text(Words.count(gone.removal.entries.count)).monospacedDigit()
            .foregroundStyle(.secondary)
        }
        .frame(height: Theme.Size.row)
        .accessibilityElement(children: .combine)
      }
      .listStyle(.sidebar)
      .disabled(model.isBusy)
    }
  }
}
