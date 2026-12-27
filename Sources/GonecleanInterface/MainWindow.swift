package import AppKit
import SwiftUI

/// The one window of the application.
package final class MainWindow: NSObject, NSWindowDelegate {
  package let window: NSWindow
  package let model: Model

  package init(model: Model) {
    self.model = model
    let content = NSHostingController(rootView: WindowView(model: model))
    content.sizingOptions = .minSize
    window = NSWindow(contentViewController: content)
    super.init()
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
    window.title = "goneclean"
    window.isReleasedWhenClosed = false
    window.toolbarStyle = .unified
    window.setContentSize(Theme.Size.window)
    window.delegate = self
  }

  package func show() {
    window.center()
    window.setFrameAutosaveName("main")
    window.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }

  /// Something may have been installed or removed in the meantime.
  package func windowDidBecomeKey(_ notification: Notification) {
    guard !model.isBusy else { return }
    Task { await model.refresh() }
  }
}
