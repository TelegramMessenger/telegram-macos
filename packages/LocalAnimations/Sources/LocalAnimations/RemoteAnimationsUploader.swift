#if DEBUG
import ContentDigest
import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramHelpers
import LocalAnimationsCore

public enum RemoteAnimationsUploader {
    public static let argument = "-uploadBundledAnimations"
    public static let inspectArgument = "-inspectBundledAnimations"
    public static let deleteDuplicatesArgument = "-deleteChannelDuplicates"
    private static var started = false

    public static func runIfRequested(account: Account) {
        let arguments = ProcessInfo.processInfo.arguments
        guard !started else {
            return
        }
        let inspect: Bool
        let index: Int
        var deleteDuplicates = false
        if let value = arguments.firstIndex(of: argument), arguments.count > value + 2 {
            inspect = false
            index = value
        } else if let value = arguments.firstIndex(of: inspectArgument), arguments.count > value + 2 {
            inspect = true
            index = value
        } else if let value = arguments.firstIndex(of: deleteDuplicatesArgument), arguments.count > value + 2 {
            inspect = false
            deleteDuplicates = true
            index = value
        } else {
            return
        }
        let apply = deleteDuplicates && arguments.dropFirst(index + 3).contains("--apply")
        started = true
        let username = arguments[index + 1].trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        let output = arguments[index + 2]
        let dump = inspect && arguments.count > index + 3 && !arguments[index + 3].hasPrefix("-") ? arguments[index + 3] : nil
        Thread.detachNewThread {
            let job = RemoteAnimationsUploadJob(account: account, username: username, output: output, dump: dump)
            let code = deleteDuplicates ? job.deleteDuplicates(manifestPath: output, apply: apply) : (inspect ? job.inspect() : job.run())
            DispatchQueue.main.async {
                exit(code)
            }
        }
    }
}

private enum UploadExit: Int32 {
    case done = 0
    case incomplete = 1
    case mismatch = 2
    case notAdmin = 3
    case staleManifest = 4
    case wrongChannel = 5
    case unexpected = 6
}

private final class RemoteAnimationsUploadJob {
    private let account: Account
    private let engine: TelegramEngine
    private let username: String
    private let output: String
    private var log: [String] = []

    private let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private let manifestURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Resources/remote_animations.json")

    private let dump: String?

    init(account: Account, username: String, output: String, dump: String? = nil) {
        self.dump = dump
        self.account = account
        self.engine = TelegramEngine(account: account)
        self.username = username
        self.output = output
    }

    private func write(_ line: String) {
        let stamped = "\(Date()) \(line)"
        self.log.append(stamped)
        NSLog("RemoteAnimationsUploader: %@", line)
        try? (self.log.joined(separator: "\n") + "\n").write(toFile: self.output + ".log", atomically: true, encoding: .utf8)
    }

    private func wait<T, E>(_ signal: Signal<T, E>, timeout: Double) -> T? {
        let semaphore = DispatchSemaphore(value: 0)
        let value = Atomic<T?>(value: nil)
        let disposable = (signal |> take(1)).start(next: { next in
            _ = value.swap(next)
            semaphore.signal()
        }, error: { _ in
            semaphore.signal()
        }, completed: {
            semaphore.signal()
        })
        _ = semaphore.wait(timeout: .now() + timeout)
        disposable.dispose()
        return value.with { $0 }
    }

    private func localFiles(other: Set<String>) -> [String: URL] {
        var result: [String: URL] = [:]
        for folder in ["Resources", "Telegram-Mac/Assets.xcassets", "TelegramShare", "packages"] {
            let enumerator = FileManager.default.enumerator(at: self.root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                if url.lastPathComponent == ".build" {
                    enumerator?.skipDescendants()
                    continue
                }
                if url.pathExtension == "tgs" {
                    result[url.deletingPathExtension().lastPathComponent] = url
                } else if other.contains(url.lastPathComponent), result[url.lastPathComponent] == nil {
                    result[url.lastPathComponent] = url
                }
            }
        }
        return result
    }

    func run() -> Int32 {
        let code = self.execute()
        self.write("finished with exit code \(code.rawValue)")
        return code.rawValue
    }

    private func execute() -> UploadExit {
        self.write("uploading bundled animations to @\(self.username), output \(self.output)")
        guard let data = try? Data(contentsOf: self.manifestURL), let manifest = try? JSONDecoder().decode(RemoteAnimationManifest.self, from: data) else {
            self.write("cannot read \(self.manifestURL.path)")
            return .staleManifest
        }
        let files = self.localFiles(other: Set(manifest.entries.filter { $0.ext != "tgs" }.map { $0.fileName }))
        var contents: [String: Data] = [:]
        for entry in manifest.entries {
            let key = RemoteAnimationsUploadPlan.uploadKey(name: entry.name, ext: entry.ext)
            guard let url = files[key], let bytes = try? Data(contentsOf: url) else {
                self.write("\(entry.fileName) is in the manifest but not in the repo; run tools/remote-animations/manifest.py generate")
                return .staleManifest
            }
            guard remoteAnimationSha256(bytes) == entry.sha256, Int64(bytes.count) == entry.size else {
                self.write("\(entry.fileName) changed since the manifest was generated; run tools/remote-animations/manifest.py generate")
                return .staleManifest
            }
            contents[key] = bytes
        }
        for name in files.keys where contents[name] == nil {
            self.write("\(name) is not in the manifest; run tools/remote-animations/manifest.py generate")
            return .staleManifest
        }

        let channel: TelegramChannel
        switch self.resolveChannel() {
        case let .success(value):
            channel = value
        case let .failure(code):
            return code
        }
        let channelId = channel.id.id._internalGetInt64Value()
        if manifest.channelId != 0 && manifest.channelId != channelId {
            self.write("@\(self.username) is channel \(channelId), the manifest pins \(manifest.channelId)")
            return .wrongChannel
        }
        self.write("channel \(channelId) resolved")

        let missing = manifest.entries.map { RemoteAnimationsUploadPlan.uploadKey(name: $0.name, ext: $0.ext) }.sorted().compactMap { key -> (name: String, bytes: Data)? in
            return contents[key].map { (key, $0) }
        }
        let animations = Set(manifest.entries.filter { $0.ext == "tgs" }.map { $0.name })
        let peerId = channel.id
        let plan = RemoteAnimationsUploadPlan(files: missing, send: { [unowned self] name, bytes in
            if animations.contains(name) {
                return self.send(fileName: name + RemoteAnimationsUploadPlan.postedSuffix, bytes: bytes, peerId: peerId, caption: name + ".tgs", mimeType: "application/gzip")
            }
            return self.send(fileName: name + RemoteAnimationsUploadPlan.postedFileSuffix, bytes: bytes, peerId: peerId, caption: name, mimeType: "application/octet-stream")
        }, scan: { [unowned self] from in
            return self.window(peerId: peerId, from: from)
        }, log: { [unowned self] line in
            self.write(line)
        })
        let outcome = plan.run()
        let posted = outcome.posted
        let failures = outcome.unconfirmed.count
        let mismatches = outcome.mismatched.count
        self.write("\(outcome.postsMade) posts made\(outcome.stoppedEarly ? ", stopped early" : ""); unconfirmed: \(outcome.unconfirmed.count)")
        if !outcome.historyReadable {
            return .incomplete
        }

        let entries = manifest.entries.map { entry -> RemoteAnimationManifest.Entry in
            var entry = entry
            entry.messageId = posted[RemoteAnimationsUploadPlan.uploadKey(name: entry.name, ext: entry.ext)] ?? 0
            return entry
        }
        let result = RemoteAnimationManifest(version: manifest.version, channelId: channelId, username: self.username, entries: entries)
        guard (try? result.formatted.write(to: URL(fileURLWithPath: self.output), options: .atomic)) != nil else {
            self.write("cannot write \(self.output)")
            return .incomplete
        }
        self.write("wrote \(self.output): \(posted.count) of \(entries.count) animations posted, \(failures) failed, \(mismatches) mismatched")
        let emoji = self.postEmojiOrdering(peerId: channel.id)
        if mismatches > 0 || emoji == .mismatch {
            return .mismatch
        }
        return failures > 0 || emoji != .done ? .incomplete : .done
    }

    private func postEmojiOrdering(peerId: EnginePeer.Id) -> UploadExit {
        let ordering = EmojiOrdering.bundled
        do {
            try ordering.validate()
        } catch {
            self.write("emoji ordering \(ordering.version) is invalid: \(error)")
            return .mismatch
        }
        let keyURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".credentials/macostgs-emoji-ed25519.key")
        guard let text = try? String(contentsOf: keyURL, encoding: .utf8), let privateKey = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            self.write("cannot read \(keyURL.path)")
            return .incomplete
        }
        let data = ordering.payload
        guard let signature = Ed25519.SigningKey(rawRepresentation: privateKey)?.signature(for: data), EmojiOrdering.verify(data: data, signature: signature, publicKey: EmojiOrdering.publicKey) else {
            self.write("the key in \(keyURL.path) does not match the public key built into the app")
            return .mismatch
        }
        let fileName = "emoji-ordering-\(ordering.version).json"
        var newestId: Int32 = 0
        var inspected = Set<Int32>()
        func check(_ messages: [EngineRawMessage]) -> Int32? {
            for message in messages.sorted(by: { $0.id.id < $1.id.id }) where message.id.peerId == peerId && message.id.namespace == Namespaces.Message.Cloud {
                newestId = max(newestId, message.id.id)
                guard let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile else {
                    continue
                }
                let named = file.fileName == fileName || message.text.hasPrefix(RemoteAnimations.emojiOrderingTag)
                guard named || file.size == Int64(data.count) else {
                    continue
                }
                guard inspected.insert(message.id.id).inserted else {
                    continue
                }
                let bytes = self.download(message: message, file: file)
                let sameBytes = bytes == data
                let signatureValid = bytes.flatMap { bytes in RemoteAnimations.emojiOrderingSignature(caption: message.text).map { EmojiOrdering.verify(data: bytes, signature: $0, publicKey: EmojiOrdering.publicKey) } } ?? false
                self.write("\(fileName): message \(message.id.id) file \(file.fileName ?? "-") mime \(file.mimeType) size \(file.size ?? -1) caption \(message.text.prefix(24))… same bytes \(sameBytes) signature \(signatureValid)")
                if sameBytes && signatureValid {
                    return message.id.id
                }
                if !sameBytes {
                    inspected.remove(message.id.id)
                }
            }
            return nil
        }
        func scanAll() -> (found: Int32?, readable: Bool) {
            var from: Int32 = 0
            var emptyWindows = 0
            while emptyWindows < 3 {
                guard let messages = self.messages(peerId: peerId, from: from) else {
                    return (nil, false)
                }
                if let found = check(messages) {
                    return (found, true)
                }
                emptyWindows = messages.isEmpty ? emptyWindows + 1 : 0
                from += 100
            }
            return (nil, true)
        }
        func scanRecent() -> Int32? {
            guard let messages = self.messages(peerId: peerId, from: max(0, newestId - 10)) else {
                return nil
            }
            return check(messages)
        }
        let existing = scanAll()
        guard existing.readable else {
            self.write("\(fileName): cannot read the channel history, not posting")
            return .incomplete
        }
        if let found = existing.found {
            self.write("\(fileName): already posted as \(found)")
            return .done
        }
        let result = self.send(fileName: fileName, bytes: data, peerId: peerId, caption: RemoteAnimations.emojiOrderingCaption(version: ordering.version, signature: signature), mimeType: "application/json")
        if result == .failed {
            self.write("\(fileName): sending failed")
            return .incomplete
        }
        for attempt in 0 ..< 6 {
            if attempt > 0 {
                Thread.sleep(forTimeInterval: 10.0)
            }
            if let messageId = scanRecent() {
                self.write("\(fileName): posted and verified as \(messageId)")
                return .done
            }
        }
        self.write("\(fileName): not confirmed yet; the next run checks again before posting")
        return .incomplete
    }

    private func download(message: EngineRawMessage, file: TelegramMediaFile) -> Data? {
        let limit = RemoteAnimations.maximumSize
        guard let declared = file.size, declared > 0, declared <= limit else {
            return nil
        }
        let resources = self.engine.resources
        _ = self.wait(resources.removeCachedResources(ids: [EngineMediaResource.Id(file.resource.id)], force: true), timeout: 30)
        let reference = FileMediaReference.message(message: MessageReference(message), media: file)
        let fetch = resources.fetch(reference: reference.resourceReference(file.resource), userLocation: .peer(message.id.peerId), userContentType: .other).start()
        defer {
            fetch.dispose()
        }
        guard let data = self.wait(resources.data(resource: EngineMediaResource(file.resource), incremental: true) |> filter { $0.isComplete || $0.availableSize > declared }, timeout: 120), data.isComplete, data.availableSize == declared, let bytes = data.read(), Int64(bytes.count) == declared else {
            return nil
        }
        return bytes
    }

    private enum ChannelResult {
        case success(TelegramChannel)
        case failure(UploadExit)
    }

    private func resolveChannel() -> ChannelResult {
        let resolved = self.wait(self.engine.peers.resolvePeerByName(name: self.username, referrer: nil, ageLimit: 0)
        |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
            if case let .result(peer) = result {
                return .single(peer)
            }
            return .complete()
        }, timeout: 60)
        guard let peer = resolved.flatMap({ $0 }), case let .channel(channel) = peer, case .broadcast = channel.info else {
            self.write("@\(self.username) is not a channel this account can see")
            return .failure(.notAdmin)
        }
        guard channel.flags.contains(.isCreator) || (channel.adminRights?.rights.contains(.canPostMessages) ?? false) else {
            self.write("this account cannot post in @\(self.username)")
            return .failure(.notAdmin)
        }
        return .success(channel)
    }

    private func messages(peerId: EnginePeer.Id, from: Int32) -> [EngineRawMessage]? {
        let ids = (from + 1 ... from + 100).map { EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0) }
        let result = self.wait(self.engine.messages.getMessagesLoadIfNecessary(ids, strategy: .cloud(skipLocal: true))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<GetMessagesResult?, NoError> in
            return .single(nil)
        }
        |> filter { result in
            if case .progress? = result {
                return false
            }
            return true
        }, timeout: 60)
        guard case let .result(messages)?? = result else {
            return nil
        }
        return messages
    }

    private func window(peerId: EnginePeer.Id, from: Int32) -> RemoteAnimationsHistoryWindow? {
        guard let messages = self.messages(peerId: peerId, from: from) else {
            return nil
        }
        let documents = messages.compactMap { message -> RemoteAnimationsPostedDocument? in
            guard let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile else {
                return nil
            }
            return RemoteAnimationsPostedDocument(messageId: message.id.id, fileName: file.fileName, caption: message.text, size: file.size ?? -1, data: { [unowned self] in
                return self.download(message: message, file: file)
            })
        }
        return RemoteAnimationsHistoryWindow(messageIds: messages.map { $0.id.id }, documents: documents)
    }

    func deleteDuplicates(manifestPath: String, apply: Bool) -> Int32 {
        let code = self.executeDeleteDuplicates(manifestPath: manifestPath, apply: apply)
        self.write("finished with exit code \(code.rawValue)")
        return code.rawValue
    }

    private func allMessages(peerId: EnginePeer.Id) -> [EngineRawMessage]? {
        var all: [EngineRawMessage] = []
        var from: Int32 = 0
        var emptyWindows = 0
        while emptyWindows < 3 {
            guard let messages = self.messages(peerId: peerId, from: from) else {
                return nil
            }
            all.append(contentsOf: messages)
            emptyWindows = messages.isEmpty ? emptyWindows + 1 : 0
            from += 100
        }
        return all.filter { $0.id.peerId == peerId && $0.id.namespace == Namespaces.Message.Cloud }.sorted(by: { $0.id.id < $1.id.id })
    }

    private func document(_ message: EngineRawMessage) -> TelegramMediaFile? {
        return message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile
    }

    private func validEmojiOrderingPosts(_ messages: [EngineRawMessage]) -> Set<Int32> {
        var newest: [Int: Int32] = [:]
        for message in messages {
            guard let file = self.document(message), let version = RemoteAnimations.emojiOrderingVersion(fileName: file.fileName), let signature = RemoteAnimations.emojiOrderingSignature(caption: message.text), let bytes = self.download(message: message, file: file), EmojiOrdering.verify(data: bytes, signature: signature, publicKey: EmojiOrdering.publicKey) else {
                continue
            }
            newest[version] = max(newest[version] ?? 0, message.id.id)
        }
        return Set(newest.values)
    }

    private func executeDeleteDuplicates(manifestPath: String, apply: Bool) -> UploadExit {
        self.write("\(apply ? "deleting" : "listing") duplicate documents in @\(self.username), manifest \(manifestPath)")
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: manifestPath)), let manifest = try? JSONDecoder().decode(RemoteAnimationManifest.self, from: data) else {
            self.write("cannot read \(manifestPath)")
            return .staleManifest
        }
        let channel: TelegramChannel
        switch self.resolveChannel() {
        case let .success(value):
            channel = value
        case let .failure(code):
            return code
        }
        let channelId = channel.id.id._internalGetInt64Value()
        guard manifest.channelId == channelId else {
            self.write("@\(self.username) is channel \(channelId), the manifest pins \(manifest.channelId)")
            return .wrongChannel
        }
        guard manifest.entries.allSatisfy({ $0.messageId > 0 }) else {
            self.write("the manifest has entries without a message id; finish the upload first")
            return .unexpected
        }
        guard let messages = self.allMessages(peerId: channel.id) else {
            self.write("cannot read the channel history")
            return .incomplete
        }
        let byId = Dictionary(messages.map { ($0.id.id, $0) }, uniquingKeysWith: { first, _ in first })
        var referenced: [Int32: String] = [:]
        for entry in manifest.entries {
            guard let message = byId[entry.messageId], let file = self.document(message), file.size == entry.size else {
                self.write("\(entry.fileName): message \(entry.messageId) is missing or has another size")
                return .unexpected
            }
            referenced[entry.messageId] = entry.fileName
        }
        let ordering = self.validEmojiOrderingPosts(messages)
        for id in ordering {
            referenced[id] = "emoji ordering"
        }
        var referencedBytes: [Int32: Data] = [:]
        func bytes(of id: Int32) -> Data? {
            if let cached = referencedBytes[id] {
                return cached
            }
            guard let message = byId[id], let file = self.document(message), let value = self.download(message: message, file: file) else {
                return nil
            }
            referencedBytes[id] = value
            return value
        }
        var candidates: [(id: Int32, twin: Int32, name: String, size: Int64)] = []
        for message in messages where referenced[message.id.id] == nil {
            guard let file = self.document(message), let size = file.size else {
                continue
            }
            let twins = referenced.keys.sorted().filter { id in
                guard let twin = byId[id], let twinFile = self.document(twin) else {
                    return false
                }
                return twinFile.size == size
            }
            guard !twins.isEmpty else {
                continue
            }
            guard let candidateBytes = self.download(message: message, file: file) else {
                self.write("message \(message.id.id): cannot download it")
                return .unexpected
            }
            guard let twin = twins.first(where: { bytes(of: $0) == candidateBytes }) else {
                continue
            }
            guard !message.flags.contains(.Incoming) else {
                self.write("message \(message.id.id) duplicates \(twin) but was not posted by this account; leaving it")
                continue
            }
            candidates.append((message.id.id, twin, referenced[twin] ?? "?", size))
        }
        for candidate in candidates {
            self.write("candidate: message \(candidate.id), \(candidate.size) bytes, same bytes as \(candidate.name) at \(candidate.twin)")
        }
        self.write("\(candidates.count) candidates")
        guard candidates.count <= 5 else {
            self.write("more than 5 candidates; refusing")
            return .unexpected
        }
        guard apply, !candidates.isEmpty else {
            return .done
        }
        let ids = candidates.map { EngineMessage.Id(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: $0.id) }
        _ = self.wait(self.engine.messages.deleteMessagesInteractively(messageIds: ids, type: .forEveryone), timeout: 60)
        self.write("deleted \(ids.map { "\($0.id)" }.joined(separator: " "))")
        Thread.sleep(forTimeInterval: 3.0)
        guard let after = self.allMessages(peerId: channel.id) else {
            self.write("cannot read the channel history after deleting")
            return .incomplete
        }
        let afterById = Dictionary(after.map { ($0.id.id, $0) }, uniquingKeysWith: { first, _ in first })
        var failures = 0
        for candidate in candidates where afterById[candidate.id] != nil {
            self.write("message \(candidate.id) is still there")
            failures += 1
        }
        for entry in manifest.entries {
            guard let message = afterById[entry.messageId], let file = self.document(message), let value = self.download(message: message, file: file), Int64(value.count) == entry.size, remoteAnimationSha256(value) == entry.sha256 else {
                self.write("\(entry.fileName): message \(entry.messageId) no longer resolves to the manifest bytes")
                failures += 1
                continue
            }
        }
        let orderingAfter = self.validEmojiOrderingPosts(after)
        if orderingAfter != ordering {
            self.write("the emoji ordering posts changed: \(ordering.sorted()) before, \(orderingAfter.sorted()) after")
            failures += 1
        }
        self.write("verified \(manifest.entries.count) manifest entries and \(orderingAfter.count) emoji ordering posts after deleting; \(failures) problems")
        return failures == 0 ? .done : .unexpected
    }

    func inspect() -> Int32 {
        self.write("inspecting @\(self.username) without posting, output \(self.output)")
        let channel: TelegramChannel
        switch self.resolveChannel() {
        case let .success(value):
            channel = value
        case let .failure(code):
            return code.rawValue
        }
        var hashes: [String: String] = [:]
        let manifest = (try? Data(contentsOf: self.manifestURL)).flatMap { try? JSONDecoder().decode(RemoteAnimationManifest.self, from: $0) }
        let other = Set((manifest?.entries ?? []).filter { $0.ext != "tgs" }.map { $0.fileName })
        for (name, url) in self.localFiles(other: other) {
            if let bytes = try? Data(contentsOf: url) {
                hashes[remoteAnimationSha256(bytes)] = name
            }
        }
        var all: [EngineRawMessage] = []
        var from: Int32 = 0
        var emptyWindows = 0
        while emptyWindows < 3 {
            guard let messages = self.messages(peerId: channel.id, from: from) else {
                self.write("cannot read the channel history after \(from)")
                return UploadExit.incomplete.rawValue
            }
            all.append(contentsOf: messages)
            emptyWindows = messages.isEmpty ? emptyWindows + 1 : 0
            from += 100
        }
        let newest = all.sorted(by: { $0.id.id > $1.id.id }).prefix(100)
        var report: [[String: Any]] = []
        for message in newest {
            var item: [String: Any] = [
                "id": Int(message.id.id),
                "date": Int(message.timestamp),
                "text": message.text,
                "media": message.media.map { String(describing: type(of: $0)) },
            ]
            if let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile {
                var fileInfo: [String: Any] = [
                    "fileId": "\(file.fileId.namespace):\(file.fileId.id)",
                    "mimeType": file.mimeType,
                    "size": file.size.map { Int($0) } ?? -1,
                    "fileName": file.fileName ?? NSNull(),
                    "attributes": file.attributes.map { String(describing: $0) },
                    "isSticker": file.isSticker,
                    "isAnimatedSticker": file.isAnimatedSticker,
                    "isCustomEmoji": file.isCustomEmoji,
                    "isAnimated": file.isAnimated,
                ]
                if let bytes = self.download(message: message, file: file) {
                    let sha = remoteAnimationSha256(bytes)
                    fileInfo["downloadedSize"] = bytes.count
                    fileInfo["sha256"] = sha
                    fileInfo["matchesLocal"] = hashes[sha] ?? NSNull()
                    if let dump = self.dump {
                        try? FileManager.default.createDirectory(atPath: dump, withIntermediateDirectories: true)
                        try? bytes.write(to: URL(fileURLWithPath: dump).appendingPathComponent("message-\(message.id.id)-\(file.fileName ?? "file")"))
                    }
                } else {
                    fileInfo["downloadedSize"] = NSNull()
                }
                item["file"] = fileInfo
            }
            report.append(item)
        }
        let object: [String: Any] = ["channelId": Int(channel.id.id._internalGetInt64Value()), "username": self.username, "messages": report]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]), (try? data.write(to: URL(fileURLWithPath: self.output), options: .atomic)) != nil else {
            self.write("cannot write \(self.output)")
            return UploadExit.incomplete.rawValue
        }
        self.write("wrote \(self.output): \(report.count) of \(all.count) messages")
        return UploadExit.done.rawValue
    }

    private func send(fileName: String, bytes: Data, peerId: EnginePeer.Id, caption: String, mimeType: String) -> RemoteAnimationsSendResult {
        let name = fileName
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("remote-animations-upload/\(UUID().uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent(fileName)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try bytes.write(to: url)
        } catch {
            self.write("\(name): cannot stage the file")
            return .failed
        }
        let resource = LocalFileReferenceMediaResource(localFilePath: url.path, randomId: Int64.random(in: 1 ... Int64.max), isUniquelyReferencedTemporaryFile: false, size: Int64(bytes.count))
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: 1 ... Int64.max)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: Int64(bytes.count), attributes: [.FileName(fileName: fileName)], alternativeRepresentations: [])
        let message = EnqueueMessage.message(text: caption, attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        guard let localId = self.wait(enqueueMessages(account: self.account, peerId: peerId, messages: [message]), timeout: 60)?.first.flatMap({ $0 }) else {
            self.write("\(name): cannot enqueue")
            return .failed
        }
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            let state = self.wait(self.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: localId)) |> map { message -> Int in
                guard let message = message else {
                    return 0
                }
                return message.flags.contains(.Failed) ? 2 : 1
            }, timeout: 30)
            if state == 0 {
                try? FileManager.default.removeItem(at: folder)
                return .left
            }
            if state == 2 {
                _ = self.wait(self.engine.messages.deleteMessagesInteractively(messageIds: [localId], type: .forLocalPeer), timeout: 30)
                try? FileManager.default.removeItem(at: folder)
                return .failed
            }
            Thread.sleep(forTimeInterval: 1.0)
        }
        return .timedOut
    }
}
#endif
