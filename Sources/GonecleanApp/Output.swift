import Foundation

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

  static func ask(_ text: String) {
    try? FileHandle.standardError.write(contentsOf: Data(text.utf8))
  }

  static func diagnose(_ text: String) {
    // There is nobody left to tell when this fails.
    try? FileHandle.standardError.write(contentsOf: Data("\(text)\n".utf8))
  }
}
