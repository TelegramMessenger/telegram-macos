import Foundation
import Postbox
import TelegramCore
import TelegramMediaImages
import SwiftSignalKit
import LocalAgent

public final class AIAssistantMediaResource: LocalMediaBoxResource {
    private let digest: String
    public let size: Int64? = nil

    init(digest: String) { self.digest = digest }

    public init(decoder: EnginePostboxDecoder) {
        let digest = decoder.decodeStringForKey("d", orElse: "")
        self.digest = digest.count == 64 && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } ? digest : AIAssistantHistory.mediaDigest(Data(UUID().uuidString.utf8))
    }

    public func encode(_ encoder: EnginePostboxEncoder) { encoder.encodeString(digest, forKey: "d") }
    var mediaId: EngineMedia.Id { EngineMedia.Id(namespace: .min, id: Int64(bitPattern: UInt64(digest.prefix(16), radix: 16) ?? 0)) }
    public var id: EngineRawMediaResourceId { EngineRawMediaResourceId("assistant-" + digest) }
    public func isEqual(to other: EngineRawMediaResource) -> Bool { id == other.id }
}

enum AIAssistantMediaCache {
    private typealias Purge = ([EngineRawMediaResourceId], Bool, @escaping () -> Void) -> Void
    private final class Entry {
        weak var owner: AnyObject?
        let purge: Purge
        var resources: Set<EngineRawMediaResourceId> = []
        init(owner: AnyObject, purge: @escaping Purge) { self.owner = owner; self.purge = purge }
    }

    private static let lock = NSRecursiveLock()
    private static var entries: [ObjectIdentifier: Entry] = [:]
    private static let observers: [NSObjectProtocol] = [
        NotificationCenter.default.addObserver(forName: LocalAgentPasscodeGate.didChange, object: nil, queue: nil) { _ in if LocalAgentPasscodeGate.shared.isLocked { clear() } },
        NotificationCenter.default.addObserver(forName: Notification.Name("NSApplicationWillTerminateNotification"), object: nil, queue: nil) { _ in clear(waitingUpTo: 3) }
    ]

    static func resource(_ name: String) -> AIAssistantMediaResource {
        AIAssistantMediaResource(digest: AIAssistantHistory.mediaDigest(Data(("assistant\u{0}" + name).utf8)))
    }

    private static func legacyResource(_ name: String) -> LocalFileMediaResource {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in name.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return LocalFileMediaResource(fileId: Int64(bitPattern: hash & 0x7fff_ffff_ffff_ffff))
    }

    private static func enginePurge(_ account: Account) -> Purge {
        { [weak account] ids, scan, done in
            guard let account else { done(); return }
            TelegramEngine(account: account).resources.purgeResourceStorage(ids.map(EngineMediaResource.Id.init), scanDirectories: scan, completion: done)
        }
    }

    private static func mediaBoxPurge(_ mediaBox: MediaBox) -> Purge {
        { [weak mediaBox] ids, scan, done in
            guard let mediaBox else { done(); return }
            mediaBox.purgeResourceStorage(ids, scanDirectories: scan, completion: done)
        }
    }

    private static func register(_ id: EngineRawMediaResourceId, owner: AnyObject, purge: @escaping Purge) {
        _ = observers
        entries = entries.filter { $0.value.owner != nil }
        let key = ObjectIdentifier(owner)
        if entries[key] == nil { entries[key] = Entry(owner: owner, purge: purge) }
        entries[key]?.resources.insert(id)
    }

    static func store(_ data: Data, resource: AIAssistantMediaResource, engine: TelegramEngine, authorized: () -> Bool) {
        lock.lock(); defer { lock.unlock() }
        guard authorized(), !LocalAgentPasscodeGate.shared.isLocked else { return }
        register(resource.id, owner: engine.account, purge: enginePurge(engine.account))
        let id = EngineMediaResource.Id(resource.id)
        engine.resources.trackResourceStorage(id)
        engine.resources.resumeResourceStorage(id)
        engine.resources.storeResourceData(id: id, data: data, synchronous: true)
    }

    static func store(_ data: Data, resource: AIAssistantMediaResource, mediaBox: MediaBox, authorized: () -> Bool) {
        lock.lock(); defer { lock.unlock() }
        guard authorized(), !LocalAgentPasscodeGate.shared.isLocked else { return }
        register(resource.id, owner: mediaBox, purge: mediaBoxPurge(mediaBox))
        mediaBox.trackResourceStorage(resource.id)
        mediaBox.resumeResourceStorage(resource.id)
        mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
    }

    static func removeLeftoverCopies(directory: URL, engine: TelegramEngine) {
        removeLeftoverCopies(directory: directory, owner: engine.account, purge: enginePurge(engine.account))
    }

    static func removeLeftoverCopies(directory: URL, mediaBox: MediaBox) {
        removeLeftoverCopies(directory: directory, owner: mediaBox, purge: mediaBoxPurge(mediaBox))
    }

    private static func removeLeftoverCopies(directory: URL, owner: AnyObject, purge: @escaping Purge) {
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return }
        var ids = Set<EngineRawMediaResourceId>()
        for case let file as URL in files {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let name = file.lastPathComponent, stem = file.deletingPathExtension().lastPathComponent
            if stem.hasPrefix("file-") {
                ids.insert(resource("attachment:" + name).id); ids.insert(resource("thumbnail:" + name).id)
                if UUID(uuidString: String(stem.dropFirst(5))) != nil { ids.insert(legacyResource("attachment:" + name).id) }
            } else if stem.hasPrefix("voice-") {
                ids.insert(resource(name).id)
                if UUID(uuidString: String(stem.dropFirst(6))) != nil { ids.insert(legacyResource(name).id) }
            }
        }
        guard !ids.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        for id in ids { register(id, owner: owner, purge: purge) }
        purge(Array(ids), true, {})
    }

    private static func clear(waitingUpTo timeout: Double? = nil) {
        let group = DispatchGroup()
        lock.lock()
        entries = entries.filter { $0.value.owner != nil }
        for entry in entries.values where entry.owner != nil && !entry.resources.isEmpty {
            group.enter()
            entry.purge(Array(entry.resources), false) { group.leave() }
        }
        lock.unlock()
        if let timeout { _ = group.wait(timeout: .now() + timeout) }
    }
}
