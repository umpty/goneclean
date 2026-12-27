import Foundation
package import GonecleanCore
import Security

/// Reads signatures with the Security framework, which also says whether they are true.
package struct CodeSignatures: SignatureReader {
  package init() {}

  package func signature(of path: String) -> Signature? {
    var code: SecStaticCode?
    // SAFETY: each result belongs to this call.
    guard
      unsafe SecStaticCodeCreateWithPath(URL(filePath: path) as CFURL, [], &code) == errSecSuccess,
      let code
    else { return nil }
    var information: CFDictionary?
    let flags = SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSRequirementInformation)
    guard unsafe SecCodeCopySigningInformation(code, flags, &information) == errSecSuccess,
      let facts = information as? [String: Any]
    else { return nil }
    guard let identifier = facts[kSecCodeInfoIdentifier as String] as? String else {
      return Signature()
    }
    let rights = facts[kSecCodeInfoEntitlementsDict as String] as? [String: Any] ?? [:]
    let containers =
      Self.words(rights["com.apple.developer.icloud-container-identifiers"])
      + Self.words(rights["com.apple.developer.ubiquity-container-identifiers"])
    let services = Self.words(rights["com.apple.developer.icloud-services"])
    let store = rights["com.apple.developer.ubiquity-kvstore-identifier"] as? String
    return Signature(
      identifier: identifier,
      team: facts[kSecCodeInfoTeamIdentifier as String] as? String,
      isTrusted: Self.holds("anchor apple generic", code),
      isOfApple: Self.holds(
        "anchor apple or (anchor apple generic and certificate leaf[subject.O] = \"Apple Inc.\")",
        code) || Self.holds("anchor apple generic", code) && identifier.hasPrefix("com.apple."),
      groups: Self.words(rights["com.apple.security.application-groups"]),
      cloudContainers: containers,
      syncs: !containers.isEmpty || !services.isEmpty || store != nil)
  }

  private static func words(_ value: Any?) -> [String] {
    value as? [String] ?? (value as? String).map { [$0] } ?? []
  }

  private static func holds(_ text: String, _ code: SecStaticCode) -> Bool {
    var requirement: SecRequirement?
    guard
      // SAFETY: the result belongs to this call.
      unsafe SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess
    else { return false }
    // Not every file is read again: that takes minutes, and only who signed it matters here.
    let flags = SecCSFlags(
      rawValue: kSecCSDoNotValidateResources | kSecCSDoNotValidateExecutable)
    return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
  }
}
