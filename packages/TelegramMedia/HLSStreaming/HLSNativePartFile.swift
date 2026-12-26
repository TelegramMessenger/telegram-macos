import Foundation

#if !os(Windows)
@available(macOS 10.15.4, *)
private func writeHLSPart(initialization: Data, segment: Data, to url: URL, replacing: Bool) throws {
    let temporary = url.appendingPathExtension(UUID().uuidString)
    let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, replacing ? 0o600 : 0o666)
    guard descriptor >= 0 else { throw hlsPartFileError() }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    var moved = false
    defer { if !moved { unlink(temporary.path) } }
    try handle.write(contentsOf: initialization)
    try handle.write(contentsOf: segment)
    if replacing {
        var destination = stat()
        if lstat(url.path, &destination) == 0 {
            if destination.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
               fchmod(descriptor, destination.st_mode & 0o777) != 0 {
                throw hlsPartFileError()
            }
        } else if errno != ENOENT {
            throw hlsPartFileError()
        }
    }
    try handle.close()
    let result = replacing ? rename(temporary.path, url.path) : link(temporary.path, url.path)
    guard result == 0 else { throw hlsPartFileError() }
    moved = replacing
}

private func hlsPartFileError() -> NSError {
    return NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
}
#endif

public func writeHLSNativePart(initialization: Data, segment: Data, to url: URL) throws {
    #if !os(Windows)
    if #available(macOS 10.15.4, *), segment.count >= 1024 * 1024, !initialization.isEmpty,
       !FileManager.default.fileExists(atPath: url.path),
       (try? writeHLSPart(initialization: initialization, segment: segment, to: url, replacing: false)) != nil {
        return
    }
    #endif
    #if os(Linux) || os(Android)
    try writeHLSPart(initialization: initialization, segment: segment, to: url, replacing: true)
    #else
    if segment.count >= 1024 * 1024, initialization.isEmpty {
        try segment.write(to: url, options: .atomic)
        return
    }
    var combined = Data()
    combined.reserveCapacity(initialization.count + segment.count)
    combined.append(initialization)
    combined.append(segment)
    try combined.write(to: url, options: .atomic)
    #endif
}
