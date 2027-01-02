import Darwin
package import Foundation

/// Why the system refused something, and where.
package struct FileProblem: Error, Equatable, CustomStringConvertible {
  package let path: String
  package let code: Int32

  package init(path: String, code: Int32) {
    self.path = path
    self.code = code
  }

  package var isMissing: Bool { code == ENOENT || code == ENOTDIR }
  package var isRefused: Bool { code == EPERM || code == EACCES }
  package var isLink: Bool { code == ELOOP }

  /// Not a code of the system: there was more than was looked through.
  package static let tooMuch: Int32 = 100_001

  package var reason: String {
    if code == Self.tooMuch { return "too much to look through, a copy inside it may be missed" }
    // SAFETY: strerror returns a string that ends with zero, and it is copied at once.
    return unsafe String(cString: strerror(code))
  }

  package var description: String { "\(path): \(reason)" }
}

/// What a file is, so that another one in its place is noticed. The number of the disk is not a part of it: macOS
/// gives that anew at every start. The disk is known by the identifier of its volume instead.
package struct FileIdentity: Codable, Hashable, Sendable {
  package enum Kind: String, Codable, Sendable { case folder, file, link, other }

  /// For comparing things that are on this disk now. It says nothing about a record from before a restart.
  package let device: Int32
  /// The identifier of the volume, which lasts. Nothing in records from before it was added.
  package let volume: String?
  package let number: UInt64
  package let born: Int64
  package let kind: Kind
  package let owner: UInt32
  /// Whether macOS keeps everybody from changing it.
  package let isProtected: Bool

  package init(
    device: Int32, number: UInt64, born: Int64, kind: Kind, owner: UInt32,
    isProtected: Bool = false, volume: String? = nil
  ) {
    self.isProtected = isProtected
    self.device = device
    self.volume = volume
    self.number = number
    self.born = born
    self.kind = kind
    self.owner = owner
  }

  fileprivate init(_ status: stat, volume: String?) {
    device = status.st_dev
    self.volume = volume
    number = status.st_ino
    born =
      Int64(status.st_birthtimespec.tv_sec) * 1_000_000_000
      + Int64(status.st_birthtimespec.tv_nsec)
    owner = status.st_uid
    isProtected = status.st_flags & UInt32(SF_RESTRICTED) != 0
    kind =
      switch status.st_mode & S_IFMT {
      case S_IFDIR: .folder
      case S_IFREG: .file
      case S_IFLNK: .link
      default: .other
      }
  }

  package static func == (first: Self, second: Self) -> Bool {
    first.number == second.number && first.born == second.born && first.kind == second.kind
      && first.owner == second.owner && first.isProtected == second.isProtected
      && (first.volume == nil || second.volume == nil || first.volume == second.volume)
  }

  package func hash(into hasher: inout Hasher) {
    hasher.combine(number)
    hasher.combine(born)
    hasher.combine(kind)
  }
}

/// The identifier of the volume that holds a file, or nothing when macOS does not say.
private func volume(_ descriptor: Int32, _ name: String?) -> String? {
  var list = attrlist()
  list.bitmapcount = u_short(5)
  // ATTR_VOL_INFO and ATTR_VOL_UUID, which Swift does not import.
  list.volattr = attrgroup_t(0x8000_0000 | 0x0004_0000)
  var buffer = [UInt8](repeating: 0, count: 64)
  let result: Int32
  if let name {
    // SAFETY: the name ends with zero, and the buffer has the size that is given.
    result = unsafe getattrlistat(
      descriptor, name, &list, &buffer, buffer.count, UInt(FSOPT_NOFOLLOW))
  } else {
    // SAFETY: the buffer has the size that is given.
    result = unsafe fgetattrlist(descriptor, &list, &buffer, buffer.count, 0)
  }
  guard result == 0 else { return nil }
  let bytes = buffer[4..<20]
  return bytes.map { String($0, radix: 16) }.joined(separator: ".")
}

extension String {
  /// The same path without links, as the system sees it. Foundation leaves the link of `/private` in.
  package func withoutLinks() throws(FileProblem) -> String {
    // SAFETY: the result is a string of its own that ends with zero, and it is given back below.
    guard let path = unsafe realpath(self, nil) else { throw FileProblem(path: self, code: errno) }
    defer { unsafe free(path) }
    return unsafe String(cString: path)
  }
}

/// What a folder was like, so that one that has to be made again is like it: rights, owner, flags, attributes and the
/// list of who may do what.
package struct FolderFacts: Codable, Equatable, Sendable {
  package let mode: UInt16
  package let owner: UInt32
  package let group: UInt32
  package let flags: UInt32
  package let attributes: [String: Data]
  package let access: String?

  package init(
    mode: UInt16, owner: UInt32, group: UInt32, flags: UInt32, attributes: [String: Data] = [:],
    access: String? = nil
  ) {
    self.mode = mode
    self.owner = owner
    self.group = group
    self.flags = flags
    self.attributes = attributes
    self.access = access
  }
}

/// A folder that is held open. No name in its path was a link when it was opened, and what is done in it stays in
/// it, whatever is put in the place of its path later.
package final class Folder: Sendable {
  package let path: String
  private let descriptor: Int32

  /// Opens an absolute path, and fails with `ELOOP` when any part of it is a link.
  package convenience init(_ path: String) throws(FileProblem) {
    guard path.hasPrefix("/") else { throw FileProblem(path: path, code: EINVAL) }
    try self.init(path: path, from: AT_FDCWD, name: path)
  }

  private init(path: String, from start: Int32, name: String) throws(FileProblem) {
    guard !name.utf8.contains(0) else { throw FileProblem(path: path, code: EINVAL) }
    // Swift does not import O_NOFOLLOW_ANY.
    let refuseEveryLink: Int32 = 0x2000_0000
    // SAFETY: the name is a string that ends with zero for the length of the call.
    descriptor = unsafe openat(start, name, O_RDONLY | O_DIRECTORY | O_CLOEXEC | refuseEveryLink)
    self.path = path
    guard descriptor >= 0 else { throw FileProblem(path: path, code: errno) }
  }

  deinit { close(descriptor) }

  /// Opens a folder below this one. No part of the way to it may be a link or lead back up.
  package func folder(_ relative: String) throws(FileProblem) -> Folder {
    let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
    guard !parts.isEmpty, parts.allSatisfy({ Self.isName(String($0)) }) else {
      throw FileProblem(path: place(relative), code: EINVAL)
    }
    return try Folder(path: place(relative), from: descriptor, name: relative)
  }

  package static func isName(_ name: String) -> Bool {
    !name.isEmpty && name != "." && name != ".." && !name.utf8.contains(0)
      && !name.utf8.contains(UInt8(ascii: "/"))
  }

  private func place(_ name: String) -> String { path == "/" ? "/\(name)" : "\(path)/\(name)" }

  private func check(_ name: String) throws(FileProblem) {
    guard Self.isName(name) else { throw FileProblem(path: place(name), code: EINVAL) }
  }

  package func identity() throws(FileProblem) -> FileIdentity {
    var status = stat()
    // SAFETY: the status belongs to this call.
    guard unsafe fstat(descriptor, &status) == 0 else {
      throw FileProblem(path: path, code: errno)
    }
    return FileIdentity(status, volume: volume(descriptor, nil))
  }

  /// What is there under a name, without following it when it is a link.
  package func identity(of name: String) throws(FileProblem) -> FileIdentity {
    try check(name)
    var status = stat()
    // SAFETY: the name ends with zero, and the status belongs to this call.
    guard unsafe fstatat(descriptor, name, &status, AT_SYMLINK_NOFOLLOW) == 0 else {
      throw FileProblem(path: place(name), code: errno)
    }
    return FileIdentity(status, volume: volume(descriptor, name))
  }

  /// All names in it, in a fixed order.
  package func names() throws(FileProblem) -> [String] {
    // SAFETY: "." ends with zero.
    let own = unsafe openat(descriptor, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard own >= 0 else { throw FileProblem(path: path, code: errno) }
    // SAFETY: the stream takes the descriptor over, and closedir ends both.
    guard let stream = unsafe fdopendir(own) else {
      let code = errno
      close(own)
      throw FileProblem(path: path, code: code)
    }
    defer { unsafe closedir(stream) }
    var names: [String] = []
    while true {
      errno = 0
      guard let entry = unsafe readdir(stream) else { break }
      let length = Int(unsafe entry.pointee.d_namlen)
      // SAFETY: the system fills d_namlen bytes of the name, and the entry lives until the next readdir.
      let name = unsafe withUnsafeBytes(of: &entry.pointee.d_name) {
        unsafe String(decoding: $0.prefix(length), as: UTF8.self)
      }
      if name != ".", name != ".." { names.append(name) }
    }
    guard errno == 0 else { throw FileProblem(path: path, code: errno) }
    return names.sorted()
  }

  /// The content of a plain file. A link, a pipe or a file above the limit is refused.
  package func read(_ name: String, limit: Int) throws(FileProblem) -> Data {
    try check(name)
    // SAFETY: the name ends with zero.
    let file = unsafe openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard file >= 0 else { throw FileProblem(path: place(name), code: errno) }
    defer { close(file) }
    var status = stat()
    // SAFETY: the status belongs to this call.
    guard unsafe fstat(file, &status) == 0 else {
      throw FileProblem(path: place(name), code: errno)
    }
    guard status.st_mode & S_IFMT == S_IFREG else {
      throw FileProblem(path: place(name), code: EFTYPE)
    }
    guard status.st_size <= limit else { throw FileProblem(path: place(name), code: EFBIG) }
    var content = Data()
    var block = [UInt8](repeating: 0, count: 65_536)
    while content.count <= limit {
      // SAFETY: the block has room for its own count.
      let count = unsafe Darwin.read(file, &block, block.count)
      if count < 0, errno == EINTR { continue }
      guard count >= 0 else { throw FileProblem(path: place(name), code: errno) }
      if count == 0 { return content }
      content.append(contentsOf: block.prefix(count))
    }
    throw FileProblem(path: place(name), code: EFBIG)
  }

  /// Where a link leads, as it is written in the link.
  package func target(of name: String) throws(FileProblem) -> String {
    try check(name)
    var space = [CChar](repeating: 0, count: Int(PATH_MAX))
    // SAFETY: the name ends with zero, and the space is given with its own size.
    let length = unsafe readlinkat(descriptor, name, &space, space.count)
    guard length >= 0 else { throw FileProblem(path: place(name), code: errno) }
    return String(decoding: space.prefix(length).map(UInt8.init(bitPattern:)), as: UTF8.self)
  }

  /// Moves something into another folder on the same disk. It never replaces what is there already, and a link is
  /// moved as a link.
  package func move(_ name: String, to other: Folder, as new: String) throws(FileProblem) {
    try check(name)
    try other.check(new)
    // Swift imports these two only as macros that it cannot read.
    let refuseEveryLink: UInt32 = 0x10
    let flags = UInt32(RENAME_EXCL) | refuseEveryLink
    // SAFETY: both names end with zero.
    guard unsafe renameatx_np(descriptor, name, other.descriptor, new, flags) == 0 else {
      throw FileProblem(path: errno == EEXIST ? other.place(new) : place(name), code: errno)
    }
  }

  /// What this folder is like now.
  package func facts() throws(FileProblem) -> FolderFacts {
    var status = stat()
    // SAFETY: the status belongs to this call.
    guard unsafe fstat(descriptor, &status) == 0 else { throw FileProblem(path: path, code: errno) }
    var attributes: [String: Data] = [:]
    // SAFETY: the sizes are asked for first and the buffers have them, here and below.
    let size = flistxattr(descriptor, nil, 0, 0)
    if size > 0 {
      var names = [CChar](repeating: 0, count: size)
      let count = unsafe flistxattr(descriptor, &names, size, 0)
      if count > 0 {
        let all = names.prefix(count).split(separator: 0).map {
          String(decoding: $0.map(UInt8.init(bitPattern:)), as: UTF8.self)
        }
        for name in all {
          let length = unsafe fgetxattr(descriptor, name, nil, 0, 0, 0)
          guard length >= 0 else { continue }
          var value = [UInt8](repeating: 0, count: length)
          if unsafe fgetxattr(descriptor, name, &value, length, 0, 0) >= 0 {
            attributes[name] = Data(value)
          }
        }
      }
    }
    var access: String?
    if let list = unsafe acl_get_fd_np(descriptor, ACL_TYPE_EXTENDED) {
      defer { unsafe acl_free(UnsafeMutableRawPointer(list)) }
      if let text = unsafe acl_to_text(list, nil) {
        defer { unsafe acl_free(text) }
        access = unsafe String(cString: text)
      }
    }
    return FolderFacts(
      mode: status.st_mode & 0o7777, owner: status.st_uid, group: status.st_gid,
      flags: status.st_flags, attributes: attributes, access: access)
  }

  /// Gives this folder what another one was like. What the user may not do is left out, and it is no reason to stop.
  fileprivate func apply(_ facts: FolderFacts) {
    _ = fchown(descriptor, facts.owner, facts.group)
    _ = fchmod(descriptor, facts.mode)
    for (name, value) in facts.attributes {
      let bytes = [UInt8](value)
      // SAFETY: the bytes live for the length of the call.
      _ = unsafe fsetxattr(descriptor, name, bytes, bytes.count, 0, 0)
    }
    if let text = facts.access, let list = unsafe acl_from_text(text) {
      defer { unsafe acl_free(UnsafeMutableRawPointer(list)) }
      _ = unsafe acl_set_fd_np(descriptor, list, ACL_TYPE_EXTENDED)
    }
    // A flag that locks it would stay for good, so only the one that hides comes back.
    _ = fchflags(descriptor, facts.flags & UInt32(UF_HIDDEN))
  }

  /// Opens a folder below this one, and makes what is missing of the way. What a user makes is for him only, and what
  /// root makes in the library of everybody is not.
  package func making(_ relative: String) throws(FileProblem) -> Folder {
    try make(relative).folder
  }

  /// Opens a folder below this one, and says which ones were made on the way.
  package func make(_ relative: String) throws(FileProblem) -> (folder: Folder, made: [Folder]) {
    var folder = self
    var made: [Folder] = []
    for part in relative.split(separator: "/").map(String.init) {
      try folder.check(part)
      // SAFETY: the name ends with zero.
      let isMade = unsafe mkdirat(folder.descriptor, part, getuid() == 0 ? 0o755 : 0o700) == 0
      if !isMade, errno != EEXIST { throw FileProblem(path: folder.place(part), code: errno) }
      folder = try folder.folder(part)
      if isMade { made.append(folder) }
    }
    return (folder, made)
  }

  /// Gives folders that were made what they were like. It comes last, because they may not allow to make more.
  package static func restore(_ made: [Folder], like known: [String: FolderFacts]) {
    for folder in made.reversed() {
      if let facts = known[folder.path] { folder.apply(facts) }
    }
  }

  /// Writes a file so that either the old or the new content is there, also when the power fails.
  package func write(_ data: Data, as name: String) throws(FileProblem) {
    try check(name)
    let draft = ".\(name).draft"
    // SAFETY: the names end with zero, here and below.
    unsafe unlinkat(descriptor, draft, 0)
    let flags = O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC
    let file = unsafe openat(descriptor, draft, flags, 0o600)
    guard file >= 0 else { throw FileProblem(path: place(draft), code: errno) }
    defer { close(file) }
    var rest = [UInt8](data)[...]
    while !rest.isEmpty {
      // SAFETY: the bytes live for the length of the call.
      let count = rest.withUnsafeBytes {
        unsafe Darwin.write(file, $0.baseAddress, $0.count)
      }
      if count < 0, errno == EINTR { continue }
      guard count > 0 else { throw FileProblem(path: place(draft), code: errno) }
      rest = rest.dropFirst(count)
    }
    guard fcntl(file, F_FULLFSYNC) == 0 || fsync(file) == 0,
      unsafe renameat(descriptor, draft, descriptor, name) == 0
    else { throw FileProblem(path: place(name), code: errno) }
    fsync(descriptor)
  }

  /// Whether the user may change what is in it.
  package func mayChange() -> Bool {
    // SAFETY: "." ends with zero.
    unsafe faccessat(descriptor, ".", W_OK | X_OK, 0) == 0
  }

  /// Removes a folder, only when nothing is in it.
  package func removeEmpty(_ name: String) throws(FileProblem) {
    try check(name)
    // SAFETY: the name ends with zero.
    guard unsafe unlinkat(descriptor, name, AT_REMOVEDIR) == 0 else {
      throw FileProblem(path: place(name), code: errno)
    }
  }

  /// Removes a plain file that this program wrote itself.
  package func removeOwnFile(_ name: String) throws(FileProblem) {
    guard try identity(of: name).kind == .file else {
      throw FileProblem(path: place(name), code: EFTYPE)
    }
    // SAFETY: the name ends with zero.
    guard unsafe unlinkat(descriptor, name, 0) == 0 else {
      throw FileProblem(path: place(name), code: errno)
    }
  }
}
