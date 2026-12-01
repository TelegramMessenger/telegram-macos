import Foundation

final class ImageDecodeServiceProgress {
    private final class Reference {
        weak var value: ImageDecodeServiceProgress?
        init(_ value: ImageDecodeServiceProgress) { self.value = value }
    }

    private static let registryLock = NSLock()
    private static var registry: [ImageDecodeProcessIdentity: Reference] = [:]
    private let lock = NSLock()
    private var completedWork: UInt64 = 0
    private var lastReply: TimeInterval = 0

    static func shared(process: ImageDecodeProcessIdentity?) -> ImageDecodeServiceProgress {
        guard let process else { return ImageDecodeServiceProgress() }
        registryLock.lock()
        defer { registryLock.unlock() }
        if let existing = registry[process]?.value { return existing }
        registry = registry.filter { $0.value.value != nil }
        let progress = ImageDecodeServiceProgress()
        registry[process] = Reference(progress)
        return progress
    }

    var lastProgressTime: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return lastReply
    }

    func noteReply() {
        lock.lock()
        lastReply = ProcessInfo.processInfo.systemUptime
        lock.unlock()
    }

    func heartbeat(completed: UInt64) {
        lock.lock()
        if completed > completedWork {
            completedWork = completed
            lastReply = ProcessInfo.processInfo.systemUptime
        }
        lock.unlock()
    }
}
