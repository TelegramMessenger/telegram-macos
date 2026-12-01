import Foundation
import Darwin

public enum AIAssistantCallAudio {
    static let folderName = "assistant-call-audio"
    static var base = FileManager.default.temporaryDirectory
    static var legacyAge: TimeInterval = 600
    private static let lock = NSLock()
    private static var session: URL?
    private static var inUse = Set<String>()
    private static var observer: NSObjectProtocol?
    private static let sweepQueue = DispatchQueue(label: "telegram.assistant.call-audio-sweep", qos: .utility)

    static var root: URL {
        return base.appendingPathComponent(folderName)
    }

    public static func prepare() {
        lock.lock()
        defer { lock.unlock() }
        guard observer == nil else { return }
        scheduleSweep(base: base)
        observer = NotificationCenter.default.addObserver(forName: Notification.Name("NSApplicationWillTerminateNotification"), object: nil, queue: nil) { _ in
            removeSession()
        }
    }

    static func scheduleSweep(base: URL) {
        sweepQueue.async {
            sweep(base: base)
        }
    }

    static func waitForSweeps() {
        sweepQueue.sync {}
    }

    static func holdSweeps() -> () -> Void {
        let entered = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        sweepQueue.async {
            entered.signal()
            gate.wait()
        }
        entered.wait()
        return { gate.signal() }
    }

    static func sweep() {
        sweep(base: base)
    }

    static func sweep(base: URL) {
        let manager = FileManager.default
        let root = base.appendingPathComponent(folderName)
        if let names = try? manager.contentsOfDirectory(atPath: root.path) {
            for name in names {
                guard let prefix = name.split(separator: "-").first, let pid = Int32(prefix), pid > 0, pid != getpid() else { continue }
                if kill(pid, 0) != 0, errno == ESRCH { try? manager.removeItem(at: root.appendingPathComponent(name)) }
            }
        }
        guard let names = try? manager.contentsOfDirectory(atPath: base.path) else {
            return
        }
        for name in names where name.hasPrefix("ai-assistant-call-") || name.hasPrefix("ai-assistant-live-") {
            let path = base.appendingPathComponent(name).path
            let modified = (try? manager.attributesOfItem(atPath: path))?[.modificationDate] as? Date ?? .distantPast
            if Date().timeIntervalSince(modified) > legacyAge { try? manager.removeItem(atPath: path) }
        }
    }

    public static func makeDirectory() throws -> URL {
        lock.lock()
        defer { lock.unlock() }
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        let current: URL
        if let session, manager.fileExists(atPath: session.path) {
            current = session
        } else {
            current = root.appendingPathComponent("\(getpid())-" + UUID().uuidString)
            try manager.createDirectory(at: current, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            session = current
        }
        let call = current.appendingPathComponent("call-" + UUID().uuidString)
        try manager.createDirectory(at: call, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        inUse.insert(call.lastPathComponent)
        return call
    }

    public static func release(_ directory: URL) {
        lock.lock()
        defer { lock.unlock() }
        inUse.remove(directory.lastPathComponent)
        try? FileManager.default.removeItem(at: directory)
    }

    public static func removeUnused() {
        lock.lock()
        defer { lock.unlock() }
        guard let session, let entries = try? FileManager.default.contentsOfDirectory(at: session, includingPropertiesForKeys: nil) else { return }
        for entry in entries where !inUse.contains(entry.lastPathComponent) {
            try? FileManager.default.removeItem(at: entry)
        }
    }

    static func removeSession() {
        lock.lock()
        defer { lock.unlock() }
        if let session {
            try? FileManager.default.removeItem(at: session)
        }
        session = nil
        inUse.removeAll()
    }
}
