import Foundation
import GonecleanCore

struct Failure: Error { let text: String }

enum Output {
  static func write(_ text: String) throws {
    do {
      try FileHandle.standardOutput.write(contentsOf: Data("\(text)\n".utf8))
    } catch {
      throw Failure(text: "cannot write the output: \(error.localizedDescription)")
    }
  }

  static func write(json value: some Encodable) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    try write(String(decoding: encoder.encode(value), as: UTF8.self))
  }

  /// Goes on only after a clear yes.
  static func confirm(_ question: String) throws {
    try? FileHandle.standardError.write(contentsOf: Data(question.utf8))
    guard let answer = readLine(), ["y", "yes"].contains(answer.lowercased()) else {
      throw Failure(text: "nothing was changed")
    }
  }

  static func warn(_ removal: Removal) {
    for warning in removal.warnings ?? [] { diagnose("goneclean: \(warning)") }
  }

  static func diagnose(_ text: String) {
    // There is nobody left to tell when this fails.
    try? FileHandle.standardError.write(contentsOf: Data("\(text)\n".utf8))
  }
}
