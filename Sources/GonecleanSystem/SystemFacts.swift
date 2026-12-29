import AppKit
import CoreServices
package import Foundation
package import GonecleanCore
import GonecleanFiles

/// What macOS knows about applications. It only answers for the real Mac.
package struct SystemFacts: Sendable {
  private static let patience: TimeInterval = 10
  /// Long enough to answer a question of macOS.
  private static let question: TimeInterval = 30

  private let layout: Layout

  package init(layout: Layout) { self.layout = layout }

  /// Applications that lie outside the folders for applications: what Spotlight knows, and what is found by looking.
  /// Spotlight that is off, fails or takes too long knows nothing, and that is said and not taken for an answer.
  package func applicationsElsewhere() -> (paths: [String], isComplete: Bool) {
    guard layout.isReal else { return ([], true) }
    // The home folder comes last, because macOS may ask about it.
    let roots = ["/Users/Shared", "/opt"] + Self.disks() + [layout.home]
    let found = Copies.within(Self.question) { add in
      Copies.search(roots, skipping: ["Library", "Music", "Movies", "Pictures"], found: add)
        .isComplete
    }
    let answer = Tool.run(
      "/usr/bin/mdfind", ["-0", "kMDItemContentType == 'com.apple.application-bundle'"],
      patience: Self.patience)
    guard let answer, answer.status == 0 else { return (found.paths, false) }
    let known = answer.output.split(separator: 0).compactMap { String(bytes: $0, encoding: .utf8) }
      .filter { path in !path.dropLast(4).contains(".app/") }
    return (known + found.paths, !known.isEmpty && found.isComplete)
  }

  /// Other disks of this Mac that can be written to. A disk image of an installer cannot, and a server is not asked.
  private static func disks() -> [String] {
    let keys: [URLResourceKey] = [.volumeIsLocalKey, .volumeIsReadOnlyKey]
    let all =
      FileManager.default.mountedVolumeURLs(
        includingResourceValuesForKeys: keys, options: .skipHiddenVolumes) ?? []
    return all.compactMap { url in
      let values = try? url.resourceValues(forKeys: Set(keys))
      var path = url.path(percentEncoded: false)
      if path.hasSuffix("/") { path.removeLast() }
      guard path.hasPrefix("/Volumes/"), values?.volumeIsLocal == true,
        values?.volumeIsReadOnly == false
      else { return nil }
      return path
    }
  }

  /// The copies of an application that LaunchServices knows, by its identifier, in the Trash or not.
  package func copies(of identifier: String) -> [String] {
    guard layout.isReal else { return [] }
    return NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier)
      .map { $0.path(percentEncoded: false) }
  }

  /// Whether there is a program or a plug-in with an identifier somewhere, also on another disk that is connected.
  package func knows(_ identifier: Identifier) -> Bool {
    guard layout.isReal else { return false }
    let trash = "\(layout.home)/.Trash/"
    let places = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier.text)
      .map { $0.path(percentEncoded: false) }
    if places.contains(where: { !$0.hasPrefix(trash) }) { return true }
    // An identifier has only letters, digits, dots and lines, so it cannot end the text early.
    let answer = Tool.run(
      "/usr/bin/mdfind", ["-0", "kMDItemCFBundleIdentifier == '\(identifier.text)'c"],
      patience: Self.patience)
    guard let answer, answer.status == 0 else { return false }
    return answer.output.split(separator: 0).contains {
      !String(decoding: $0, as: UTF8.self).hasPrefix(trash)
    }
  }

  /// When an application was opened last, as far as Spotlight knows.
  package func lastUse(of path: String) -> Date? {
    guard let item = MDItemCreate(nil, path as CFString) else { return nil }
    return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
  }

  /// Whether the protected folders can be read. Finding out by reading one would make macOS ask.
  package func hasFullAccess() -> Bool {
    guard layout.isReal else { return true }
    return ["Library/Application Support/com.apple.TCC", ".Trash"].contains {
      (try? Folder("\(layout.home)/\($0)").names()) != nil
    }
  }
}

/// Runs a program of macOS and collects what it says.
package enum Tool {
  package struct Answer: Sendable {
    package let status: Int32
    package let output: Data
  }

  /// Nothing when it cannot be started or takes too long.
  /// Without patience it waits for a person. A shared one has the terminal of this program.
  package static func run(
    _ path: String, _ arguments: [String], patience: TimeInterval?, isShared: Bool = false
  ) -> Answer? {
    let process = Process()
    process.executableURL = URL(filePath: path)
    process.arguments = arguments
    if !isShared {
      process.standardInput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
    }
    let pipe = Pipe()
    process.standardOutput = pipe
    do { try process.run() } catch { return nil }
    let limit = DispatchWorkItem { process.terminate() }
    if let patience {
      DispatchQueue.global().asyncAfter(deadline: .now() + patience, execute: limit)
    }
    let output = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
    process.waitUntilExit()
    limit.cancel()
    return process.terminationReason == .exit
      ? Answer(status: process.terminationStatus, output: output) : nil
  }
}
