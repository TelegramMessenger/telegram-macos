import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit
import LocalAgent

enum AIAssistantMediaCache {
    private final class Entry {
        weak var mediaBox: MediaBox?
        var resources: Set<MediaResourceId>

        init(mediaBox: MediaBox, resources: Set<MediaResourceId>) {
            self.mediaBox = mediaBox
            self.resources = resources
        }
    }

    private static let lock = NSRecursiveLock()
    private static var entries: [ObjectIdentifier: Entry] = [:]
    private static let observers: [NSObjectProtocol] = [
        NotificationCenter.default.addObserver(forName: LocalAgentPasscodeGate.didChange, object: nil, queue: nil) { _ in
            if LocalAgentPasscodeGate.shared.isLocked { clear() }
        },
        NotificationCenter.default.addObserver(forName: Notification.Name("NSApplicationWillTerminateNotification"), object: nil, queue: nil) { _ in
            clear(waitingUpTo: 3)
        }
    ]

    static func resource(_ name: String) -> LocalFileMediaResource {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in name.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return LocalFileMediaResource(fileId: Int64(bitPattern: hash & 0x7fff_ffff_ffff_ffff))
    }

    private static func register(_ id: MediaResourceId, mediaBox: MediaBox) {
        _ = observers
        entries = entries.filter { $0.value.mediaBox != nil }
        let key = ObjectIdentifier(mediaBox)
        if entries[key] == nil { entries[key] = Entry(mediaBox: mediaBox, resources: []) }
        entries[key]?.resources.insert(id)
    }

    static func store(_ data: Data, resource: LocalFileMediaResource, mediaBox: MediaBox, authorized: () -> Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard authorized(), !LocalAgentPasscodeGate.shared.isLocked else { return }
        register(resource.id, mediaBox: mediaBox)
        mediaBox.trackResourceStorage(resource.id)
        mediaBox.resumeResourceStorage(resource.id)
        mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
    }

    static func removeLegacyCopies(directory: URL, mediaBox: MediaBox) {
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return }
        var ids = Set<MediaResourceId>()
        for case let file as URL in files {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let name = file.lastPathComponent
            if name.hasPrefix("file-") {
                ids.insert(resource("attachment:" + name).id)
            } else if name.hasPrefix("voice-") {
                ids.insert(resource(name).id)
            }
        }
        guard !ids.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        for id in ids { register(id, mediaBox: mediaBox) }
        mediaBox.purgeResourceStorage(Array(ids), scanDirectories: true)
    }

    private static func clear(waitingUpTo timeout: Double? = nil) {
        let group = DispatchGroup()
        lock.lock()
        entries = entries.filter { $0.value.mediaBox != nil }
        for entry in entries.values {
            guard let mediaBox = entry.mediaBox, !entry.resources.isEmpty else { continue }
            group.enter()
            mediaBox.purgeResourceStorage(Array(entry.resources), completion: { group.leave() })
        }
        lock.unlock()
        if let timeout {
            _ = group.wait(timeout: .now() + timeout)
        }
    }
}
