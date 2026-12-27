import SwiftUI

/// Every size and colour that is not one of the system. Nothing else holds a number that is seen.
enum Theme {
  enum Space {
    static let tiny: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let wide: CGFloat = 24
  }

  enum Size {
    static let check: CGFloat = 16
    static let icon: CGFloat = 32
    static let head: CGFloat = 48
    static let row: CGFloat = 40
    static let bar: CGFloat = 56
    static let sizeColumn: CGFloat = 80
    static let leastList: CGFloat = 264
    static let list: CGFloat = 312
    static let mostList: CGFloat = 420
    static let leastDetail: CGFloat = 480
    static let leastHeight: CGFloat = 440
    static let window = CGSize(width: 1000, height: 680)
  }

  enum Radius {
    static let plate: CGFloat = 8
  }

  enum Duration {
    static let quick = 0.15
  }
}

extension Color {
  /// The ground of rows that belong together.
  static let plate = Color(
    nsColor: .alternatingContentBackgroundColors.last ?? .controlBackgroundColor)
  /// The red of the system is too light for small words.
  static let problem = Color(
    nsColor: NSColor(name: nil) {
      $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ? NSColor(srgbRed: 1, green: 0.5, blue: 0.47, alpha: 1)
        : NSColor(srgbRed: 0.76, green: 0.12, blue: 0.1, alpha: 1)
    })
  /// `secondaryLabelColor` has less contrast than small words need.
  static let quiet = Color(
    nsColor: NSColor(name: nil) {
      NSColor(
        white: $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 1 : 0, alpha: 0.65)
    })
}
