import Darwin

/// The space that something takes on the disk.
package struct Measure: Equatable, Sendable {
  package var bytes: Int64
  /// Folders that could not be opened, so that the number is too low.
  package var unread: Int

  package init(bytes: Int64 = 0, unread: Int = 0) {
    self.bytes = bytes
    self.unread = unread
  }

  package static func + (first: Measure, second: Measure) -> Measure {
    Measure(bytes: first.bytes + second.bytes, unread: first.unread + second.unread)
  }

  private struct Link: Hashable {
    let device: Int32
    let number: UInt64
  }

  /// Adds up everything below a path. Links are not followed, and other disks are left out.
  package static func of(_ path: String, isCancelled: () -> Bool = { false }) -> Measure {
    var measure = Measure()
    var seen: Set<Link> = []
    guard let start = unsafe strdup(path) else { return Measure(unread: 1) }
    defer { unsafe free(start) }
    var paths: [UnsafeMutablePointer<CChar>?] = unsafe [start, nil]
    // SAFETY: the list ends with nil and lives until fts_close.
    guard let tree = unsafe fts_open(&paths, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else {
      return Measure(unread: 1)
    }
    defer { unsafe fts_close(tree) }
    // SAFETY: an entry and its status are read before the next fts_read.
    while let entry = unsafe fts_read(tree) {
      if isCancelled() { break }
      switch Int32(unsafe entry.pointee.fts_info) {
      case FTS_DP: continue
      case FTS_DNR, FTS_ERR, FTS_NS: measure.unread += 1
      default:
        guard let status = unsafe entry.pointee.fts_statp?.pointee else { continue }
        if status.st_nlink > 1, status.st_mode & S_IFMT != S_IFDIR,
          !seen.insert(Link(device: status.st_dev, number: status.st_ino)).inserted
        {
          continue
        }
        measure.bytes += Int64(status.st_blocks) * 512
      }
    }
    return measure
  }
}
