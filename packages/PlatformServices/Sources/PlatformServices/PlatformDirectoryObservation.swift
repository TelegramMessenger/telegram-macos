import Dispatch
import Foundation
#if os(Windows)
import WinSDK
#elseif canImport(Glibc)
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
            let count = read(descriptor, &bytes, bytes.count)
            let result = Self.parseInotifyEvents(bytes, count: count, headerSize: MemoryLayout<inotify_event>.size, parent: parent, directory: directory, name: name, ignoredMask: UInt32(IN_IGNORED), overflowMask: UInt32(IN_Q_OVERFLOW))
            if result.isChanged || result.isGone && includingItself { changed(result.isGone) }
        }
        #elseif os(Windows)
        guard let watch = DirectoryWatch(path, includingItself: includingItself, queue: queue, changed) else { return nil }
        return PlatformBlockObservation { watch.stop() }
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

extension PlatformRegularFiles {
    static func parseInotifyEvents(_ bytes: [UInt8], count: Int, headerSize: Int, parent: Int32, directory: Int32, name: [UInt8], ignoredMask: UInt32, overflowMask: UInt32) -> (isChanged: Bool, isGone: Bool) {
        let limit = min(max(0, count), bytes.count)
        guard headerSize >= 16 else { return (false, false) }
        var offset = 0, isChanged = false, isGone = false
        func field(_ index: Int) -> UInt32 { bytes[offset + index ..< offset + index + 4].reversed().reduce(0) { $0 << 8 | UInt32($1) } }
        while offset <= limit - headerSize {
            let watch = Int32(bitPattern: field(0)), mask = field(4)
            let payloadStart = offset + headerSize
            guard let nameLength = Int(exactly: field(12)), nameLength <= limit - payloadStart else { break }
            let end = payloadStart + nameLength
            if parent >= 0, watch == parent, parent != directory {
                isGone = isGone || bytes[payloadStart ..< end].prefix { $0 != 0 }.elementsEqual(name)
            } else {
                isGone = isGone || mask & (ignoredMask | overflowMask) != 0
                isChanged = isChanged || mask & ignoredMask == 0
            }
            offset = end
        }
        return (isChanged, isGone)
    }

    static func isDotDirectoryEntry(_ first: UInt16, _ second: UInt16, _ third: UInt16) -> Bool {
        first == 0 || (first == 0x2e && (second == 0 || (second == 0x2e && third == 0)))
    }

    static func directorySearchPattern(_ place: [UInt16]) -> [UInt16]? {
        guard !place.isEmpty else { return nil }
        return (place.last == 0x5c ? place : place + [0x5c]) + [0x2a, 0]
    }
}

#if os(Windows)
private final class DirectoryWatch {
    private static let slots = DispatchSemaphore(value: 128)
    private let stopped: HANDLE, includingItself: Bool, queue: DispatchQueue, changed: (Bool) -> Void
    private let lock = NSLock()
    private var isStopped = false, pending: Bool?
    private var directory: HANDLE?, entries: HANDLE?, parent: HANDLE?, place: [WCHAR] = [], hadEntries = false

    init?(_ path: String, includingItself: Bool, queue: DispatchQueue, _ changed: @escaping (Bool) -> Void) {
        guard !path.utf8.contains(0), let stopped = CreateEventW(nil, true, false, nil) else { return nil }
        (self.stopped, self.includingItself, self.queue, self.changed) = (stopped, includingItself, queue, changed)
        directory = Self.opened(CreateFileW(nativePath(path), DWORD(FILE_READ_ATTRIBUTES), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                                            nil, DWORD(OPEN_EXISTING), DWORD(FILE_FLAG_BACKUP_SEMANTICS), nil))
        entries = Self.watch(nativePath(path), FILE_NOTIFY_CHANGE_FILE_NAME | FILE_NOTIFY_CHANGE_DIR_NAME)
        guard directory != nil, entries != nil, !isRemoved, Self.slots.wait(timeout: .now()) == .success else { return nil }
        lookAround()
        DispatchQueue(label: "DirectoryWatch").async { [self] in
            serve()
            close()
        }
    }

    deinit {
        close()
        CloseHandle(stopped)
    }

    func stop() {
        lock.withLock { isStopped = true }
        SetEvent(stopped)
        Self.slots.signal()
    }

    private func close() {
        [entries, parent].compactMap { $0 }.forEach { FindCloseChangeNotification($0) }
        if let directory { CloseHandle(directory) }
        (directory, entries, parent) = (nil, nil, nil)
    }

    private func serve() {
        while true {
            let handles = [stopped, entries, parent].filter { $0 != nil }
            let signal = WaitForMultipleObjects(DWORD(handles.count), handles, false, INFINITE)
            guard signal == 1 || signal == 2 else { return }
            let isChanged = signal == 1, isWatched = FindNextChangeNotification(handles[Int(signal)])
            if !isChanged, !isWatched {
                FindCloseChangeNotification(parent)
                parent = nil
            }
            let isGone = isRemoved || isChanged && !isWatched, hadEntries = hadEntries, isMoved = !isGone && lookAround()
            if includingItself ? isChanged || isMoved || isGone : !isGone || hadEntries { report(isGone) }
            guard !isGone else { return }
        }
    }

    @discardableResult
    private func lookAround() -> Bool {
        guard includingItself else {
            hadEntries = hasEntries
            return false
        }
        var isMoved = false
        while case let current = currentPlace, current != place {
            if let parent { FindCloseChangeNotification(parent) }
            (parent, place, isMoved) = (Self.watchParent(of: current), current, true)
        }
        return isMoved
    }

    private func report(_ isGone: Bool) {
        let isFirst: Bool = lock.withLock {
            defer { pending = isGone || pending == true }
            return pending == nil
        }
        guard isFirst else { return }
        queue.async { [self] in
            let report: Bool? = lock.withLock {
                defer { pending = nil }
                return isStopped ? nil : pending
            }
            if let report { changed(report) }
        }
    }

    private var isRemoved: Bool {
        var info = FILE_STANDARD_INFO()
        return !GetFileInformationByHandleEx(directory, FileStandardInfo, &info, DWORD(MemoryLayout<FILE_STANDARD_INFO>.size)) || info.DeletePending != 0
    }

    private var currentPlace: [WCHAR] {
        var path = [WCHAR](repeating: 0, count: 1 << 15)
        let length = Int(GetFinalPathNameByHandleW(directory, &path, DWORD(path.count), 0))
        return length > 0 && length < path.count ? Array(path.prefix(length)) : []
    }

    private var hasEntries: Bool {
        guard let pattern = PlatformRegularFiles.directorySearchPattern(currentPlace) else { return false }
        var info = WIN32_FIND_DATAW()
        guard let search = FindFirstFileW(pattern, &info), search != INVALID_HANDLE_VALUE else { return false }
        defer { FindClose(search) }
        repeat {
            if !PlatformRegularFiles.isDotDirectoryEntry(info.cFileName.0, info.cFileName.1, info.cFileName.2) { return true }
        } while FindNextFileW(search, &info)
        return false
    }

    private static func watchParent(of place: [WCHAR]) -> HANDLE? {
        guard let end = place.lastIndex(of: 0x5c), end < place.count - 1 else { return nil }
        return watch(place[...end] + [0], FILE_NOTIFY_CHANGE_DIR_NAME)
    }

    private static func watch(_ path: [WCHAR], _ changes: Int32) -> HANDLE? {
        opened(FindFirstChangeNotificationW(path, false, DWORD(changes)))
    }

    private static func opened(_ handle: HANDLE?) -> HANDLE? { handle == INVALID_HANDLE_VALUE ? nil : handle }
}
#endif
