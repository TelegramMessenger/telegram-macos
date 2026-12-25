import Dispatch
import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#elseif canImport(Musl)
import Musl
#endif

public extension PlatformRegularFiles {
    func observeDirectory(_ path: String, includingItself: Bool = false, queue: DispatchQueue, _ changed: @escaping (_ isGone: Bool) -> Void) -> PlatformObservation? {
        #if canImport(Darwin)
        let descriptor = open(path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: includingItself ? [.write, .delete, .rename, .revoke] : .write, queue: queue)
        source.setEventHandler { changed(!source.data.isDisjoint(with: [.delete, .revoke])) }
        #elseif os(Linux)
        let descriptor = inotify_init1(Int32(IN_NONBLOCK | IN_CLOEXEC))
        guard descriptor >= 0 else { return nil }
        let entries = IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO, itself = IN_DELETE_SELF | IN_MOVE_SELF
        let name = Array((path as NSString).lastPathComponent.utf8)
        let parent = includingItself ? inotify_add_watch(descriptor, (path as NSString).deletingLastPathComponent, UInt32(IN_ONLYDIR | IN_DELETE)) : -1
        let directory = inotify_add_watch(descriptor, path, UInt32(IN_ONLYDIR | entries | (includingItself ? itself : 0)))
        guard directory >= 0 else {
            close(descriptor)
            return nil
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler {
            var bytes = [UInt8](repeating: 0, count: 4096)
            let count = read(descriptor, &bytes, bytes.count), header = MemoryLayout<inotify_event>.size
            var offset = 0, isChanged = false, isGone = false
            func field(_ index: Int) -> UInt32 { bytes[offset + index ..< offset + index + 4].reversed().reduce(0) { $0 << 8 | UInt32($1) } }
            while offset + header <= count {
                let watch = Int32(bitPattern: field(0)), mask = field(4), end = offset + header + Int(field(12))
                if parent >= 0, watch == parent, parent != directory {
                    isGone = isGone || bytes[offset + header ..< end].prefix { $0 != 0 }.elementsEqual(name)
                } else {
                    isGone = isGone || mask & UInt32(IN_IGNORED | IN_Q_OVERFLOW) != 0
                    isChanged = isChanged || mask & UInt32(IN_IGNORED) == 0
                }
                offset = end
            }
            if isChanged || isGone && includingItself { changed(isGone) }
        }
        #else
        return nil
        #endif
        #if canImport(Darwin) || os(Linux)
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return PlatformBlockObservation { source.cancel() }
        #endif
    }
}
