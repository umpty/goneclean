import Foundation
import GonecleanFiles

/// The container of an application of a telephone has a number for a name. What it belongs to stands inside.
enum Container {
  private static let record = ".com.apple.containermanagerd.metadata.plist"
  private static let longestRecord = 4 << 20

  static func isNumbered(_ name: String) -> Bool { UUID(uuidString: name) != nil }

  /// Fails when it may not be read, so that somebody hears of it.
  static func identifier(of name: String, in folder: Folder, mayRead: Bool) throws(FileProblem)
    -> Identifier?
  {
    guard mayRead else { throw FileProblem(path: "\(folder.path)/\(name)", code: EPERM) }
    let data = try folder.folder(name).read(record, limit: longestRecord)
    let list = unsafe try? PropertyListSerialization.propertyList(from: data, format: nil)
    return ((list as? [String: Any])?["MCMMetadataIdentifier"] as? String).flatMap(Identifier.init)
  }

  /// Whether there is something in the folder for documents of a container. A folder that cannot be read may have some.
  static func hasDocuments(_ name: String, in folder: Folder) -> Bool {
    do throws(FileProblem) {
      return try folder.folder("\(name)/Data/Documents").names().contains { !$0.hasPrefix(".") }
    } catch {
      // A link leads to the real documents, and stays a link when it is moved.
      return !error.isMissing && !error.isLink
    }
  }
}
