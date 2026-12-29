import Foundation
import GonecleanFiles

/// What the signature of a program says. macOS checked it, or it is not trusted.
package struct Signature: Equatable, Sendable {
  package var identifier: String?
  package var team: String?
  /// Signed by somebody that Apple knows, and not changed since.
  package var isTrusted: Bool
  package var isOfApple: Bool
  package var groups: [String]
  package var cloudContainers: [String]
  package var syncs: Bool

  package init(
    identifier: String? = nil, team: String? = nil, isTrusted: Bool = false,
    isOfApple: Bool = false, groups: [String] = [], cloudContainers: [String] = [],
    syncs: Bool = false
  ) {
    self.identifier = identifier
    self.team = team
    self.isTrusted = isTrusted
    self.isOfApple = isOfApple
    self.groups = groups
    self.cloudContainers = cloudContainers
    self.syncs = syncs
  }
}

package protocol SignatureReader: Sendable {
  /// Nothing when there is no signature that can be read.
  func signature(of path: String) -> Signature?
}

/// An application on the disk, and everything that it says it is.
package struct Application: Sendable {
  package enum Source: String, Codable, Sendable { case macOS, store, homebrew, other }

  package struct Part: Hashable, Sendable {
    package let identifier: Identifier
    package let team: String?
    /// A program that starts by itself, an extension or a service. Not a copy of a library of somebody else.
    package let isRegistered: Bool
    package let isWidget: Bool
  }

  package let path: String
  package let name: String
  package let version: String?
  package let identifier: Identifier?
  /// Why the identifier in the application is not used, when it is not.
  package let doubt: String?
  package let signature: Signature?
  package let parts: Set<Part>
  package let groups: Set<Identifier>
  /// Groups that it asks for without a signature that proves them.
  package let unprovenGroups: Set<Identifier>
  package let jobs: Set<String>
  /// The file that starts each of the jobs inside the application.
  package let jobFiles: [String: String]
  /// Other names that it is known by: the name inside it, and what it shows.
  package let alsoCalled: Set<String>
  package let cloudContainers: Set<String>
  package let syncs: Bool
  package let source: Source
  package let cask: String?
  package let hasSystemExtension: Bool
  /// Whether something in it could not be read, so that what it uses is not fully known.
  package let isUnclear: Bool

  package init(
    path: String, name: String, version: String?, identifier: Identifier?, doubt: String?,
    signature: Signature?, parts: Set<Part>, groups: Set<Identifier>,
    unprovenGroups: Set<Identifier>, jobs: Set<String>, cloudContainers: Set<String>, syncs: Bool,
    source: Source, cask: String?, hasSystemExtension: Bool, isUnclear: Bool,
    jobFiles: [String: String] = [:], alsoCalled: Set<String> = []
  ) {
    self.jobFiles = jobFiles
    self.alsoCalled = alsoCalled
    self.path = path
    self.name = name
    self.version = version
    self.identifier = identifier
    self.doubt = doubt
    self.signature = signature
    self.parts = parts
    self.groups = groups
    self.unprovenGroups = unprovenGroups
    self.jobs = jobs
    self.cloudContainers = cloudContainers
    self.syncs = syncs
    self.source = source
    self.cask = cask
    self.hasSystemExtension = hasSystemExtension
    self.isUnclear = isUnclear
  }

  package var team: String? { signature?.isTrusted == true ? signature?.team : nil }

  /// The identifiers of its own parts. A library of somebody else inside of it is not its own.
  package var own: Set<Identifier> {
    guard let identifier else { return [] }
    return Set(
      parts.filter { part in
        if part.identifier.isBelow(identifier) { return true }
        guard part.isRegistered, let team, part.team == team, let maker = identifier.maker else {
          return false
        }
        return part.identifier.folded.hasPrefix(maker)
      }.map(\.identifier))
  }

  /// Whether it has a right to files with this identifier.
  package func claims(_ other: Identifier) -> Bool {
    guard let identifier else { return false }
    return other.folded == identifier.folded || other.isBelow(identifier)
      || parts.contains { $0.identifier.folded == other.folded }
  }
}

extension Application {
  private static let longestList = 4 << 20
  private static let registered = [
    "PlugIns", "Extensions", "XPCServices", "Library/LoginItems", "Library/SystemExtensions",
  ]
  private static let inside = ["Frameworks", "Helpers", "MacOS", "Library/LaunchServices"]
  private static let bundles: Set<String> = [
    "app", "appex", "xpc", "systemextension", "bundle", "prefPane", "qlgenerator", "mdimporter",
  ]

  /// Whether something at a path is an application, also when it cannot be read. A folder of data may be called
  /// `something.app` as well.
  package static func isOne(at path: String) -> Bool {
    ["Contents", "Resources", ""].contains { inner in
      let folder = inner.isEmpty ? path : "\(path)/\(inner)"
      do throws(FileProblem) {
        _ = try Folder(folder).identity(of: "Info.plist")
        return true
      } catch {
        return !error.isMissing
      }
    }
  }

  /// Reads the application at a path, or nothing when there is none.
  package static func read(
    at path: String, signatures: any SignatureReader, casks: [String: String] = [:],
    isOfSystem: Bool = false
  ) -> Application? {
    let bundle = Bundled(path)
    guard let information = bundle.information else { return nil }
    let signature = signatures.signature(of: bundle.path)
    let stated = information["CFBundleIdentifier"] as? String
    var identifier = stated.flatMap(Identifier.init)
    var doubt: String?
    if identifier == nil {
      doubt = "it has no identifier that can be used"
    } else if let read = identifier, read.isOfApple, !isOfSystem, signature?.isOfApple != true {
      identifier = nil
      doubt = "it says that it is of Apple, and its signature does not"
    } else if let read = identifier, let signed = signature?.identifier,
      signature?.isTrusted == true,
      Identifier(signed)?.folded != read.folded
    {
      identifier = nil
      doubt = "its signature is for another identifier"
    }

    var parts: Set<Part> = []
    var groups: Set<Identifier> = []
    var unproven: Set<Identifier> = []
    var cloud: Set<String> = []
    var jobs: Set<String> = []
    var jobFiles: [String: String] = [:]
    var syncs = false
    var isUnclear = signature == nil && !isOfSystem
    func take(_ signature: Signature?) {
      guard let signature else { return }
      let read = Set(signature.groups.compactMap(Identifier.init))
      if signature.isTrusted { groups.formUnion(read) } else { unproven.formUnion(read) }
      cloud.formUnion(signature.cloudContainers)
      syncs = syncs || signature.syncs
    }
    take(signature)

    var hasSystemExtension = false
    func look(in bundle: Bundled, depth: Int) {
      for (folders, isRegistered) in [(registered, true), (inside, false)] {
        for folder in folders {
          let place = "\(bundle.contents)/\(folder)"
          let names: [String]
          do throws(FileProblem) { names = try Folder(place).names() } catch {
            // A link here leads to a part that is not looked at.
            if !error.isMissing { isUnclear = true }
            continue
          }
          for name in names where bundles.contains((name as NSString).pathExtension) {
            let part = Bundled("\(place)/\(name)")
            guard let text = part.information?["CFBundleIdentifier"] as? String,
              let read = Identifier(text)
            else { continue }
            if name.hasSuffix(".systemextension") { hasSystemExtension = true }
            let signature = signatures.signature(of: part.path)
            take(signature)
            parts.insert(
              Part(
                identifier: read, team: signature?.isTrusted == true ? signature?.team : nil,
                isRegistered: isRegistered,
                isWidget: Self.isWidget(part.information)))
            if depth < 2 { look(in: part, depth: depth + 1) }
          }
        }
      }
      for folder in ["Library/LaunchAgents", "Library/LaunchDaemons"] {
        let place = "\(bundle.contents)/\(folder)"
        guard let folder = try? Folder(place), let names = try? folder.names() else { continue }
        for name in names where name.hasSuffix(".plist") {
          if let label = (try? folder.read(name, limit: longestList)).flatMap(Job.init)?.label {
            jobs.insert(label)
            jobFiles[label] = "\(place)/\(name)"
          }
        }
      }
    }
    look(in: bundle, depth: 0)

    let isStore = (try? Folder("\(bundle.contents)/_MASReceipt").identity(of: "receipt")) != nil
    let source: Source =
      isOfSystem
      ? .macOS : casks[path] != nil ? .homebrew : isStore || bundle.isWrapped ? .store : .other
    return Application(
      path: path, name: ((path as NSString).lastPathComponent as NSString).deletingPathExtension,
      version: (information["CFBundleShortVersionString"] ?? information["CFBundleVersion"])
        as? String,
      identifier: identifier, doubt: doubt, signature: signature, parts: parts, groups: groups,
      unprovenGroups: unproven.subtracting(groups), jobs: jobs, cloudContainers: cloud,
      syncs: syncs, source: source, cask: casks[path], hasSystemExtension: hasSystemExtension,
      isUnclear: isUnclear, jobFiles: jobFiles,
      alsoCalled: Set(
        ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"].compactMap {
          (information[$0] as? String)?.lowercased()
        }.filter { !$0.isEmpty }))
  }

  private static func isWidget(_ information: [String: Any]?) -> Bool {
    let facts = information?["NSExtension"] as? [String: Any]
    return facts?["NSExtensionPointIdentifier"] as? String == "com.apple.widgetkit-extension"
  }

  /// A bundle in one of its three shapes: with `Contents`, flat, or an application of a telephone in a wrapper.
  private struct Bundled {
    let path: String
    let contents: String
    let information: [String: Any]?
    let isWrapped: Bool

    init(_ path: String) {
      func list(_ folder: String) -> [String: Any]? {
        guard let folder = try? Folder(folder),
          let data = try? folder.read("Info.plist", limit: longestList)
        else { return nil }
        return unsafe try? PropertyListSerialization.propertyList(from: data, format: nil)
          as? [String: Any]
      }
      if let found = list("\(path)/Contents") {
        (self.path, contents, information, isWrapped) = (path, "\(path)/Contents", found, false)
        return
      }
      if let inner = try? Folder("\(path)/Wrapper").names().first(where: { $0.hasSuffix(".app") }),
        let found = list("\(path)/Wrapper/\(inner)")
      {
        let place = "\(path)/Wrapper/\(inner)"
        (self.path, contents, information, isWrapped) = (place, place, found, true)
        return
      }
      if let found = list("\(path)/Resources") {
        (self.path, contents, information, isWrapped) = (path, path, found, false)
        return
      }
      (self.path, contents, information, isWrapped) = (path, path, list(path), false)
    }
  }
}
