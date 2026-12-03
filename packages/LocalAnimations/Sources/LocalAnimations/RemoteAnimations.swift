import Foundation
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramMediaResources

public struct RemoteAnimationManifest: Codable, Equatable {
    public struct Entry: Codable, Equatable {
        public var name: String
        public var ext: String
        public var sha256: String
        public var size: Int64
        public var remote: Bool
        public var messageId: Int32

        public init(name: String, ext: String = "tgs", sha256: String, size: Int64, remote: Bool, messageId: Int32) {
            self.name = name
            self.ext = ext
            self.sha256 = sha256
            self.size = size
            self.remote = remote
            self.messageId = messageId
        }

        private enum CodingKeys: String, CodingKey {
            case name, ext, sha256, size, remote, messageId
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.name = try container.decode(String.self, forKey: .name)
            self.ext = try container.decodeIfPresent(String.self, forKey: .ext) ?? "tgs"
            self.sha256 = try container.decode(String.self, forKey: .sha256)
            self.size = try container.decode(Int64.self, forKey: .size)
            self.remote = try container.decode(Bool.self, forKey: .remote)
            self.messageId = try container.decode(Int32.self, forKey: .messageId)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(self.name, forKey: .name)
            if self.ext != "tgs" {
                try container.encode(self.ext, forKey: .ext)
            }
            try container.encode(self.sha256, forKey: .sha256)
            try container.encode(self.size, forKey: .size)
            try container.encode(self.remote, forKey: .remote)
            try container.encode(self.messageId, forKey: .messageId)
        }

        public var fileName: String {
            return remoteResourceKey(name: self.name, ext: self.ext)
        }
    }

    public var version: Int
    public var channelId: Int64
    public var username: String
    public var entries: [Entry]

    public init(version: Int, channelId: Int64, username: String, entries: [Entry]) {
        self.version = version
        self.channelId = channelId
        self.username = username
        self.entries = entries
    }

    public var formatted: Data {
        func quote(_ value: String) -> String {
            var result = "\""
            for scalar in value.unicodeScalars {
                switch scalar {
                case "\"":
                    result += "\\\""
                case "\\":
                    result += "\\\\"
                default:
                    if scalar.value < 0x20 || scalar.value > 0x7e {
                        result += String(format: "\\u%04x", scalar.value)
                    } else {
                        result.unicodeScalars.append(scalar)
                    }
                }
            }
            return result + "\""
        }
        var lines: [String] = ["{", " \"channelId\": \(self.channelId),"]
        if self.entries.isEmpty {
            lines.append(" \"entries\": [],")
        } else {
            lines.append(" \"entries\": [")
            for (index, entry) in self.entries.enumerated() {
                var fields: [(String, String)] = []
                if entry.ext != "tgs" {
                    fields.append(("ext", quote(entry.ext)))
                }
                fields.append(("messageId", "\(entry.messageId)"))
                fields.append(("name", quote(entry.name)))
                fields.append(("remote", entry.remote ? "true" : "false"))
                fields.append(("sha256", quote(entry.sha256)))
                fields.append(("size", "\(entry.size)"))
                lines.append("  {")
                for (fieldIndex, field) in fields.enumerated() {
                    lines.append("   \"\(field.0)\": \(field.1)" + (fieldIndex == fields.count - 1 ? "" : ","))
                }
                lines.append(index == self.entries.count - 1 ? "  }" : "  },")
            }
            lines.append(" ],")
        }
        lines.append(" \"username\": \(quote(self.username)),")
        lines.append(" \"version\": \(self.version)")
        lines.append("}")
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    public static var bundled: RemoteAnimationManifest? {
        guard let url = Bundle.module.url(forResource: "remote_animations", withExtension: "json"), let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(RemoteAnimationManifest.self, from: data)
    }

    public var channelPeerId: PeerId? {
        guard self.channelId != 0, !self.username.isEmpty else {
            return nil
        }
        return PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(self.channelId))
    }
}

public func remoteResourceKey(name: String, ext: String) -> String {
    return ext.isEmpty ? name : "\(name).\(ext)"
}

public final class RemoteAnimations: LocalBundleRemoteSource {
    public static let shared = RemoteAnimations(manifest: RemoteAnimationManifest.bundled)

    private enum ChannelState {
        case unknown
        case resolving
        case resolved(PeerId)
        case unavailable
    }

    private let queue = Queue(name: "org.telegram.RemoteAnimations", qos: .utility)
    private let channelPeerId: PeerId?
    private let username: String
    private let entries: [String: RemoteAnimationManifest.Entry]
    private let cache: RemoteAnimationsCache
    private let memory = Atomic<RemoteAnimationsMemory>(value: RemoteAnimationsMemory(byteLimit: RemoteAnimations.memoryByteLimit))
    private let verifiedOnDisk = Atomic<Set<String>>(value: Set())
    private let unwritten = Atomic<[String: Data]>(value: [:])

    private weak var account: Account?
    private var channel: ChannelState = .unknown
    private var pending: [String] = []
    private var running: String?
    private var failures: [String: (count: Int, at: Double)] = [:]
    private var waiters: [String: Bag<(Data) -> Void>] = [:]
    private let resolveDisposable = MetaDisposable()
    private let loadDisposable = MetaDisposable()
    private let prefetchDisposable = MetaDisposable()
    private let retryDisposable = MetaDisposable()
    private let connectionDisposable = MetaDisposable()
    private let emojiDisposable = MetaDisposable()
    public static let emojiOrderingTag = "#emojiordering"

    init(manifest: RemoteAnimationManifest?) {
        self.channelPeerId = manifest?.channelPeerId
        self.username = manifest?.username ?? ""
        var entries: [String: RemoteAnimationManifest.Entry] = [:]
        if manifest?.channelPeerId != nil {
            for entry in manifest?.entries ?? [] where entry.remote && entry.messageId > 0 && entry.size > 0 && entry.size <= RemoteAnimations.maximumSize && entry.sha256.count == 64 && entry.sha256.allSatisfy({ "0123456789abcdef".contains($0) }) && !entry.ext.isEmpty && entry.ext.count <= 8 && entry.ext.allSatisfy({ "abcdefghijklmnopqrstuvwxyz0123456789".contains($0) }) {
                entries[entry.fileName] = entry
            }
        }
        self.entries = entries
        let caches = NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true).first ?? NSTemporaryDirectory()
        self.cache = RemoteAnimationsCache(directory: (caches as NSString).appendingPathComponent("\(Bundle.main.bundleIdentifier ?? "telegram")/remote-animations"))
    }

    public static let maximumSize: Int64 = 2 * 1024 * 1024
    static let memoryByteLimit = 1024 * 1024

    public var isEnabled: Bool {
        return !self.entries.isEmpty
    }

    public func verifiedData(name: String, ext: String) -> Data? {
        return self.verifiedData(key: remoteResourceKey(name: name, ext: ext))
    }

    private func verifiedData(key name: String) -> Data? {
        guard let entry = self.entries[name] else {
            return nil
        }
        var cached: Data?
        _ = self.memory.modify { current in
            var current = current
            cached = current.take(name)
            return current
        }
        if let cached {
            return cached
        }
        if let data = self.unwritten.with({ $0[name] }) {
            return data
        }
        guard let data = self.cache.read(size: entry.size, sha256: entry.sha256) else {
            _ = self.verifiedOnDisk.modify { current in
                var current = current
                current.remove(name)
                return current
            }
            return nil
        }
        self.markVerifiedOnDisk(name)
        _ = self.memory.modify { current in
            var current = current
            current.insert(data, for: name)
            return current
        }
        return data
    }

    private func isAvailable(key name: String) -> Bool {
        guard let entry = self.entries[name] else {
            return false
        }
        if self.verifiedOnDisk.with({ $0.contains(name) }) || self.memory.with({ $0.contains(name) }) || self.unwritten.with({ $0[name] != nil }) {
            return true
        }
        guard self.cache.read(size: entry.size, sha256: entry.sha256) != nil else {
            return false
        }
        self.markVerifiedOnDisk(name)
        return true
    }

    private func markVerifiedOnDisk(_ name: String) {
        _ = self.verifiedOnDisk.modify { current in
            var current = current
            current.insert(name)
            return current
        }
    }

    public func availableData(name: String, ext: String) -> Signal<Data, NoError> {
        let name = remoteResourceKey(name: name, ext: ext)
        guard self.entries[name] != nil else {
            return .never()
        }
        return Signal { [weak self] subscriber in
            guard let self = self else {
                return EmptyDisposable
            }
            let index = Atomic<Int?>(value: nil)
            let cancelled = Atomic<Bool>(value: false)
            self.queue.async {
                if cancelled.with({ $0 }) {
                    return
                }
                if let data = self.verifiedData(key: name) {
                    subscriber.putNext(data)
                    subscriber.putCompletion()
                    return
                }
                let bag: Bag<(Data) -> Void>
                if let current = self.waiters[name] {
                    bag = current
                } else {
                    bag = Bag()
                    self.waiters[name] = bag
                }
                _ = index.swap(bag.add({ data in
                    subscriber.putNext(data)
                    subscriber.putCompletion()
                }))
                self.request([name], urgent: true)
            }
            return ActionDisposable { [weak self] in
                _ = cancelled.swap(true)
                self?.queue.async {
                    if let value = index.with({ $0 }) {
                        self?.waiters[name]?.remove(value)
                    }
                }
            }
        }
    }

    public func attach(account: Account) {
        guard self.channelPeerId != nil else {
            return
        }
        self.emojiDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(30.0, queue: self.queue) |> mapToSignal { [weak self] _ -> Signal<Void, NoError> in
            guard let self = self else {
                return .complete()
            }
            return self.updateEmojiOrdering(account: account)
        }).start())
        guard self.isEnabled else {
            return
        }
        self.queue.async {
            if self.account !== account {
                self.account = account
                self.channel = .unknown
                self.failures.removeAll()
                self.resolveDisposable.set(nil)
                self.loadDisposable.set(nil)
                self.running = nil
            }
            self.runNext()
        }
        self.connectionDisposable.set((account.network.connectionStatus
        |> map { status -> Bool in
            if case .online = status {
                return true
            }
            return false
        }
        |> distinctUntilChanged
        |> filter { $0 }
        |> deliverOn(self.queue)).start(next: { [weak self] _ in
            guard let self = self else {
                return
            }
            self.failures.removeAll()
            self.runNext()
        }))
        self.prefetchDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(15.0, queue: self.queue)).start(next: { [weak self] in
            guard let self = self else {
                return
            }
            self.request(self.entries.keys.sorted(), urgent: false)
        }))
    }

    private func updateEmojiOrdering(account: Account) -> Signal<Void, NoError> {
        let emojiHooks = RemoteAnimationsEmojiHooks.shared
        let maxSize = emojiHooks.maximumSize()
        guard let channelPeerId = self.channelPeerId, maxSize > 0 else {
            return .complete()
        }
        let installed = emojiHooks.installedVersion()
        let engine = TelegramEngine(account: account)
        return engine.peers.resolvePeerByName(name: self.username, referrer: nil)
        |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
            if case let .result(peer) = result {
                return .single(peer)
            }
            return .complete()
        }
        |> take(1)
        |> mapToSignal { peer -> Signal<[Message], NoError> in
            guard let peer = peer, peer.id == channelPeerId else {
                return .single([])
            }
            return engine.messages.searchMessages(location: .peer(peerId: peer.id, fromId: nil, tags: .file, reactions: nil, threadId: nil, minDate: nil, maxDate: nil), query: "", state: nil, limit: 50)
            |> map { $0.0.messages }
            |> take(1)
        }
        |> mapToSignal { messages -> Signal<Void, NoError> in
            var best: (Int, Message, TelegramMediaFile, Data)?
            for message in messages where message.id.peerId == channelPeerId {
                guard let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile, let version = RemoteAnimations.emojiOrderingVersion(fileName: file.fileName), version > installed, let size = file.size, size > 0, size <= Int64(maxSize), let signature = RemoteAnimations.emojiOrderingSignature(caption: message.text) else {
                    continue
                }
                if best == nil || version > best!.0 {
                    best = (version, message, file, signature)
                }
            }
            guard let (version, message, file, signature) = best else {
                return .complete()
            }
            let reference = FileMediaReference.message(message: MessageReference(message), media: file)
            return Signal { subscriber in
                let fetch = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .peer(channelPeerId), userContentType: .file, reference: reference.resourceReference(file.resource)).start()
                let data = (account.postbox.mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1)).start(next: { resource in
                    if resource.size <= Int64(maxSize), let bytes = resource.read(), bytes.count <= maxSize {
                        do {
                            try emojiHooks.installRemoteOrdering(bytes, signature)
                            Logger.shared.log("RemoteAnimations", "installed emoji ordering \(version)")
                        } catch {
                            Logger.shared.log("RemoteAnimations", "rejected emoji ordering \(version): \(error)")
                        }
                    }
                    subscriber.putCompletion()
                })
                return ActionDisposable {
                    fetch.dispose()
                    data.dispose()
                }
            }
            |> timeout(60.0, queue: Queue.concurrentDefaultQueue(), alternate: .complete())
        }
    }

    public static func emojiOrderingVersion(fileName: String?) -> Int? {
        guard let fileName = fileName, fileName.hasPrefix("emoji-ordering-"), fileName.hasSuffix(".json") else {
            return nil
        }
        let digits = fileName.dropFirst("emoji-ordering-".count).dropLast(".json".count)
        guard !digits.isEmpty, digits.count <= 6, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        return Int(digits)
    }

    public static func emojiOrderingSignature(caption: String) -> Data? {
        guard let last = caption.split(whereSeparator: { $0.isWhitespace }).last, let data = Data(base64Encoded: String(last)), data.count == 64 else {
            return nil
        }
        return data
    }

    public static func emojiOrderingCaption(version: Int, signature: Data) -> String {
        return "\(emojiOrderingTag) v\(version) \(signature.base64EncodedString())"
    }

    private func request(_ names: [String], urgent: Bool) {
        assert(self.queue.isCurrent())
        let missing = names.filter { !self.isAvailable(key: $0) }
        if urgent {
            self.pending.removeAll(where: { missing.contains($0) })
            self.pending.insert(contentsOf: missing, at: 0)
        } else {
            for name in missing where !self.pending.contains(name) {
                self.pending.append(name)
            }
        }
        self.runNext()
    }

    private static func backoff(_ count: Int) -> Double {
        return min(600.0, 15.0 * pow(2.0, Double(max(0, count - 1))))
    }

    private func scheduleRetry() {
        let now = CFAbsoluteTimeGetCurrent()
        let next = self.pending.compactMap { name -> Double? in
            guard let failure = self.failures[name] else {
                return nil
            }
            return failure.at + RemoteAnimations.backoff(failure.count) - now
        }.min()
        guard let delayValue = next else {
            self.retryDisposable.set(nil)
            return
        }
        self.retryDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(max(1.0, delayValue), queue: self.queue)).start(next: { [weak self] in
            self?.runNext()
        }))
    }

    private func markFailed(_ names: [String]) {
        let now = CFAbsoluteTimeGetCurrent()
        for name in names {
            let count = (self.failures[name]?.count ?? 0) + 1
            self.failures[name] = (count, now)
            if !self.pending.contains(name) {
                self.pending.append(name)
            }
        }
    }

    private func runNext() {
        assert(self.queue.isCurrent())
        guard self.running == nil, let account = self.account, let channelPeerId = self.channelPeerId else {
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        let available = self.pending.filter { self.isAvailable(key: $0) }
        self.pending.removeAll(where: { available.contains($0) })
        for name in available {
            guard let bag = self.waiters[name], let data = self.verifiedData(key: name) else {
                continue
            }
            self.waiters.removeValue(forKey: name)
            for waiter in bag.copyItems() {
                waiter(data)
            }
        }
        guard let index = self.pending.firstIndex(where: { name in
            guard let failure = self.failures[name] else {
                return true
            }
            return now - failure.at >= RemoteAnimations.backoff(failure.count)
        }) else {
            self.scheduleRetry()
            return
        }
        switch self.channel {
        case .unavailable, .resolving:
            return
        case .unknown:
            self.channel = .resolving
            let username = self.username
            self.resolveDisposable.set((TelegramEngine(account: account).peers.resolvePeerByName(name: username, referrer: nil)
            |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                if case let .result(peer) = result {
                    return .single(peer)
                }
                return .complete()
            }
            |> take(1)
            |> deliverOn(self.queue)).start(next: { [weak self] peer in
                guard let self = self else {
                    return
                }
                if let peer = peer, peer.id == channelPeerId {
                    self.channel = .resolved(peer.id)
                } else if peer == nil {
                    self.channel = .unknown
                    self.markFailed(self.pending)
                } else {
                    Logger.shared.log("RemoteAnimations", "@\(username) resolved to another peer, remote animations are off")
                    self.channel = .unavailable
                }
                self.runNext()
            }))
        case let .resolved(peerId):
            let name = self.pending.remove(at: index)
            guard let entry = self.entries[name] else {
                self.runNext()
                return
            }
            self.running = name
            self.loadDisposable.set((self.load(entry: entry, peerId: peerId, account: account) |> deliverOn(self.queue)).start(next: { [weak self] data in
                guard let self = self else {
                    return
                }
                self.running = nil
                if let data = data {
                    self.failures.removeValue(forKey: name)
                    if let bag = self.waiters.removeValue(forKey: name) {
                        for waiter in bag.copyItems() {
                            waiter(data)
                        }
                    }
                } else {
                    self.markFailed([name])
                }
                self.runNext()
            }))
        }
    }

    private func load(entry: RemoteAnimationManifest.Entry, peerId: PeerId, account: Account) -> Signal<Data?, NoError> {
        let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: entry.messageId)
        let cache = self.cache
        let verifiedOnDisk = self.verifiedOnDisk
        let unwritten = self.unwritten
        return TelegramEngine(account: account).messages.getMessagesLoadIfNecessary([messageId], strategy: .cloud(skipLocal: false))
        |> `catch` { _ -> Signal<GetMessagesResult, NoError> in
            return .single(.result([]))
        }
        |> mapToSignal { result -> Signal<Message?, NoError> in
            if case let .result(messages) = result {
                return .single(messages.first(where: { $0.id == messageId }))
            }
            return .complete()
        }
        |> take(1)
        |> mapToSignal { message -> Signal<Data?, NoError> in
            guard let message = message, let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile, file.size == entry.size else {
                return .single(nil)
            }
            let reference = FileMediaReference.message(message: MessageReference(message), media: file)
            return Signal { subscriber in
                let fetch = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .peer(peerId), userContentType: .other, reference: reference.resourceReference(file.resource)).start()
                let data = (account.postbox.mediaBox.resourceData(file.resource, option: .incremental(waitUntilFetchStatus: false))
                |> filter { $0.complete || $0.size > entry.size }
                |> take(1)).start(next: { data in
                    guard data.complete, data.size == entry.size, let bytes = data.read(), RemoteAnimationsCache.verified(bytes, size: entry.size, sha256: entry.sha256) else {
                        Logger.shared.log("RemoteAnimations", "\(entry.fileName): content does not match the manifest")
                        subscriber.putNext(nil)
                        subscriber.putCompletion()
                        return
                    }
                    if cache.write(bytes, sha256: entry.sha256) {
                        _ = verifiedOnDisk.modify { current in
                            var current = current
                            current.insert(entry.fileName)
                            return current
                        }
                    } else {
                        _ = unwritten.modify { current in
                            var current = current
                            current[entry.fileName] = bytes
                            return current
                        }
                    }
                    subscriber.putNext(bytes)
                    subscriber.putCompletion()
                })
                return ActionDisposable {
                    fetch.dispose()
                    data.dispose()
                }
            }
            |> timeout(60.0, queue: Queue.concurrentDefaultQueue(), alternate: .single(nil))
        }
    }
}
