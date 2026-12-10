import Darwin
import Foundation

@available(macOS 10.15.4, *)
private func writeFreshHLSPart(initialization: Data, segment: Data, to url: URL) -> Bool {
    let temporary = url.appendingPathExtension(UUID().uuidString)
    let descriptor = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o666)
    guard descriptor >= 0 else { return false }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    var published = false
    defer { if !published { unlink(temporary.path) } }
    do {
        try handle.write(contentsOf: initialization)
        try handle.write(contentsOf: segment)
        try handle.close()
        published = renamex_np(temporary.path, url.path, UInt32(RENAME_EXCL)) == 0
        return published
    } catch {
        return false
    }
}

func writeHLSNativePart(initialization: Data, segment: Data, to url: URL) throws {
    if segment.count >= 1024 * 1024 {
        if initialization.isEmpty {
            try segment.write(to: url, options: .atomic)
            return
        }
        if #available(macOS 10.15.4, *), !FileManager.default.fileExists(atPath: url.path),
           writeFreshHLSPart(initialization: initialization, segment: segment, to: url) {
            return
        }
    }
    var combined = Data()
    combined.reserveCapacity(initialization.count + segment.count)
    combined.append(initialization)
    combined.append(segment)
    try combined.write(to: url, options: .atomic)
}
