import AppKit
import ApplicationServices

// Uses the window like a person: finds what has a name, and presses or selects it.
let words = Array(CommandLine.arguments.dropFirst())
guard
  let application = NSRunningApplication.runningApplications(
    withBundleIdentifier: "io.github.umpty.goneclean"
  ).first
else { fatalError("goneclean does not run") }
let root = AXUIElementCreateApplication(application.processIdentifier)

func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
  var result: CFTypeRef?
  return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success
    ? result : nil
}
func children(_ element: AXUIElement) -> [AXUIElement] {
  value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
}
func texts(_ element: AXUIElement) -> [String] {
  [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute].compactMap {
    value(element, $0) as? String
  }
}
func find(_ element: AXUIElement, _ matches: (AXUIElement) -> Bool) -> AXUIElement? {
  if matches(element) { return element }
  for child in children(element) { if let found = find(child, matches) { return found } }
  return nil
}
func role(_ element: AXUIElement) -> String { value(element, kAXRoleAttribute) as? String ?? "" }
func wait(_ name: String, _ matches: (AXUIElement) -> Bool) -> AXUIElement {
  let end = Date(timeIntervalSinceNow: 60)
  while Date() < end {
    if let found = find(root, matches) { return found }
    Thread.sleep(forTimeInterval: 0.2)
  }
  FileHandle.standardError.write(Data("not in the window: \(name)\n".utf8))
  exit(1)
}

switch words[0] {
case "select":
  let row = wait(words[1]) { element in
    role(element) == kAXRowRole
      && find(element) { texts($0).contains { $0 == words[1] || $0.hasPrefix(words[1] + ",") } }
        != nil
  }
  AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue)
case "press":
  let button = wait(words[1]) {
    [kAXButtonRole, kAXRadioButtonRole].contains(role($0)) && texts($0).contains(words[1])
      && value($0, kAXEnabledAttribute) as? Bool == true
  }
  guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else { exit(1) }
case "see":
  _ = wait(words[1]) { texts($0).contains { $0.contains(words[1]) } }
case "tree":
  func show(_ element: AXUIElement, _ depth: Int) {
    print(String(repeating: "  ", count: depth) + role(element), texts(element))
    for child in children(element) { show(child, depth + 1) }
  }
  show(root, 0)
case "resize":
  let window = wait("window") { role($0) == kAXWindowRole }
  var size = CGSize(width: Double(words[1]) ?? 817, height: Double(words[2]) ?? 496)
  guard let wanted = AXValueCreate(.cgSize, &size) else { exit(1) }
  AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, wanted)
case "wide":
  // The text is there, and has at least this much room, so that it can be read.
  let element = wait(words[1]) {
    role($0) == kAXStaticTextRole && texts($0).contains { $0.contains(words[1]) }
  }
  var size = CGSize.zero
  guard let found = value(element, kAXSizeAttribute), CFGetTypeID(found) == AXValueGetTypeID(),
    AXValueGetValue(unsafeDowncast(found, to: AXValue.self), .cgSize, &size)
  else { exit(1) }
  print("\(words[1]): \(Int(size.width)) wide")
  if size.width < (Double(words[2]) ?? 100) { exit(1) }
default: exit(2)
}
