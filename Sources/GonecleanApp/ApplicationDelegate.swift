import AppKit
import GonecleanCore
import GonecleanInterface
import GonecleanSystem

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
  private let main: MainWindow

  init(layout: Layout) {
    main = MainWindow(model: Model(desk: SystemDesk(layout: layout, itself: Program.identifier)))
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.mainMenu = Menus.main()
    main.show()
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    main.show()
    return false
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    !main.model.isBusy
  }

  /// Ending in the middle would leave things between their place and the Trash.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    main.model.isBusy ? .terminateCancel : .terminateNow
  }

  @objc func refresh(_ sender: Any?) {
    Task { await main.model.refresh() }
  }

  static func start(_ layout: Layout) {
    let delegate = ApplicationDelegate(layout: layout)
    let application = NSApplication.shared
    application.setActivationPolicy(.regular)
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
  }
}
