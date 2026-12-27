import Darwin

/// The programs that run now.
package enum Processes {
  /// Each process whose program can be read, with the path of it.
  package static func all() -> [(process: Int32, path: String)] {
    // Without a buffer the call only counts.
    let count = proc_listallpids(nil, 0)
    guard count > 0 else { return [] }
    // Some start between the two calls.
    var processes = [Int32](repeating: 0, count: Int(count) + 256)
    let size = Int32(processes.count * MemoryLayout<Int32>.size)
    // SAFETY: the size is that of the buffer.
    let found = unsafe proc_listallpids(&processes, size)
    return processes.prefix(max(0, Int(found))).compactMap { process in
      var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
      // SAFETY: the size is that of the buffer.
      let length = unsafe proc_pidpath(process, &path, UInt32(path.count))
      guard length > 0 else { return nil }
      return (
        process,
        String(decoding: path.prefix(Int(length)).map(UInt8.init(bitPattern:)), as: UTF8.self)
      )
    }
  }
}
