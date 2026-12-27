package import Foundation

/// A job of launchd, as far as it says to whom it belongs.
package struct Job: Equatable, Sendable {
  package let label: String
  /// Every absolute path that it starts or hands to what it starts.
  package let programs: [String]

  package init?(_ data: Data) {
    guard
      let list = unsafe try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      let label = list["Label"] as? String, !label.isEmpty
    else { return nil }
    self.label = label
    let first = list["Program"] as? String
    let words = list["ProgramArguments"] as? [Any] ?? []
    // Only what runs counts. A path further on is what the program works with.
    programs = [first, words.first as? String].compactMap(\.self).filter { $0.hasPrefix("/") }
  }

  /// Whether it starts a program that lies in a folder, without steps back up in its path.
  package func starts(in folder: String) -> Bool {
    programs.contains {
      $0.hasPrefix(folder + "/") && !$0.split(separator: "/").contains("..")
    }
  }
}
