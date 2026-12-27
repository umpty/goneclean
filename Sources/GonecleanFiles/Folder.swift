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

  package var reason: String {
    // SAFETY: strerror returns a string that ends with zero, and it is copied at once.
    unsafe String(cString: strerror(code))
  }

  package var description: String { "\(path): \(reason)" }
}

/// What a file is, so that another one in its place is noticed.
package struct FileIdentity: Codable, Hashable, Sendable {
  package enum Kind: String, Codable, Sendable { case folder, file, link, other }

  package let device: Int32
  package let number: UInt64
  package let born: Int64
  package let kind: Kind
  package let owner: UInt32
  /// Whether macOS keeps everybody from changing it.
  package let isProtected: Bool

  package init(
    device: Int32, number: UInt64, born: Int64, kind: Kind, owner: UInt32,
    isProtected: Bool = false
  ) {
    self.isProtected = isProtected
    self.device = device
    self.number = number
    self.born = born
    self.kind = kind
    self.owner = owner
  }

  fileprivate init(_ status: stat) {
    device = status.st_dev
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
    return FileIdentity(status)
  }

  /// What is there under a name, without following it when it is a link.
  package func identity(of name: String) throws(FileProblem) -> FileIdentity {
    try check(name)
    var status = stat()
    // SAFETY: the name ends with zero, and the status belongs to this call.
    guard unsafe fstatat(descriptor, name, &status, AT_SYMLINK_NOFOLLOW) == 0 else {
      throw FileProblem(path: place(name), code: errno)
    }
    return FileIdentity(status)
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

  /// Opens a folder below this one, and makes what is missing of the way. What a user makes is for him only, and what
  /// root makes in the library of everybody is not.
  package func making(_ relative: String) throws(FileProblem) -> Folder {
    var folder = self
    for part in relative.split(separator: "/").map(String.init) {
      try folder.check(part)
      // SAFETY: the name ends with zero.
      if unsafe mkdirat(folder.descriptor, part, getuid() == 0 ? 0o755 : 0o700) != 0,
        errno != EEXIST
      {
        throw FileProblem(path: folder.place(part), code: errno)
      }
      folder = try folder.folder(part)
    }
    return folder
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
