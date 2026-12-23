import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import CoreMedia
import ContentDigest
import MediaDecodeTransport

public extension MediaDecodeAudioFrame {
    var presentationTimeSeconds: Double { pts.seconds }
}

private func openMediaFile(_ path: String) -> Int32 {
    #if canImport(Darwin)
    return Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    #else
    return Glibc.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    #endif
}

private func closeMediaFile(_ descriptor: Int32) {
    #if canImport(Darwin)
    Darwin.close(descriptor)
    #else
    Glibc.close(descriptor)
    #endif
}

public final class MediaDecodeStream {
    public let info: MediaDecodeInfo
    private let client: MediaDecodeClient
    private let token: UUID
    private let replyQueue: DispatchQueue
    private let explicitReplyQueue: DispatchQueue?
    private let audioBuffer: MediaDecodeAudioReadBuffer<MediaDecodeAudioFrame, CMTime>?
    let readAhead: MediaDecodeBufferedReader<MediaDecodeOutput, CMTime>?

    init(client: MediaDecodeClient, token: UUID, info: MediaDecodeInfo, replyQueue: DispatchQueue? = nil, audioBuffer: MediaDecodeAudioReadBuffer<MediaDecodeAudioFrame, CMTime>? = nil, prefetchVideo: Bool = false) {
        self.client = client; self.token = token; self.info = info
        self.explicitReplyQueue = replyQueue; self.audioBuffer = audioBuffer
        self.replyQueue = replyQueue ?? DispatchQueue(label: "org.telegram.MediaDecode.stream-replies", qos: .userInteractive, autoreleaseFrequency: .workItem)
        self.readAhead = prefetchVideo ? MediaDecodeBufferedReader(capacity: 4, read: { [weak client] completion in
            guard let client else { completion(.failure(.closed)); return }
            client.read(token, completion: completion)
        }, seek: { [weak client] time, completion in
            guard let client else { completion(false); return }
            client.seek(token, to: time, completion: completion)
        }) : nil
    }

    public func read(completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) {
        if let readAhead {
            if let result = readAhead.takeCached() {
                if let explicitReplyQueue { explicitReplyQueue.async { completion(result) } }
                else { completion(result) }
            } else {
                let replyQueue = self.replyQueue
                readAhead.read { result in replyQueue.async { completion(result) } }
            }
            return
        }
        if let frame = audioBuffer?.takeCached() {
            if let explicitReplyQueue { explicitReplyQueue.async { completion(.success(.audio(frame))) } }
            else { completion(.success(.audio(frame))) }
            return
        }
        if audioBuffer?.isAtEnd == true {
            if let explicitReplyQueue { explicitReplyQueue.async { completion(.success(nil)) } }
            else { completion(.success(nil)) }
            return
        }
        let replyQueue = self.replyQueue
        client.read(token) { result in replyQueue.async { completion(result) } }
    }

    public func seek(toSeconds seconds: Double, preferredTimescale: Int32, completion: @escaping (Bool) -> Void) {
        guard seconds.isFinite, seconds >= 0, preferredTimescale > 0 else {
            replyQueue.async { completion(false) }
            return
        }
        seek(to: CMTime(seconds: seconds, preferredTimescale: preferredTimescale), completion: completion)
    }

    public func seek(to time: CMTime, completion: @escaping (Bool) -> Void) {
        let replyQueue = self.replyQueue
        audioBuffer?.reset()
        if let readAhead {
            readAhead.seek(to: time) { success in replyQueue.async { completion(success) } }
            return
        }
        client.seek(token, to: time) { success in replyQueue.async { completion(success) } }
    }

    public func setStateHandler(_ handler: @escaping (MediaDecodeStreamState) -> Void) {
        let replyQueue = self.replyQueue
        client.setStateHandler(token) { state in replyQueue.async { handler(state) } }
    }

    public func close() { readAhead?.close(); audioBuffer?.close(); client.close(token) }
    deinit { readAhead?.close(); client.close(token) }
}

extension MediaDecodeStandby where Connection == NSXPCConnection, Board == IOSurface {
    convenience init(queue: DispatchQueue, makeConnection: @escaping () -> NSXPCConnection?) {
        self.init(queue: queue, makeConnection: makeConnection, start: { connection, reply in
            guard let board = MediaDecodeLimits.makeBoard() else { return nil }
            connection.remoteObjectInterface = MediaDecodeLimits.interface()
            connection.invalidationHandler = { reply(false) }
            connection.interruptionHandler = connection.invalidationHandler
            connection.resume()
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in reply(false) } as? MediaDecodeServiceXPC
            proxy?.ping(reply: reply)
            return board
        }, detach: { connection, invalidate in
            connection.invalidationHandler = nil
            connection.interruptionHandler = nil
            if invalidate { connection.invalidate() }
        })
    }
}

public final class MediaDecodeClient {
    public static let shared = MediaDecodeClient(poisonFile: MediaDecodeFailurePolicy.defaultPoisonFile, makeRecoveryConnection: {
        bundledConnection("MediaDecodeStandbyService.xpc")
    }, makeConnection: {
        bundledConnection(MediaDecodeLimits.bundleName)
    })

    private static func bundledConnection(_ name: String) -> NSXPCConnection? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/\(name)")
        return Bundle(url: url)?.bundleIdentifier.map { NSXPCConnection(serviceName: $0) }
    }

    private enum Input {
        case file(FileHandle, fingerprint: String, size: Int64)
        case remote(MediaDecodeInputXPC, size: Int64)
    }

    private final class Entry {
        let slot: Int32
        let key: String
        let input: Input
        let ring: IOSurface?
        let audio: Bool
        let hardware: Bool
        let ignoreEditList: Bool
        var firstFrame = false
        var thumbnailResourceKey: String?
        var assetOptions: Data?
        var assetExtension = "mp4"
        var operationTimeout: TimeInterval?
        var operationDeadline: DispatchTime?
        var operationTimer: DispatchSourceTimer?
        var initialVideo: MediaDecodeVideoFrame?
        weak var readAhead: MediaDecodeBufferedReader<MediaDecodeOutput, CMTime>?
        var id: Int64 = 0
        var info: MediaDecodeInfo?
        var remoteGeneration: UInt64 = 0
        var recovering = false
        var closing = false
        var openingRemote = false
        var boundedLocalInput = false
        var closingRemote = false
        var recovery = MediaDecodeRecoveryBudget()
        var resumeTime: CMTime {
            get { bufferedAudio.resumeTime }
            set { bufferedAudio.resumeTime = newValue }
        }
        var discardBefore = CMTime.zero
        var pendingAction: ((UUID) -> Void)?
        var pendingRelease: Int64 = 0
        var pendingReleaseStamp: UInt64 = 0
        var pendingReleaseFlush: DispatchWorkItem?
        var closeTimeout: DispatchWorkItem?
        var reopenTimeout: DispatchWorkItem?
        var state: MediaDecodeStreamState = .ready
        var stateHandler: ((MediaDecodeStreamState) -> Void)?
        let bufferedAudio = MediaDecodeAudioReadBuffer()
        let lifecycle = MediaDecodeOperation()

        init(slot: Int32, key: String, input: Input, ring: IOSurface?, audio: Bool, hardware: Bool, ignoreEditList: Bool) {
            self.slot = slot; self.key = key; self.input = input; self.ring = ring; self.audio = audio; self.hardware = hardware; self.ignoreEditList = ignoreEditList
        }

        deinit {
            operationTimer?.cancel()
            pendingReleaseFlush?.cancel()
            closeTimeout?.cancel()
            reopenTimeout?.cancel()
        }

        func cancelPendingReleaseFlush() {
            pendingReleaseFlush?.cancel()
            pendingReleaseFlush = nil
        }

        func cancelCloseTimeout() {
            closeTimeout?.cancel()
            closeTimeout = nil
        }

        func cancelReopenTimeout() {
            reopenTimeout?.cancel()
            reopenTimeout = nil
        }

        func setState(_ state: MediaDecodeStreamState) {
            self.state = state
            if case let .failed(error) = state { readAhead?.fail(error) }
            stateHandler?(state)
        }
    }

    private let queue = DispatchQueue(label: "org.telegram.MediaDecode.client", qos: .userInteractive, autoreleaseFrequency: .workItem)
    private let inputQueue = DispatchQueue(label: "org.telegram.MediaDecode.inputs", qos: .userInitiated, attributes: .concurrent)
    private let hashQueue = DispatchQueue(label: "org.telegram.MediaDecode.poison-hashes", qos: .utility)
    private var makeConnection: () -> NSXPCConnection?
    private let standby: MediaDecodeStandby<NSXPCConnection, IOSurface>?
    private let onDisconnect: ((MediaDecodeError, [Int32: UInt32]) -> Void)?
    private var policy: MediaDecodeFailurePolicy
    private var connection: NSXPCConnection?
    private var board: IOSurface?
    private var recoveryScheduled = false
    private var reusableAudioRings: [(surface: IOSurface, purgeable: Bool)] = []
    private var audioRingSweepScheduled = false
    private var ready = false
    private var generation: UInt64 = 0
    private var connectTimeout: DispatchWorkItem?
    var connectTimeoutWakeups = 0
    var closeTimeoutWakeups = 0
    var pendingReleaseFlushWakeups = 0
    func syncState<T>(_ body: () -> T) -> T { queue.sync(execute: body) }
    private var entries: [UUID: Entry] = [:]
    private var fingerprintsBeingAttributed = Set<String>()
    private var starters: [(Bool) -> Void] = []
    private let admissionLock = NSLock()
    private var admissions = 0
    private var audioAdmissions = 0
    private let metadataCache = MediaDecodeMetadataCache()
    private var metadataWaiters: [String: [(Result<MediaDecodeMetadata, MediaDecodeError>) -> Void]] = [:]
    var timeout: TimeInterval = 10
    private static let logLock = NSLock()
    private static var storedLog: ((String) -> Void)?
    public static var log: ((String) -> Void)? {
        get { logLock.lock(); defer { logLock.unlock() }; return storedLog }
        set { logLock.lock(); storedLog = newValue; logLock.unlock() }
    }

    public init(poisonFile: URL? = nil, onDisconnect: ((MediaDecodeError, [Int32: UInt32]) -> Void)? = nil, makeRecoveryConnection: (() -> NSXPCConnection?)? = nil, makeConnection: @escaping () -> NSXPCConnection?) {
        self.makeConnection = makeConnection
        self.onDisconnect = onDisconnect
        policy = MediaDecodeFailurePolicy()
        standby = makeRecoveryConnection.map { [queue] in MediaDecodeStandby(queue: queue, makeConnection: $0) }
        queue.async { [weak self] in self?.policy = MediaDecodeFailurePolicy(poisonFile: poisonFile) }
    }

    deinit {
        connectTimeout?.cancel()
        connection?.invalidationHandler = nil
        connection?.interruptionHandler = nil
        connection?.invalidate()
        let pendingMetadata = metadataWaiters
        metadataWaiters.removeAll()
        for entry in entries.values {
            entry.cancelPendingReleaseFlush()
            entry.cancelCloseTimeout()
            entry.cancelReopenTimeout()
            entry.lifecycle.close(.closed)
        }
        for starter in starters { starter(false) }
        for waiters in pendingMetadata.values {
            for waiter in waiters {
                waiter(.failure(.closed))
            }
        }
    }

    public func prewarm(completion: @escaping (Bool) -> Void = { _ in }) {
        queue.async {
            self.connect { accepted in
                if accepted { MediaDecodePixels.prewarm() }
                if accepted, self.reusableAudioRings.isEmpty,
                   let ring = MediaDecodeLimits.makeBytes(Int(MDRingSize(MediaDecodeLimits.audioCapacity))) {
                    self.reusableAudioRings.append((ring, false))
                }
                if accepted, let standby = self.standby {
                    standby.prepare(timeout: self.timeout, completion: completion)
                } else {
                    completion(accepted)
                }
            }
        }
    }

    private func connect(_ completion: @escaping (Bool) -> Void) {
        if ready { completion(true); return }
        guard starters.count < MediaDecodeLimits.maximumStreams else { completion(false); return }
        starters.append(completion)
        guard connection == nil else { return }
        let prepared = standby?.take(replacing: &makeConnection)
        guard let connection = prepared?.0 ?? makeConnection(), let board = prepared?.1 ?? MediaDecodeLimits.makeBoard() else {
            let callbacks = starters; starters.removeAll(); callbacks.forEach { $0(false) }; return
        }
        self.connection = connection; self.board = board
        generation &+= 1
        let generation = self.generation
        connection.remoteObjectInterface = MediaDecodeLimits.interface()
        connection.invalidationHandler = { [weak self] in self?.queue.async { [weak self] in self?.disconnect(generation, error: .interrupted) } }
        connection.interruptionHandler = connection.invalidationHandler
        if prepared != nil {
            connected()
            return
        }
        connection.resume()
        proxy()?.ping { [weak self] accepted in
            self?.queue.async { [weak self] in
                guard let self, self.generation == generation, self.connection != nil else { return }
                guard accepted else { self.disconnect(generation, error: .rejected); return }
                self.connected()
            }
        }
        connectTimeout?.cancel()
        let connectItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.connectTimeout = nil
            self.connectTimeoutWakeups += 1
            guard self.generation == generation, !self.ready else { return }
            self.disconnect(generation, error: .unavailable)
        }
        connectTimeout = connectItem
        queue.asyncAfter(deadline: .now() + timeout, execute: connectItem)
    }

    private func connected() {
        connectTimeout?.cancel()
        connectTimeout = nil
        ready = true
        let callbacks = starters; starters.removeAll(); callbacks.forEach { $0(true) }
        standby?.prepare(timeout: timeout)
    }

    private func proxy() -> MediaDecodeServiceXPC? {
        let generation = self.generation
        return connection?.remoteObjectProxyWithErrorHandler { [weak self] _ in
            self?.queue.async { [weak self] in self?.disconnect(generation, error: .interrupted) }
        } as? MediaDecodeServiceXPC
    }

    private func disconnect(_ expected: UInt64, error: MediaDecodeError) {
        guard generation == expected else { return }
        let log = Self.log
        let phase = ready ? "ready" : "starting"
        if onDisconnect != nil || log != nil {
            let markers = Dictionary(uniqueKeysWithValues: entries.values.map { entry in
                (entry.slot, board.flatMap { MediaDecodeLimits.marker($0, slot: entry.slot) }?.state ?? 0)
            })
            onDisconnect?(error, markers)
            if let log {
                let slots = markers.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")
                log("MediaDecodeService disconnected error=\(error) generation=\(expected) phase=\(phase) streams=\(entries.count) markers=[\(slots)]")
            }
        }
        var poisoned = 0
        var exhausted = 0
        generation &+= 1
        connectTimeout?.cancel()
        connectTimeout = nil
        let previous = connection
        connection = nil; ready = false; recoveryScheduled = false
        reusableAudioRings.removeAll()
        previous?.invalidationHandler = nil; previous?.interruptionHandler = nil; previous?.invalidate()
        MediaDecodeInputRecovery.cancelPendingReads(entries.values.compactMap { entry in
            if case let .remote(input, _) = entry.input { return input }
            return nil
        })
        for (token, entry) in entries {
            let marker = board.flatMap { MediaDecodeLimits.marker($0, slot: entry.slot) }?.state ?? 0
            let terminal = marker == 2 || marker == 3
            if terminal { attribute(entry); poisoned += 1 }
            entry.initialVideo = nil
            entry.bufferedAudio.reset()
            entry.id = 0
            entry.openingRemote = false
            entry.closingRemote = false
            entry.cancelPendingReleaseFlush()
            entry.cancelCloseTimeout()
            entry.cancelReopenTimeout()
            if terminal || entry.info == nil || entry.lifecycle.isClosed || error == .rejected {
                entry.recovering = false
                entry.pendingAction = nil
                let failure: MediaDecodeError = terminal ? .poisoned : error
                entry.lifecycle.close(failure)
                entry.setState(.failed(failure))
                if entry.info == nil || entry.lifecycle.isClosed && entry.stateHandler == nil { remove(token) }
            } else {
                entry.recovering = true
                guard entry.recovery.interrupted(at: ProcessInfo.processInfo.systemUptime) else {
                    exhausted += 1
                    failRecovery(token, error: .unavailable)
                    continue
                }
                entry.lifecycle.restart()
                entry.setState(.recovering)
            }
        }
        if let log, poisoned > 0 || exhausted > 0 {
            log("MediaDecodeService generation=\(expected) poisoned=\(poisoned) recoveryBudgetExhausted=\(exhausted)")
        }
        board = nil
        let callbacks = starters; starters.removeAll(); callbacks.forEach { $0(false) }
        scheduleRecovery()
    }

    private func attribute(_ entry: Entry) {
        policy.record(key: entry.key, marker: 2)
        if let key = entry.thumbnailResourceKey { policy.record(key: key, marker: 2) }
        guard case let .file(file, fingerprint, size) = entry.input, fingerprintsBeingAttributed.insert(fingerprint).inserted else { return }
        hashQueue.async {
            let digest = MediaDecodeInput.contentKey(file: file.fileDescriptor, size: size)
            self.queue.async {
                self.fingerprintsBeingAttributed.remove(fingerprint)
                if let digest { self.policy.record(fingerprint: fingerprint, digest: digest) }
            }
        }
    }

    private func scheduleRecovery() {
        guard !recoveryScheduled else { return }
        let recovering = entries.filter { $0.value.recovering }
        guard !recovering.isEmpty else { return }
        for (token, entry) in recovering where entry.recovery.expired(at: ProcessInfo.processInfo.systemUptime) {
            failRecovery(token, error: .unavailable)
        }
        guard entries.values.contains(where: { $0.recovering }) else { return }
        let expected = generation
        recoveryScheduled = true
        let resume: () -> Void = { [weak self] in
            guard let self, self.generation == expected else { return }
            self.connect { accepted in
                self.recoveryScheduled = false
                if accepted {
                    for (token, entry) in self.entries where entry.recovering { self.reopen(token, entry: entry) }
                } else {
                    self.scheduleRecovery()
                }
            }
        }
        if standby?.isReady == true { resume() }
        else { queue.asyncAfter(deadline: .now() + 0.05, execute: resume) }
    }

    private func reopen(_ token: UUID, entry: Entry) {
        guard !policy.contains(entry.key) else {
            failRecovery(token, error: .poisoned)
            return
        }
        guard let board, let marker = MediaDecodeLimits.marker(board, slot: entry.slot) else { return }
        marker.state = 0
        if let ring = entry.ring, !MDRingInitialize(ring, MediaDecodeLimits.audioCapacity) {
            failRecovery(token, error: .unavailable)
            return
        }
        let expected = generation
        entry.openingRemote = true
        sendOpen(entry, board: board) { id, surface, frameWire in
            self.queue.async {
                guard self.generation == expected else { return }
                guard self.entries[token] === entry else { return }
                entry.openingRemote = false
                entry.id = max(0, id)
                entry.remoteGeneration = expected
                entry.pendingRelease = 0
                entry.pendingReleaseStamp &+= 1
                entry.cancelPendingReleaseFlush()
                guard entry.recovering, !entry.closing else {
                    self.closeRemote(token, entry: entry)
                    return
                }
                guard let previous = entry.info, let wire = MediaDecodeLimits.readMetadata(board: board, slot: entry.slot, count: 16), let info = MediaDecodeInfo(wire: wire), id > 0,
                      info.width == previous.width, info.height == previous.height, info.sampleRate == previous.sampleRate, info.channels == previous.channels, info.frameRate == previous.frameRate else {
                    self.failRecovery(token, error: .rejected)
                    return
                }
                guard self.receiveInitialVideo(entry, token: token, surface: surface, wire: frameWire), self.receiveInitialAudio(entry, board: board, info: info) else {
                    self.failRecovery(token, error: .invalidReply)
                    return
                }
                let resumed = {
                    guard self.generation == expected, self.entries[token] === entry, entry.recovering, !entry.closing else { return }
                    entry.cancelReopenTimeout()
                    entry.recovering = false
                    entry.discardBefore = entry.resumeTime
                    entry.setState(.ready)
                    if let operation = entry.lifecycle.current {
                        self.armTimeout(token, operation: operation)
                        entry.pendingAction?(operation)
                    }
                }
                if entry.resumeTime > .zero {
                    self.proxy()?.seek(id, value: entry.resumeTime.value, timescale: entry.resumeTime.timescale) { success in
                        self.queue.async {
                            guard self.generation == expected, self.entries[token] === entry, entry.recovering, !entry.closing else { return }
                            if success { entry.initialVideo = nil; entry.bufferedAudio.reset(); resumed() } else { self.failRecovery(token, error: .rejected) }
                        }
                    }
                } else {
                    resumed()
                }
            }
        }
        if case .remote = entry.input, !entry.boundedLocalInput { return }
        entry.cancelReopenTimeout()
        let reopenItem = DispatchWorkItem { [weak self, weak entry] in
            guard let self else { return }
            entry?.reopenTimeout = nil
            guard self.generation == expected, self.entries[token]?.recovering == true else { return }
            self.disconnect(expected, error: .interrupted)
        }
        entry.reopenTimeout = reopenItem
        queue.asyncAfter(deadline: .now() + timeout, execute: reopenItem)
    }

    private func failRecovery(_ token: UUID, error: MediaDecodeError) {
        guard let entry = entries[token] else { return }
        entry.cancelReopenTimeout()
        entry.recovering = false
        entry.initialVideo = nil
        entry.pendingAction = nil
        entry.lifecycle.close(error)
        entry.setState(.failed(error))
        closeRemote(token, entry: entry)
    }

    fileprivate func setStateHandler(_ token: UUID, handler: @escaping (MediaDecodeStreamState) -> Void) {
        queue.async {
            guard let entry = self.entries[token] else { handler(.failed(.closed)); return }
            entry.stateHandler = handler
            handler(entry.state)
        }
    }

    private func admit(audio: Bool = false) -> Bool {
        admissionLock.lock(); defer { admissionLock.unlock() }
        guard MediaDecodeLimits.admits(audio: audio, streams: admissions, audioStreams: audioAdmissions) else { return false }
        admissions += 1
        if audio { audioAdmissions += 1 }
        return true
    }

    private func releaseAdmission(audio: Bool = false) {
        admissionLock.lock()
        admissions -= 1
        if audio { audioAdmissions -= 1 }
        admissionLock.unlock()
    }

    private func prepare(path: String, audio: Bool, hardware: Bool = true, ignoreEditList: Bool = false, completion: @escaping (UUID?, MediaDecodeError?) -> Void) {
        guard admit(audio: audio) else { queue.async { completion(nil, .busy) }; return }
        inputQueue.async {
            let descriptor = openMediaFile(path)
            var info = stat()
            guard descriptor >= 0, fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, MediaDecodeInput.accepts(size: Int64(info.st_size)) else {
                if descriptor >= 0 { closeMediaFile(descriptor) }
                self.releaseAdmission(audio: audio); self.queue.async { completion(nil, .rejected) }; return
            }
            let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            guard let fingerprint = MediaDecodeInput.fingerprint(file: descriptor, size: Int64(info.st_size)) else {
                self.releaseAdmission(audio: audio); self.queue.async { completion(nil, .rejected) }; return
            }
            let key = MediaDecodeInput.identity(info: info, fingerprint: fingerprint)
            self.queue.async {
                guard !self.policy.contains(key) else { self.releaseAdmission(audio: audio); completion(nil, .poisoned); return }
                guard !self.fingerprintsBeingAttributed.contains(fingerprint) else { self.releaseAdmission(audio: audio); completion(nil, .busy); return }
                let input = Input.file(file, fingerprint: fingerprint, size: Int64(info.st_size))
                if self.policy.contains(fingerprint: fingerprint) {
                    self.hashQueue.async {
                        let digest = MediaDecodeInput.contentKey(file: descriptor, size: Int64(info.st_size))
                        self.queue.async {
                            guard let digest else { self.releaseAdmission(audio: audio); completion(nil, .rejected); return }
                            guard !self.policy.contains(fingerprint: fingerprint, digest: digest) else { self.releaseAdmission(audio: audio); completion(nil, .poisoned); return }
                            self.prepare(input: input, key: key, audio: audio, hardware: hardware, ignoreEditList: ignoreEditList, completion: completion)
                        }
                    }
                } else {
                    self.prepare(input: input, key: key, audio: audio, hardware: hardware, ignoreEditList: ignoreEditList, completion: completion)
                }
            }
        }
    }

    private func prepare(input: Input, key: String, audio: Bool, hardware: Bool, ignoreEditList: Bool, cancellation: MediaDecodeOpenCancellation? = nil, completion: @escaping (UUID?, MediaDecodeError?) -> Void) {
        guard !policy.contains(key) else { releaseAdmission(audio: audio); completion(nil, .poisoned); return }
        connect { [weak self] accepted in
            guard let self else { completion(nil, .closed); return }
            guard cancellation?.isCancelled != true else { self.releaseAdmission(audio: audio); completion(nil, .closed); return }
            guard accepted, let board = self.board else { self.releaseAdmission(audio: audio); completion(nil, .unavailable); return }
            let used = Set(self.entries.values.map(\.slot))
            guard let slot = (0 ..< Int32(MediaDecodeLimits.maximumStreams)).first(where: { !used.contains($0) }), let marker = MediaDecodeLimits.marker(board, slot: slot) else {
                self.releaseAdmission(audio: audio); completion(nil, .busy); return
            }
            var ring: IOSurface?
            if audio {
                if let reused = self.reusableAudioRings.popLast(),
                   !reused.purgeable || reused.surface.setPurgeable([], oldState: nil) == KERN_SUCCESS {
                    ring = reused.surface
                } else {
                    ring = MediaDecodeLimits.makeBytes(Int(MDRingSize(MediaDecodeLimits.audioCapacity)))
                }
                guard let ring, MDRingInitialize(ring, MediaDecodeLimits.audioCapacity) else {
                    self.releaseAdmission(audio: audio); completion(nil, .unavailable); return
                }
            }
            marker.state = 0
            marker.cancelled = false
            let token = UUID()
            self.entries[token] = Entry(slot: slot, key: key, input: input, ring: ring, audio: audio, hardware: hardware, ignoreEditList: ignoreEditList)
            completion(token, nil)
        }
    }

    private func sendOpen(_ entry: Entry, board: IOSurface, completion: @escaping (Int64, IOSurface?, Data?) -> Void) {
        switch entry.input {
        case let .file(file, _, _):
            if let options = entry.assetOptions {
                proxy()?.openAsset(file, board: board, slot: entry.slot, audio: entry.audio, options: options, fileExtension: entry.assetExtension, ring: entry.ring, reply: { completion($0, nil, nil) })
                return
            }
            proxy()?.open(file, board: board, slot: entry.slot, audio: entry.audio, hardware: entry.hardware, ignoreEditList: entry.ignoreEditList, ring: entry.ring, reply: completion)
        case let .remote(input, size):
            proxy()?.openInput(input, size: size, board: board, slot: entry.slot, audio: entry.audio, hardware: entry.hardware, ignoreEditList: entry.ignoreEditList, ring: entry.ring, reply: completion)
        }
    }

    private func begin(_ token: UUID, failure: @escaping (MediaDecodeError) -> Void) -> (Entry, UUID)? {
        guard let entry = entries[token] else { failure(.closed); return nil }
        guard let operation = entry.lifecycle.begin(failure) else { return nil }
        if !entry.recovering { armTimeout(token, operation: operation) }
        return (entry, operation)
    }

    private func armTimeout(_ token: UUID, operation: UUID) {
        guard let entry = entries[token], entry.lifecycle.current == operation else { return }
        if case .remote = entry.input, !entry.firstFrame, !entry.boundedLocalInput { return }
        let deadline = DispatchTime.now() + (entry.operationTimeout ?? timeout)
        let previous = entry.operationDeadline
        entry.operationDeadline = deadline
        if let previous, previous <= deadline { return }
        if let timer = entry.operationTimer {
            timer.schedule(deadline: deadline)
        } else {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.setEventHandler { [weak self] in self?.checkOperationTimeout(token) }
            timer.schedule(deadline: deadline)
            entry.operationTimer = timer
            timer.resume()
        }
    }

    private func checkOperationTimeout(_ token: UUID) {
        guard let entry = entries[token] else { return }
        guard let deadline = entry.operationDeadline, entry.lifecycle.current != nil, !entry.recovering else {
            entry.operationDeadline = nil
            return
        }
        if deadline > .now() {
            entry.operationTimer?.schedule(deadline: deadline)
        } else {
            entry.operationDeadline = nil
            disconnect(generation, error: .interrupted)
        }
    }

    private func finish(_ token: UUID, _ operation: UUID) -> Entry? {
        guard let entry = entries[token], entry.lifecycle.finish(operation) else { return nil }
        entry.pendingAction = nil
        return entry
    }

    func open(path: String, audio: Bool, hardware: Bool = true, ignoreEditList: Bool = false, prefetchVideo: Bool = false, replyQueue: DispatchQueue? = nil, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
        let deliver: (Result<MediaDecodeStream, MediaDecodeError>) -> Void = { result in
            if let replyQueue { replyQueue.async { completion(result) } } else { completion(result) }
        }
        prepare(path: path, audio: audio, hardware: hardware, ignoreEditList: ignoreEditList) { token, error in
            guard let token else { deliver(.failure(error ?? .rejected)); return }
            self.openPrepared(token, replyQueue: replyQueue, prefetchVideo: prefetchVideo && !audio, completion: deliver)
        }
    }

    public func open(input: MediaDecodeInputXPC, size: Int64, identity: String, audio: Bool, hardware: Bool = true, ignoreEditList: Bool = false, prefetchVideo: Bool = false, replyQueue: DispatchQueue? = nil, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
        let deliver: (Result<MediaDecodeStream, MediaDecodeError>) -> Void = { result in
            if let replyQueue { replyQueue.async { completion(result) } } else { completion(result) }
        }
        guard MediaDecodeInput.accepts(size: size), !identity.isEmpty, identity.utf8.count <= 8192 else { queue.async { deliver(.failure(.rejected)) }; return }
        guard admit(audio: audio) else { queue.async { deliver(.failure(.busy)) }; return }
        queue.async {
            let key = MediaDecodeInput.digest(Data(("resource:" + identity).utf8))
            self.prepare(input: .remote(input, size: size), key: key, audio: audio, hardware: hardware, ignoreEditList: ignoreEditList) { token, error in
                guard let token else { deliver(.failure(error ?? .rejected)); return }
                self.openPrepared(token, replyQueue: replyQueue, prefetchVideo: prefetchVideo && !audio, completion: deliver)
            }
        }
    }

    public func openCancellableLocalInput(_ input: MediaDecodeInputXPC, size: Int64, identity: String, audio: Bool,
                                          cancellation: MediaDecodeOpenCancellation, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
        let request = CancellableOpen(completion)
        cancellation.register { [weak self, request] in
            self?.queue.async { [weak self, request] in
                if let token = request.token { self?.close(token) }
                request.finish(.failure(.closed))
            }
        }
        queue.async {
            guard !cancellation.isCancelled else { request.finish(.failure(.closed)); return }
            guard MediaDecodeInput.accepts(size: size), !identity.isEmpty, identity.utf8.count <= 8192 else {
                request.finish(.failure(.rejected)); return
            }
            guard self.admit(audio: audio) else { request.finish(.failure(.busy)); return }
            let key = MediaDecodeInput.digest(Data(("resource:" + identity).utf8))
            self.prepare(input: .remote(input, size: size), key: key, audio: audio, hardware: true, ignoreEditList: false, cancellation: cancellation) { token, error in
                guard let token, let entry = self.entries[token] else {
                    request.finish(.failure(error ?? .rejected)); return
                }
                request.token = token
                guard !cancellation.isCancelled else {
                    self.close(token)
                    request.finish(.failure(.closed))
                    return
                }
                entry.boundedLocalInput = true
                self.openPrepared(token, replyQueue: nil) { result in
                    if cancellation.isCancelled {
                        if case let .success(stream) = result { stream.close() }
                        request.finish(.failure(.closed))
                    } else {
                        request.finish(result)
                    }
                }
            }
        }
    }

    private final class CancellableOpen {
        var token: UUID?
        private var completion: ((Result<MediaDecodeStream, MediaDecodeError>) -> Void)?

        init(_ completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
            self.completion = completion
        }

        func finish(_ result: Result<MediaDecodeStream, MediaDecodeError>) {
            let completion = self.completion
            self.completion = nil
            completion?(result)
        }
    }

    private func openPrepared(_ token: UUID, replyQueue: DispatchQueue?, prefetchVideo: Bool = false, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
        guard let (entry, operation) = begin(token, failure: { completion(.failure($0)) }), let board else { return }
        let expected = generation
        if entry.boundedLocalInput { entry.openingRemote = true }
        sendOpen(entry, board: board) { id, surface, frameWire in
            self.queue.async {
                guard self.generation == expected else { return }
                if entry.boundedLocalInput, self.entries[token] === entry {
                    entry.openingRemote = false
                    if entry.closing {
                        entry.id = max(id, 0)
                        self.closeRemote(token, entry: entry)
                        return
                    }
                }
                guard let entry = self.finish(token, operation) else {
                    if id > 0 { self.proxy()?.close(id) {} }
                    return
                }
                if id == MediaDecodeLimits.busy {
                    self.remove(token)
                    completion(.failure(.busy))
                    return
                }
                if id == MediaDecodeLimits.missingTrack {
                    self.remove(token)
                    completion(.failure(.missingTrack))
                    return
                }
                let wire = MediaDecodeLimits.readMetadata(board: board, slot: entry.slot, count: 16)
                guard let info = MediaDecodeOpenReply.validate(id: id, wire: wire, audio: entry.audio, close: { id in
                    entry.id = id
                    self.close(token)
                }) else {
                    if id <= 0 { self.remove(token) }
                    completion(.failure(.rejected)); return
                }
                entry.id = id; entry.info = info; entry.remoteGeneration = self.generation
                guard self.receiveInitialVideo(entry, token: token, surface: surface, wire: frameWire), self.receiveInitialAudio(entry, board: board, info: info) else {
                    self.close(token)
                    completion(.failure(.invalidReply))
                    return
                }
                entry.bufferedAudio.enableCachedReads()
                let stream = MediaDecodeStream(client: self, token: token, info: info, replyQueue: replyQueue, audioBuffer: entry.audio ? entry.bufferedAudio : nil, prefetchVideo: prefetchVideo)
                entry.readAhead = stream.readAhead
                stream.readAhead?.start()
                completion(.success(stream))
            }
        }
    }

    private func receiveInitialVideo(_ entry: Entry, token: UUID, surface: IOSurface?, wire: Data?) -> Bool {
        guard surface != nil || wire != nil else { return true }
        guard !entry.audio, let surface, let wire, let values = MediaDecodeOpenReply.video(wire),
              let pixelBuffer = MediaDecodeLimits.pixelBuffer(surface), Self.attachColor(values, to: pixelBuffer) else { return false }
        let lease = MediaDecodeFrameLease(client: self, token: token, id: entry.id, frame: values[5], generation: entry.remoteGeneration)
        CVBufferSetAttachment(pixelBuffer, "org.telegram.MediaDecode.lease" as CFString, lease, .shouldNotPropagate)
        entry.initialVideo = MediaDecodeVideoFrame(pixelBuffer: pixelBuffer, pts: CMTime(value: values[0], timescale: Int32(values[2])), duration: CMTime(value: values[1], timescale: Int32(values[2])))
        return true
    }

    private func receiveInitialAudio(_ entry: Entry, board: IOSurface, info: MediaDecodeInfo) -> Bool {
        guard entry.audio else { return true }
        guard let frames = MediaDecodeOpenReply.audio(wire: MediaDecodeLimits.readMetadata(board: board, slot: entry.slot, count: 16), info: info, read: { count in
            guard let ring = entry.ring else { return nil }
            return MediaDecodeLimits.readAudio(ring, count: count)
        }) else { return false }
        if !frames.isEmpty { entry.bufferedAudio.append(frames) }
        return true
    }

    fileprivate func read(_ token: UUID, completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) {
        queue.async { [self] in
            guard let (entry, operation) = self.begin(token, failure: { completion(.failure($0)) }) else { return }
            entry.pendingAction = { [weak self] operation in
                self?.sendRead(token, operation: operation, completion: completion)
            }
            if !entry.recovering { entry.pendingAction?(operation) }
        }
    }

    private func sendRead(_ token: UUID, operation: UUID, completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) {
        guard let entry = entries[token] else { return }
        if let frame = entry.initialVideo {
            entry.initialVideo = nil
            guard self.finish(token, operation) != nil else { return }
            let end = CMTimeAdd(frame.pts, frame.duration)
            entry.recovery.progressed(from: entry.resumeTime, to: end)
            entry.resumeTime = end
            completion(.success(.video(frame)))
            return
        }
        if let frame = entry.bufferedAudio.take() {
            guard self.finish(token, operation) != nil else { return }
            deliverAudio(frame, entry: entry, token: token, completion: completion)
            return
        }
        let releasing = entry.pendingRelease
        if releasing != 0 {
            entry.pendingRelease = 0
            entry.pendingReleaseStamp &+= 1
            entry.cancelPendingReleaseFlush()
        }
        self.proxy()?.read(entry.id, releasingFrame: releasing) { status, surface in
            self.queue.async {
                guard let entry = self.finish(token, operation), let info = entry.info else { return }
                if status == 2 {
                    guard info.channels > 0, surface == nil, let ring = entry.ring, let board = self.board,
                          let wire = MediaDecodeLimits.readMetadata(board: board, slot: entry.slot, count: 3),
                          let values = MediaDecodeWire.decode(wire, count: 3), (0 ... 1).contains(values[2]),
                          values[0] > 0, values[0] <= MediaDecodeAudioBatch.maximumCount,
                          values[1] > 0, values[1] <= MediaDecodeLimits.audioCapacity else {
                        self.close(token); completion(.failure(.invalidReply)); return
                    }
                    let size = Int(values[1])
                    guard let data = MediaDecodeLimits.readAudio(ring, count: size),
                          let frames = MediaDecodeAudioBatch.decode(data, count: Int(values[0]), sampleRate: info.sampleRate, channels: info.channels) else {
                        self.close(token); completion(.failure(.invalidReply)); return
                    }
                    entry.bufferedAudio.append(frames)
                    if values[2] == 1 { entry.bufferedAudio.markEnded() }
                    guard let frame = entry.bufferedAudio.take() else { self.close(token); completion(.failure(.invalidReply)); return }
                    self.deliverAudio(frame, entry: entry, token: token, completion: completion)
                    return
                }
                guard status == 1 else {
                    completion(status == 0 ? .success(nil) : .failure(status == -2 ? .busy : .rejected)); return
                }
                guard let board = self.board, let wire = MediaDecodeLimits.readMetadata(board: board, slot: entry.slot, count: 14), let values = MediaDecodeWire.decode(wire, count: 14), MediaDecodeLimits.acceptsTime(value: values[0], timescale: values[2]), let duration = MediaDecodeFrameTiming.duration(values, asset: entry.assetOptions != nil && !entry.audio), (0 ... 1).contains(values[10]) else {
                    self.close(token); completion(.failure(.invalidReply)); return
                }
                let pts = CMTime(value: values[0], timescale: Int32(values[2]))
                let end = duration.isNumeric ? CMTimeAdd(pts, duration) : pts
                if info.channels > 0 {
                    guard (0 ... 3).contains(values[6]), let format = MediaDecodePCMFormat(rawValue: Int32(values[6])),
                          entry.assetOptions != nil || format == .int16,
                          entry.discardBefore == .zero || format == .int16,
                          surface == nil, values[5] == 0, let ring = entry.ring, values[3] > 0,
                          values[3] <= MediaDecodeLimits.audioCapacity / (info.channels * format.bytesPerSample),
                          values[4] == values[3] * Int64(info.channels * format.bytesPerSample) else {
                        self.close(token); completion(.failure(.invalidReply)); return
                    }
                    guard var data = MediaDecodeLimits.readAudio(ring, count: Int(values[4])) else { self.close(token); completion(.failure(.invalidReply)); return }
                    let duration = CMTime(value: values[3], timescale: Int32(info.sampleRate))
                    let end = CMTimeAdd(pts, duration)
                    if end <= entry.discardBefore && entry.discardBefore > .zero {
                        self.read(token, completion: completion)
                        return
                    }
                    var sampleCount = Int(values[3])
                    var framePTS = pts
                    var frameDuration = duration
                    if pts < entry.discardBefore && entry.discardBefore > .zero {
                        let delta = CMTimeSubtract(entry.discardBefore, pts)
                        let trim = min(sampleCount, max(0, Int(CMTimeConvertScale(delta, timescale: Int32(info.sampleRate), method: .roundTowardPositiveInfinity).value)))
                        if trim == sampleCount { self.read(token, completion: completion); return }
                        data.removeFirst(trim * info.channels * 2)
                        sampleCount -= trim
                        framePTS = CMTimeAdd(pts, CMTime(value: Int64(trim), timescale: Int32(info.sampleRate)))
                        frameDuration = CMTime(value: Int64(sampleCount), timescale: Int32(info.sampleRate))
                    }
                    entry.recovery.progressed(from: entry.resumeTime, to: CMTimeAdd(framePTS, frameDuration))
                    entry.resumeTime = CMTimeAdd(framePTS, frameDuration)
                    entry.discardBefore = .zero
                    completion(.success(.audio(MediaDecodeAudioFrame(data: data, sampleCount: sampleCount, sampleRate: info.sampleRate, channels: info.channels, pts: framePTS, duration: frameDuration, format: format))))
                } else {
                    guard values[3] == 0, values[4] == 0, values[5] > 0, let surface, let pixelBuffer = MediaDecodeLimits.pixelBuffer(surface), Self.attachColor(values, to: pixelBuffer) else {
                        self.close(token); completion(.failure(.invalidReply)); return
                    }
                    if end <= entry.discardBefore && entry.discardBefore > .zero {
                        if entry.pendingRelease != 0 {
                            let previous = entry.pendingRelease
                            entry.pendingRelease = 0
                            self.proxy()?.releaseFrame(entry.id, frame: previous)
                        }
                        entry.pendingRelease = values[5]
                        self.read(token, completion: completion)
                        return
                    }
                    entry.recovery.progressed(from: entry.resumeTime, to: end)
                    entry.resumeTime = end
                    entry.discardBefore = .zero
                    let lease = MediaDecodeFrameLease(client: self, token: token, id: entry.id, frame: values[5], generation: entry.remoteGeneration)
                    CVBufferSetAttachment(pixelBuffer, "org.telegram.MediaDecode.lease" as CFString, lease, .shouldNotPropagate)
                    completion(.success(.video(MediaDecodeVideoFrame(pixelBuffer: pixelBuffer, pts: pts, duration: duration))))
                }
            }
        }
    }

    private func deliverAudio(_ frame: MediaDecodeAudioFrame, entry: Entry, token: UUID, completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) {
        let end = CMTimeAdd(frame.pts, frame.duration)
        if end <= entry.discardBefore && entry.discardBefore > .zero { read(token, completion: completion); return }
        var delivered = frame
        if frame.pts < entry.discardBefore && entry.discardBefore > .zero {
            let delta = CMTimeSubtract(entry.discardBefore, frame.pts)
            let trim = min(frame.sampleCount, max(0, Int(CMTimeConvertScale(delta, timescale: Int32(frame.sampleRate), method: .roundTowardPositiveInfinity).value)))
            if trim == frame.sampleCount { read(token, completion: completion); return }
            let count = frame.sampleCount - trim
            delivered = MediaDecodeAudioFrame(data: Data(frame.data.dropFirst(trim * frame.channels * 2)), sampleCount: count, sampleRate: frame.sampleRate, channels: frame.channels, pts: CMTimeAdd(frame.pts, CMTime(value: Int64(trim), timescale: Int32(frame.sampleRate))), duration: CMTime(value: Int64(count), timescale: Int32(frame.sampleRate)))
        }
        entry.recovery.progressed(from: entry.resumeTime, to: CMTimeAdd(delivered.pts, delivered.duration))
        entry.resumeTime = CMTimeAdd(delivered.pts, delivered.duration)
        entry.discardBefore = .zero
        entry.bufferedAudio.enableCachedReads()
        completion(.success(.audio(delivered)))
    }

    private static func attachColor(_ values: [Int64], to buffer: CVPixelBuffer) -> Bool {
        guard (0 ... 1).contains(values[9]), (0 ... 1).contains(values[10]) else { return false }
        return MediaDecodeVideoColor.attach(matrix: values[6], primaries: values[7], transfer: values[8], chromaLeft: values[10] == 1, to: buffer)
    }

    fileprivate func releaseFrame(token: UUID, id: Int64, frame: Int64, generation: UInt64) {
        queue.async { [self] in
            guard self.generation == generation, let entry = self.entries[token], entry.id == id, !entry.closing else { return }
            if entry.pendingRelease != 0 {
                let previous = entry.pendingRelease
                entry.pendingRelease = 0
                self.proxy()?.releaseFrame(id, frame: previous)
            }
            entry.pendingRelease = frame
            entry.pendingReleaseStamp &+= 1
            if entry.pendingReleaseFlush == nil {
                self.schedulePendingReleaseFlush(token: token, entry: entry, id: id, generation: generation)
            }
        }
    }

    private func schedulePendingReleaseFlush(token: UUID, entry: Entry, id: Int64, generation: UInt64) {
        entry.cancelPendingReleaseFlush()
        let stamp = entry.pendingReleaseStamp
        let item = DispatchWorkItem { [weak self, weak entry] in
            guard let self, let entry else { return }
            entry.pendingReleaseFlush = nil
            self.pendingReleaseFlushWakeups += 1
            guard self.generation == generation, self.entries[token] === entry, entry.id == id, !entry.closing, entry.pendingRelease != 0 else { return }
            if entry.pendingReleaseStamp == stamp {
                let frame = entry.pendingRelease
                entry.pendingRelease = 0
                entry.pendingReleaseStamp &+= 1
                self.proxy()?.releaseFrame(id, frame: frame)
            } else {
                self.schedulePendingReleaseFlush(token: token, entry: entry, id: id, generation: generation)
            }
        }
        entry.pendingReleaseFlush = item
        queue.asyncAfter(deadline: .now() + 0.05, execute: item)
    }

    fileprivate func seek(_ token: UUID, to time: CMTime, completion: @escaping (Bool) -> Void) {
        queue.async { [self] in
            guard time.isNumeric, time.timescale > 0, time.value >= 0 else { completion(false); return }
            guard let (entry, operation) = self.begin(token, failure: { _ in completion(false) }) else { return }
            entry.pendingAction = { [weak self] operation in
                guard let self, let entry = self.entries[token] else { return }
                if entry.pendingRelease != 0 {
                    let frame = entry.pendingRelease
                    entry.pendingRelease = 0
                    entry.pendingReleaseStamp &+= 1
                    entry.cancelPendingReleaseFlush()
                    self.proxy()?.releaseFrame(entry.id, frame: frame)
                }
                self.proxy()?.seek(entry.id, value: time.value, timescale: time.timescale) { success in
                    self.queue.async {
                        guard let entry = self.finish(token, operation) else { return }
                        if success { entry.initialVideo = nil; entry.resumeTime = time; entry.discardBefore = time; entry.bufferedAudio.reset() }
                        completion(success)
                    }
                }
            }
            if !entry.recovering { entry.pendingAction?(operation) }
        }
    }

    fileprivate func close(_ token: UUID) {
        queue.async { [self] in
            guard let entry = self.entries[token], !entry.closing else { return }
            entry.closing = true
            entry.pendingAction = nil
            entry.pendingRelease = 0
            entry.pendingReleaseStamp &+= 1
            entry.cancelPendingReleaseFlush()
            entry.cancelReopenTimeout()
            entry.lifecycle.close(.closed)
            entry.initialVideo = nil
            entry.bufferedAudio.close()
            entry.stateHandler = nil
            entry.recovering = false
            self.closeRemote(token, entry: entry)
        }
    }

    private func closeRemote(_ token: UUID, entry: Entry) {
        guard ready, entry.openingRemote || entry.id > 0 else {
            if entry.closing { remove(token) }
            return
        }
        guard !entry.closingRemote else { return }
        let generation = self.generation
        if !entry.openingRemote {
            entry.closingRemote = true
            proxy()?.close(entry.id) {
                self.queue.async {
                    guard self.generation == generation, self.entries[token] === entry else { return }
                    entry.id = 0
                    entry.closingRemote = false
                    entry.cancelCloseTimeout()
                    if entry.closing { self.remove(token, recycleRing: true) }
                }
            }
        }
        entry.cancelCloseTimeout()
        let closeItem = DispatchWorkItem { [weak self, weak entry] in
            guard let self else { return }
            self.closeTimeoutWakeups += 1
            guard let entry, self.entries[token] === entry, entry.openingRemote || entry.closingRemote else { return }
            entry.closeTimeout = nil
            self.disconnect(generation, error: .interrupted)
        }
        entry.closeTimeout = closeItem
        queue.asyncAfter(deadline: .now() + timeout, execute: closeItem)
    }

    private func remove(_ token: UUID, recycleRing: Bool = false) {
        guard let entry = entries.removeValue(forKey: token) else { return }
        entry.cancelPendingReleaseFlush()
        entry.cancelCloseTimeout()
        entry.cancelReopenTimeout()
        if recycleRing, let ring = entry.ring, reusableAudioRings.count < 4 {
            reusableAudioRings.append((ring, false))
            if !audioRingSweepScheduled {
                audioRingSweepScheduled = true
                queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.makeIdleAudioRingsPurgeable() }
            }
        }
        entry.lifecycle.close(.closed)
        if let board, let marker = MediaDecodeLimits.marker(board, slot: entry.slot) { marker.state = 0 }
        releaseAdmission(audio: entry.audio)
    }

    private func makeIdleAudioRingsPurgeable() {
        audioRingSweepScheduled = false
        for index in reusableAudioRings.indices where !reusableAudioRings[index].purgeable {
            let surface = reusableAudioRings[index].surface
            reusableAudioRings[index].purgeable = surface.setPurgeable(.purgeableVolatile, oldState: nil) == KERN_SUCCESS
        }
    }

    public func timing(path: String, fragment: Bool = false, completion: @escaping (Result<MediaDecodeTiming, MediaDecodeError>) -> Void) {
        prepare(path: path, audio: false) { token, error in
            guard let token else { completion(.failure(error ?? .rejected)); return }
            guard let (entry, operation) = self.begin(token, failure: { completion(.failure($0)) }), let board = self.board else { return }
            guard case let .file(file, _, _) = entry.input else { self.remove(token); completion(.failure(.rejected)); return }
            self.proxy()?.timing(file, board: board, slot: entry.slot, fragment: fragment) { success in
                self.queue.async {
                    guard self.finish(token, operation) != nil else { return }
                    let wire = success ? MediaDecodeLimits.readMetadata(board: board, slot: entry.slot, count: 7) : nil
                    self.remove(token)
                    guard let wire, let value = MediaDecodeTiming(wire: wire) else { completion(.failure(.rejected)); return }
                    completion(.success(value))
                }
            }
        }
    }

    public func metadata(path: String, completion: @escaping (Result<MediaDecodeMetadata, MediaDecodeError>) -> Void) {
        let cached = metadataCache.lookup(path)
        if let value = cached.value { queue.async { completion(.success(value)) }; return }
        let cacheKey = cached.key
        let fileExtension = URL(fileURLWithPath: path).pathExtension.lowercased()
        guard fileExtension.utf8.count <= 16 else { completion(.failure(.rejected)); return }
        guard let cacheKey else {
            runMetadata(path: path, cacheKey: nil, fileExtension: fileExtension, completion: completion)
            return
        }
        let coalesceKey = "\(cacheKey)|\(fileExtension)"
        queue.async {
            if let value = self.metadataCache.lookup(path).value {
                completion(.success(value))
                return
            }
            if self.metadataWaiters[coalesceKey] != nil {
                self.metadataWaiters[coalesceKey]?.append(completion)
                return
            }
            self.metadataWaiters[coalesceKey] = [completion]
            self.runMetadata(path: path, cacheKey: cacheKey, fileExtension: fileExtension) { [weak self] result in
                guard let self else { return }
                let waiters = self.metadataWaiters.removeValue(forKey: coalesceKey) ?? []
                for waiter in waiters {
                    waiter(result)
                }
            }
        }
    }

    private func runMetadata(path: String, cacheKey: String?, fileExtension: String, completion: @escaping (Result<MediaDecodeMetadata, MediaDecodeError>) -> Void) {
        prepare(path: path, audio: false) { [weak self] token, error in
            guard let self else { completion(.failure(.closed)); return }
            guard let token else { completion(.failure(error ?? .rejected)); return }
            guard let (entry, operation) = self.begin(token, failure: { completion(.failure($0)) }), let board = self.board else { return }
            guard case let .file(file, _, _) = entry.input else { self.remove(token); completion(.failure(.rejected)); return }
            self.proxy()?.metadata(file, board: board, slot: entry.slot, fileExtension: fileExtension) { [weak self] success, title, performer, artwork in
                guard let self else { completion(.failure(.closed)); return }
                self.queue.async { [weak self] in
                    guard let self else { completion(.failure(.closed)); return }
                    guard self.finish(token, operation) != nil else { return }
                    defer { self.remove(token) }
                    guard success, let wire = MediaDecodeLimits.readMetadata(board: board, slot: entry.slot, count: 9) else { completion(.failure(.rejected)); return }
                    if let artwork {
                        guard artwork.width <= 320, artwork.height <= 320, artwork.pixelFormat == kCVPixelFormatType_32BGRA,
                              MediaDecodeLimits.pixelBuffer(artwork) != nil else { completion(.failure(.invalidReply)); return }
                    }
                    guard let metadata = MediaDecodeMetadata(wire: wire, title: title, performer: performer) else { completion(.failure(.invalidReply)); return }
                    if let cacheKey { self.metadataCache.store(metadata, key: cacheKey) }
                    completion(.success(metadata))
                }
            }
        }
    }

    @discardableResult
    public func firstFrame(input: MediaDecodeInputXPC, size: Int64, identity: String, resourceIdentity: String? = nil, maximumSize: CGSize, completion: @escaping (Result<CVPixelBuffer, MediaDecodeError>) -> Void) -> MediaDecodeRequest {
        let request = MediaDecodeRequest()
        let deliver: (Result<CVPixelBuffer, MediaDecodeError>) -> Void = { result in
            request.finish()
            if !request.isCancelled { completion(result) }
        }
        guard maximumSize.width.isFinite, maximumSize.height.isFinite,
              maximumSize.width >= 1, maximumSize.height >= 1, maximumSize.width <= 2048, maximumSize.height <= 2048,
              MediaDecodeInput.accepts(size: size), !identity.isEmpty, identity.utf8.count <= 8192,
              resourceIdentity.map({ !$0.isEmpty && $0.utf8.count <= 8192 }) ?? true else { queue.async { deliver(.failure(.rejected)) }; return request }
        guard admit() else { queue.async { deliver(.failure(.busy)) }; return request }
        queue.async {
            guard !request.isCancelled else { self.releaseAdmission(); return }
            let key = MediaDecodeInput.digest(Data(("resource:" + identity).utf8))
            let resourceKey = resourceIdentity.map { MediaDecodeInput.digest(Data(("resource:" + $0).utf8)) }
            if self.policy.contains(key) || resourceKey.map({ self.policy.contains($0) }) == true {
                self.policy.record(key: key, marker: 2)
                if let resourceKey { self.policy.record(key: resourceKey, marker: 2) }
                self.releaseAdmission()
                deliver(.failure(.poisoned))
                return
            }
            self.prepare(input: .remote(input, size: size), key: key, audio: false, hardware: true, ignoreEditList: false) { token, error in
                guard let token else { deliver(.failure(error ?? .rejected)); return }
                guard !request.isCancelled else { self.remove(token); return }
                guard let entry = self.entries[token] else { return }
                entry.firstFrame = true
                entry.thumbnailResourceKey = resourceKey
                guard let (entry, operation) = self.begin(token, failure: { deliver(.failure($0)) }), let board = self.board,
                      let marker = MediaDecodeLimits.marker(board, slot: entry.slot) else { return }
                request.onCancel {
                    self.queue.async {
                        guard self.entries[token] === entry else { return }
                        marker.cancelled = true
                    }
                }
                self.proxy()?.firstFrame(input, size: size, board: board, slot: entry.slot, width: Int32(maximumSize.width), height: Int32(maximumSize.height)) { status, surface in
                    self.queue.async {
                        guard self.finish(token, operation) != nil else { return }
                        defer { request.finish(); self.remove(token) }
                        guard status != -2 else { deliver(.failure(.busy)); return }
                        guard status == 1, let surface else { deliver(.failure(.rejected)); return }
                        guard surface.width <= Int(maximumSize.width), surface.height <= Int(maximumSize.height), surface.pixelFormat == kCVPixelFormatType_32BGRA,
                              let buffer = MediaDecodeLimits.pixelBuffer(surface),
                              let data = MediaDecodeLimits.readMetadata(board: board, slot: entry.slot, count: 3),
                              let metadata = MediaDecodeWire.decode(data, count: 3),
                              let sourceSize = MediaDecodeImages.validatedSourceSize(CGSize(width: Double(bitPattern: UInt64(bitPattern: metadata[1])), height: Double(bitPattern: UInt64(bitPattern: metadata[2])))),
                              let colorSpace = MediaDecodeImages.thumbnailColorSpace(metadata[0]) else { deliver(.failure(.invalidReply)); return }
                        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
                        CVBufferSetAttachment(buffer, "org.telegram.MediaDecode.sourceSize" as CFString, [Double(sourceSize.width), Double(sourceSize.height)] as CFArray, .shouldPropagate)
                        deliver(.success(buffer))
                    }
                }
            }
        }
        return request
    }
}

enum MediaDecodeFrameTiming {
    static func duration(_ values: [Int64], asset: Bool) -> CMTime? {
        guard values.count == 14, values[1] >= 0 else { return nil }
        if values[13] == 0 {
            guard MediaDecodeLimits.acceptsTime(value: values[1], timescale: values[2]) else { return nil }
            return CMTime(value: values[1], timescale: Int32(values[2]))
        }
        guard values[13] == 1 else { return nil }
        if asset && values[1] == 0 && values[11] == 0 && values[12] == 0 { return .invalid }
        guard (values[12] == 1 || values[12] == 3), MediaDecodeLimits.acceptsTime(value: values[1], timescale: values[11]) else { return nil }
        return CMTime(value: values[1], timescale: Int32(values[11]), flags: CMTimeFlags(rawValue: UInt32(values[12])), epoch: 0)
    }
}

struct MediaDecodeRecoveryBudget {
    private var deadline: TimeInterval?
    private var attempts = 0

    mutating func interrupted(at now: TimeInterval) -> Bool {
        if deadline == nil { deadline = now + 15 }
        attempts += 1
        return attempts <= 3 && !expired(at: now)
    }

    func expired(at now: TimeInterval) -> Bool {
        deadline.map { now >= $0 } ?? false
    }

    mutating func progressed(from previous: CMTime, to next: CMTime) {
        guard next.isNumeric, previous.isNumeric, next > previous else { return }
        deadline = nil
        attempts = 0
    }
}

final class MediaDecodeOperation {
    private(set) var current: UUID?
    private var terminalError: MediaDecodeError?
    var isClosed: Bool { terminalError != nil }
    private var failure: ((MediaDecodeError) -> Void)?

    func begin(_ failure: @escaping (MediaDecodeError) -> Void) -> UUID? {
        guard let terminalError else {
            guard current == nil else { failure(.busy); return nil }
            let operation = UUID()
            current = operation; self.failure = failure
            return operation
        }
        failure(terminalError)
        return nil
    }

    func restart() {
        guard !isClosed, current != nil else { return }
        current = UUID()
    }

    func finish(_ operation: UUID) -> Bool {
        guard !isClosed, current == operation else { return false }
        current = nil; failure = nil
        return true
    }

    @discardableResult func close(_ error: MediaDecodeError) -> Bool {
        guard !isClosed else { return false }
        terminalError = error; current = nil
        let completion = failure; failure = nil
        completion?(error)
        return true
    }
}

enum MediaDecodeOpenReply {
    static func audio(wire: Data?, info: MediaDecodeInfo, read: (Int) -> Data?) -> [MediaDecodeAudioFrame]? {
        guard let wire, let values = MediaDecodeWire.decode(wire, count: 16),
              values[15] >= 0, values[15] <= MediaDecodeLimits.audioCapacity else { return nil }
        guard values[15] != 0 else { return [] }
        guard info.channels > 0, let data = read(Int(values[15])), data.count == Int(values[15]) else { return nil }
        return MediaDecodeAudioBatch.decode(data, count: 1, sampleRate: info.sampleRate, channels: info.channels)
    }

    static func video(_ wire: Data) -> [Int64]? {
        guard let values = MediaDecodeWire.decode(wire, count: 14),
              MediaDecodeLimits.acceptsTime(value: values[0], timescale: values[2]),
              MediaDecodeLimits.acceptsTime(value: values[1], timescale: values[2]), values[1] >= 0,
              values[3] == 0, values[4] == 0, values[5] > 0, values[5] < Int64.max,
              (0 ... 3).contains(values[6]), (0 ... 3).contains(values[7]), (0 ... 4).contains(values[8]),
              (0 ... 1).contains(values[9]), (0 ... 1).contains(values[10]),
              values[11] == 0, values[12] == 0, values[13] == 0 else { return nil }
        return values
    }

    static func validate(id: Int64, wire: Data?, audio: Bool, close: (Int64) -> Void) -> MediaDecodeInfo? {
        guard id > 0 else { return nil }
        guard let wire, let info = MediaDecodeInfo(wire: wire), (info.channels > 0) == audio else {
            close(id)
            return nil
        }
        return info
    }
}

enum MediaDecodeInput {
    static func accepts(size: Int64) -> Bool { size > 0 && size <= 68_719_476_736 }

    static func digest(_ data: Data) -> String {
        SHA256Digest.hexadecimal(SHA256Digest.hash(data))
    }

    private static func fileTimes(_ info: stat) -> (modificationSeconds: Int64, modificationNanoseconds: Int64, changeSeconds: Int64, changeNanoseconds: Int64) {
        #if os(Linux)
        return (Int64(info.st_mtim.tv_sec), Int64(info.st_mtim.tv_nsec), Int64(info.st_ctim.tv_sec), Int64(info.st_ctim.tv_nsec))
        #else
        return (Int64(info.st_mtimespec.tv_sec), Int64(info.st_mtimespec.tv_nsec), Int64(info.st_ctimespec.tv_sec), Int64(info.st_ctimespec.tv_nsec))
        #endif
    }

    static func identity(info: stat, fingerprint: String) -> String {
        let times = fileTimes(info)
        return digest(Data("file:\(info.st_dev):\(info.st_ino):\(info.st_size):\(times.modificationSeconds):\(times.modificationNanoseconds):\(times.changeSeconds):\(times.changeNanoseconds):\(fingerprint)".utf8))
    }

    static func fingerprint(file: Int32, size: Int64) -> String? {
        guard accepts(size: size) else { return nil }
        var data = MediaDecodeWire.encode([size])
        let length = Int(min(size, 4096))
        let offsets: [Int64] = size > 4096 ? [0, size - Int64(length)] : [0]
        for offset in offsets {
            var bytes = [UInt8](repeating: 0, count: length)
            var count: Int
            repeat { count = pread(file, &bytes, length, off_t(offset)) } while count < 0 && errno == EINTR
            guard count == length else { return nil }
            data.append(contentsOf: bytes)
        }
        return digest(data)
    }

    static func contentKey(file: Int32, size: Int64) -> String? {
        var digest = SHA256Digest()
        var bytes = [UInt8](repeating: 0, count: 256 * 1024)
        var offset: Int64 = 0
        while offset < size {
            let length = min(bytes.count, Int(size - offset))
            let count = pread(file, &bytes, length, off_t(offset))
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            digest.update(count == bytes.count ? bytes : Array(bytes[..<count]))
            offset += Int64(count)
        }
        return SHA256Digest.hexadecimal(digest.finalize())
    }
}

private final class MediaDecodeFrameLease: NSObject {
    let client: MediaDecodeClient
    let token: UUID
    let id: Int64
    let frame: Int64
    let generation: UInt64

    init(client: MediaDecodeClient, token: UUID, id: Int64, frame: Int64, generation: UInt64) {
        self.client = client; self.token = token; self.id = id; self.frame = frame; self.generation = generation
    }

    deinit { client.releaseFrame(token: token, id: id, frame: frame, generation: generation) }
}
