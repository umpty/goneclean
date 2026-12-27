package import AppKit

package enum Menus {
  package static func main() -> NSMenu {
    let main = NSMenu()
    let application = submenu("goneclean", in: main)
    add(
      "About goneclean", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "", application)
    application.addItem(.separator())
    add("Hide goneclean", #selector(NSApplication.hide), "h", application)
    application.addItem(.separator())
    add("Quit goneclean", #selector(NSApplication.terminate), "q", application)
    let edit = submenu("Edit", in: main)
    add("Undo", Selector(("undo:")), "z", edit)
    add("Redo", Selector(("redo:")), "Z", edit)
    edit.addItem(.separator())
    add("Cut", #selector(NSText.cut), "x", edit)
    add("Copy", #selector(NSText.copy(_:)), "c", edit)
    add("Paste", #selector(NSText.paste), "v", edit)
    add("Select All", #selector(NSText.selectAll), "a", edit)
    let view = submenu("View", in: main)
    add("Refresh", Selector(("refresh:")), "r", view)
    add("Show Sidebar", #selector(NSSplitViewController.toggleSidebar), "s", view)
      .keyEquivalentModifierMask = [.command, .control]
    let window = submenu("Window", in: main)
    add("Minimize", #selector(NSWindow.performMiniaturize), "m", window)
    add("Close", #selector(NSWindow.performClose), "w", window)
    return main
  }

  private static func submenu(_ title: String, in main: NSMenu) -> NSMenu {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    let menu = NSMenu(title: title)
    item.submenu = menu
    main.addItem(item)
    return menu
  }

  @discardableResult
  private static func add(_ title: String, _ action: Selector, _ key: String, _ menu: NSMenu)
    -> NSMenuItem
  {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
    menu.addItem(item)
    return item
  }
}
