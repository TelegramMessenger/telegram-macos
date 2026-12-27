#if os(Linux)
import Foundation

public func otherVolumes() throws -> [URL] {
    let name = UUID().uuidString, manager = FileManager.default, probe = manager.temporaryDirectory.appendingPathComponent(name)
    try Data().write(to: probe)
    defer { try? manager.removeItem(at: probe) }
    return ["/dev/shm", "/var/tmp", manager.currentDirectoryPath].map { URL(fileURLWithPath: $0) }.filter { folder in
        let moved = folder.appendingPathComponent(name)
        guard rename(probe.path, moved.path) != 0 else { return rename(moved.path, probe.path) != 0 }
        return errno == EXDEV
    }
}
#endif
