import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramHelpers
import TelegramMediaResources
import TelegramRust
import TelegramUtils
import LocalAnimationsCore

public typealias RemoteAnimationManifest = LocalAnimationsCore.RemoteAnimationManifest

extension RemoteAnimationManifest {
    static func readCatalog(from data: Data) -> (channelPeerId: EnginePeer.Id?, username: String, entries: [String: Entry])? {
        var input: [UInt8] = [0]
        input.append(contentsOf: data)
        guard let raw = telegram_remote_animation(0, input, input.count).bytes else { return nil }
        var reader = TelegramRustReader(raw)
        guard let hasChannel = reader.u8(), let channelId = reader.word(Int64.self),
              let username = reader.string(), let count = reader.items(of: 28) else { return nil }
        let peerId = hasChannel != 0 ? EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(channelId)) : nil
        var entries = [String: Entry](minimumCapacity: count)
        for _ in 0 ..< count {
            guard let key = reader.string(), let name = reader.string(), let ext = reader.string(),
                  let sha256 = reader.string(), let size = reader.word(Int64.self), let messageId = reader.word(Int32.self) else { return nil }
            entries[key] = Entry(name: name, ext: ext, sha256: sha256, size: size, remote: true, messageId: messageId)
        }
        return (peerId, username, entries)
    }

    static var bundledData: Data? { Bundle.module.url(forResource: "remote_animations", withExtension: "json").flatMap { try? Data(contentsOf: $0) } }
    static var bundledCatalog: (channelPeerId: EnginePeer.Id?, username: String, entries: [String: Entry])? { bundledData.flatMap(readCatalog(from:)) }
}

public final class RemoteAnimations: LocalBundleRemoteSource {
    public static let shared = RemoteAnimations(catalog: RemoteAnimationManifest.bundledCatalog)

    private enum ChannelState { case unknown, resolving, resolved(EnginePeer.Id), unavailable }

    private let queue = Queue(name: "org.telegram.RemoteAnimations", qos: .utility)
    private let channelPeerId: EnginePeer.Id?
    private let username: String
    private let entries: [String: RemoteAnimationManifest.Entry]
    private let cache: RemoteAnimationsCache
    private let memory = Atomic<RemoteAnimationsMemory>(value: RemoteAnimationsMemory(byteLimit: RemoteAnimations.memoryByteLimit))
    private let verifiedOnDisk = Atomic<Set<String>>(value: Set())
    private let unwritten = Atomic<[String: Data]>(value: [:])

    private weak var account: Account?
    private var channel: ChannelState = .unknown
    private let downloads = telegram_remote_animation(0, [1], 1).object
    private var running: String?
    private var waiters: [String: Bag<(Data) -> Void>] = [:]
    private let resolveDisposable = MetaDisposable()
    private let loadDisposable = MetaDisposable()
    private let prefetchDisposable = MetaDisposable()
    private let retryDisposable = MetaDisposable()
    private let connectionDisposable = MetaDisposable()
    private let emojiDisposable = MetaDisposable()
    public static let emojiOrderingTag = "#emojiordering"

    init(catalog: (channelPeerId: EnginePeer.Id?, username: String, entries: [String: RemoteAnimationManifest.Entry])?, cachesDirectory: String? = nil) {
        self.channelPeerId = catalog?.channelPeerId
        self.username = catalog?.username ?? ""
        self.entries = catalog?.entries ?? [:]
        let caches = cachesDirectory ?? NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true).first ?? NSTemporaryDirectory()
        self.cache = RemoteAnimationsCache(directory: (caches as NSString).appendingPathComponent("\(Bundle.main.bundleIdentifier ?? "telegram")/remote-animations"))
    }

    deinit { if let downloads = self.downloads { _ = loom_bridge_free(downloads) } }

    public static let maximumSize = RemoteAnimationManifest.maximumSize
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

    public func availableData(name: String, ext: String) -> Signal<Data, NoError>? {
        let name = remoteResourceKey(name: name, ext: ext)
        guard self.entries[name] != nil else {
            return nil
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
                _ = self.downloadCommand([8])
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
            _ = self.downloadCommand([8])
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
        guard let channelPeerId = self.channelPeerId else {
            return .complete()
        }
        let maxSize = EmojiOrdering.maximumSize
        let installed = EmojiPanelStore.shared.installedVersion
        let engine = TelegramEngine(account: account)
        return engine.peers.resolvePeerByName(name: self.username, referrer: nil)
        |> filter { $0 != .progress }
        |> map { $0.result }
        |> take(1)
        |> mapToSignal { peer -> Signal<[EngineRawMessage], NoError> in
            guard let peer = peer, peer.id == channelPeerId else {
                return .single([])
            }
            return engine.messages.searchMessages(location: .peer(peerId: peer.id, fromId: nil, tags: .file, reactions: nil, threadId: nil, minDate: nil, maxDate: nil), query: "", state: nil, limit: 50)
            |> map { $0.0.messages }
            |> take(1)
        }
        |> mapToSignal { messages -> Signal<Void, NoError> in
            var best: (Int, EngineRawMessage, TelegramMediaFile, Data)?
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
                let fetch = engine.resources.fetch(reference: reference.resourceReference(file.resource), userLocation: .peer(channelPeerId), userContentType: .file).start()
                let data = (engine.resources.data(resource: EngineMediaResource(file.resource)) |> filter { $0.isComplete } |> take(1)).start(next: { resource in
                    if resource.availableSize <= Int64(maxSize), let bytes = resource.read(), bytes.count <= maxSize {
                        do {
                            try EmojiPanelStore.shared.installRemoteOrdering(data: bytes, signature: signature)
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

    func downloadCommand(_ command: [UInt8], names: [String]? = nil) -> TelegramRustReader? {
        guard let downloads = self.downloads else {
            Logger.shared.log("RemoteAnimations", "download queue unavailable")
            return nil
        }
        var input = command
        if let names {
            input.append(littleEndian: UInt32(names.count))
            for name in names { input.append(counted: name.utf8) }
        }
        guard let reply = telegram_remote_animation(downloads, input, input.count).bytes else {
            Logger.shared.log("RemoteAnimations", "download queue refused command")
            return nil
        }
        return TelegramRustReader(reply)
    }

    private func request(_ names: [String], urgent: Bool) {
        assert(self.queue.isCurrent())
        let missing = names.filter { !self.isAvailable(key: $0) }
        _ = self.downloadCommand([2, urgent ? 1 : 0], names: missing)
        self.runNext()
    }

    private func scheduleRetry(_ delayValue: Double?) {
        guard let delayValue else {
            self.retryDisposable.set(nil)
            return
        }
        self.retryDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(delayValue, queue: self.queue)).start(next: { [weak self] in
            self?.runNext()
        }))
    }

    private func runNext() {
        assert(self.queue.isCurrent())
        guard self.running == nil, let account = self.account, let channelPeerId = self.channelPeerId else {
            return
        }
        let now = Date.timeIntervalSinceReferenceDate
        guard var pending = self.downloadCommand([3]), let count = pending.items(of: 4) else { return }
        var available: [String] = []
        for _ in 0 ..< count {
            guard let name = pending.string() else { return }
            if self.isAvailable(key: name) { available.append(name) }
        }
        if !available.isEmpty { guard self.downloadCommand([4], names: available) != nil else { return } }
        for name in available {
            guard let bag = self.waiters[name], let data = self.verifiedData(key: name) else {
                continue
            }
            self.waiters.removeValue(forKey: name)
            for waiter in bag.copyItems() {
                waiter(data)
            }
        }
        var command: [UInt8] = [5, 0]
        if case .resolved = self.channel { command[1] = 1 }
        command.append(littleEndian: now.bitPattern)
        command.append(littleEndian: Date.timeIntervalSinceReferenceDate.bitPattern)
        guard var decision = self.downloadCommand(command), let action = decision.u8() else { return }
        if action < 2 { self.scheduleRetry(action == 1 ? decision.f64() : nil); return }
        switch self.channel {
        case .unavailable, .resolving:
            return
        case .unknown:
            self.channel = .resolving
            let username = self.username
            self.resolveDisposable.set((TelegramEngine(account: account).peers.resolvePeerByName(name: username, referrer: nil)
            |> filter { $0 != .progress }
            |> map { $0.result }
            |> take(1)
            |> deliverOn(self.queue)).start(next: { [weak self] peer in
                guard let self = self else {
                    return
                }
                if let peer = peer, peer.id == channelPeerId {
                    self.channel = .resolved(peer.id)
                } else if peer == nil {
                    self.channel = .unknown
                    var command: [UInt8] = [6]
                    command.append(littleEndian: Date.timeIntervalSinceReferenceDate.bitPattern)
                    _ = self.downloadCommand(command)
                } else {
                    Logger.shared.log("RemoteAnimations", "@\(username) resolved to another peer, remote animations are off")
                    self.channel = .unavailable
                }
                self.runNext()
            }))
        case let .resolved(peerId):
            guard action == 3, let name = decision.string() else { return }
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
                var command: [UInt8] = [7, data != nil ? 1 : 0]
                command.append(littleEndian: Date.timeIntervalSinceReferenceDate.bitPattern)
                _ = self.downloadCommand(command, names: [name])
                if let data = data {
                    if let bag = self.waiters.removeValue(forKey: name) {
                        for waiter in bag.copyItems() {
                            waiter(data)
                        }
                    }
                }
                self.runNext()
            }))
        }
    }

    private func load(entry: RemoteAnimationManifest.Entry, peerId: EnginePeer.Id, account: Account) -> Signal<Data?, NoError> {
        let messageId = EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: entry.messageId)
        let cache = self.cache
        let verifiedOnDisk = self.verifiedOnDisk
        let unwritten = self.unwritten
        return TelegramEngine(account: account).messages.getMessagesLoadIfNecessary([messageId], strategy: .cloud(skipLocal: false))
        |> `catch` { _ -> Signal<GetMessagesResult, NoError> in
            return .single(.result([]))
        }
        |> mapToSignal { result -> Signal<EngineRawMessage?, NoError> in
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
                let fetch = TelegramEngine(account: account).resources.fetch(reference: reference.resourceReference(file.resource), userLocation: .peer(peerId), userContentType: .other).start()
                let data = (TelegramEngine(account: account).resources.data(resource: EngineMediaResource(file.resource), incremental: true)
                |> filter { $0.isComplete || $0.availableSize > entry.size }
                |> take(1)).start(next: { data in
                    guard data.isComplete, data.availableSize == entry.size, let bytes = data.read(), RemoteAnimationsCache.verified(bytes, size: entry.size, sha256: entry.sha256) else {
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
