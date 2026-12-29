import Foundation
import Postbox
import TelegramCore
import TelegramMediaImages
import SwiftSignalKit
import LocalAgent

public final class AIAssistantMediaResource: LocalMediaBoxResource {
    private let digest: String
    public let size: Int64? = nil

    init(digest: String) {
        self.digest = digest
    }

    public init(decoder: PostboxDecoder) {
        let digest = decoder.decodeStringForKey("d", orElse: "")
        self.digest = digest.count == 64 && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } ? digest : AIAssistantHistory.mediaDigest(Data(UUID().uuidString.utf8))
    }

    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(digest, forKey: "d")
    }

    var mediaId: MediaId {
        MediaId(namespace: .min, id: Int64(bitPattern: UInt64(digest.prefix(16), radix: 16) ?? 0))
    }

    public var id: MediaResourceId {
        MediaResourceId("assistant-" + digest)
    }

    public func isEqual(to other: MediaResource) -> Bool {
        id == other.id
    }
}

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

    static func resource(_ name: String) -> AIAssistantMediaResource {
        AIAssistantMediaResource(digest: AIAssistantHistory.mediaDigest(Data(("assistant\u{0}" + name).utf8)))
    }

    private static func legacyResource(_ name: String) -> LocalFileMediaResource {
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

    static func store(_ data: Data, resource: AIAssistantMediaResource, mediaBox: MediaBox, authorized: () -> Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard authorized(), !LocalAgentPasscodeGate.shared.isLocked else { return }
        register(resource.id, mediaBox: mediaBox)
        mediaBox.trackResourceStorage(resource.id)
        mediaBox.resumeResourceStorage(resource.id)
        mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
    }

    static func removeLeftoverCopies(directory: URL, mediaBox: MediaBox) {
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return }
        var ids = Set<MediaResourceId>()
        for case let file as URL in files {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let name = file.lastPathComponent
            let stem = file.deletingPathExtension().lastPathComponent
            if stem.hasPrefix("file-") {
                ids.insert(resource("attachment:" + name).id)
                ids.insert(resource("thumbnail:" + name).id)
                if UUID(uuidString: String(stem.dropFirst(5))) != nil {
                    ids.insert(legacyResource("attachment:" + name).id)
                }
            } else if stem.hasPrefix("voice-") {
                ids.insert(resource(name).id)
                if UUID(uuidString: String(stem.dropFirst(6))) != nil {
                    ids.insert(legacyResource(name).id)
                }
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
