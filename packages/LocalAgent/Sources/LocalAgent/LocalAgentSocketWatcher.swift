import Foundation

final class LocalAgentSocketWatcher {
    static let retryDelay: TimeInterval = 5
    static let maxRearms = 16

    private enum Arming {
        case unchanged
        case moved
        case failed
    }

    let path: String
    private let queue: DispatchQueue
    private let changed: () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var watched: (path: String, device: dev_t, inode: ino_t)?
    private var cancelled = false

    init(path: String, queue: DispatchQueue = DispatchQueue(label: "LocalAgentSocketWatcher", qos: .utility), changed: @escaping () -> Void) {
        self.path = path
        self.queue = queue
        self.changed = changed
    }

    deinit {
        source?.cancel()
    }

    func start() {
        queue.async { [weak self] in
            self?.update()
        }
    }

    func cancel() {
        queue.async { [weak self] in
            guard let self else {
                return
            }
            self.cancelled = true
            self.source?.cancel()
            self.source = nil
            self.watched = nil
        }
    }

    var watchedDirectory: String? {
        return queue.sync { watched?.path }
    }

    static func isSocket(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFSOCK
    }

    static func nearestDirectory(of path: String) -> (path: String, device: dev_t, inode: ino_t)? {
        var directory = (path as NSString).deletingLastPathComponent
        while !directory.isEmpty {
            var info = stat()
            if stat(directory, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR {
                return (directory, info.st_dev, info.st_ino)
            }
            let parent = (directory as NSString).deletingLastPathComponent
            if parent == directory {
                break
            }
            directory = parent
        }
        return nil
    }

    private func update() {
        guard !cancelled else {
            return
        }
        var arming = rearm()
        var attempts = 1
        while arming == .moved && attempts < LocalAgentSocketWatcher.maxRearms {
            arming = rearm()
            attempts += 1
        }
        if arming != .unchanged {
            queue.asyncAfter(deadline: .now() + LocalAgentSocketWatcher.retryDelay) { [weak self] in
                self?.update()
            }
        }
        changed()
    }

    private func rearm() -> Arming {
        guard let directory = LocalAgentSocketWatcher.nearestDirectory(of: path) else {
            source?.cancel()
            source = nil
            watched = nil
            return .failed
        }
        if let watched, source != nil, watched.path == directory.path, watched.device == directory.device, watched.inode == directory.inode {
            return .unchanged
        }
        let descriptor = open(directory.path, O_EVTONLY)
        guard descriptor >= 0 else {
            source?.cancel()
            source = nil
            watched = nil
            return .failed
        }
        let next = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename, .revoke], queue: queue)
        next.setEventHandler { [weak self] in
            self?.update()
        }
        next.setCancelHandler {
            close(descriptor)
        }
        next.resume()
        source?.cancel()
        source = next
        watched = directory
        return .moved
    }
}
