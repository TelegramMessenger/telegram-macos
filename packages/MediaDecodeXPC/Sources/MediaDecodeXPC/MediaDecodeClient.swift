import Foundation
import PlatformServices

public extension MediaDecodeAudioFrame {
    var presentationTimeSeconds: Double { pts.seconds }
    var endTimeSeconds: Double { (pts + MediaTime(value: Int64(sampleCount), timescale: Int32(clamping: sampleRate))).seconds }

    func presentationSampleIndex(rate: Int32) -> Int64? {
        guard pts.isNumeric, pts.value != .min, rate > 0 else { return nil }
        let (scaled, overflow) = pts.value.multipliedReportingOverflow(by: Int64(rate)), scale = Int64(pts.timescale)
        guard !overflow else { return Int64(exactly: (pts.seconds * Double(rate)).rounded(.awayFromZero)) }
        return scaled / scale + (scaled % scale == 0 ? 0 : scaled.signum())
    }
}

public extension MediaDecodeInfo {
    var durationSeconds: Double { duration.seconds }
}

public final class MediaDecodeStream {
    public let info: MediaDecodeInfo
    private let client: MediaDecodeClient
    private let token: UUID
    private let replyQueue: DispatchQueue
    private let explicitReplyQueue: DispatchQueue?
    private let audioBuffer: MediaDecodeAudioReadBuffer<MediaDecodeAudioFrame, MediaTime>?
    let readAhead: MediaDecodeBufferedReader<MediaDecodeOutput, MediaTime>?

    init(client: MediaDecodeClient, token: UUID, info: MediaDecodeInfo, replyQueue: DispatchQueue? = nil, audioBuffer: MediaDecodeAudioReadBuffer<MediaDecodeAudioFrame, MediaTime>? = nil, prefetchVideo: Bool = false) {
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
        func deliverCached(_ result: Result<MediaDecodeOutput?, MediaDecodeError>) {
            if let explicitReplyQueue { explicitReplyQueue.async { completion(result) } } else { completion(result) }
        }
        let replyQueue = self.replyQueue
        if let readAhead {
            if let result = readAhead.takeCached() { return deliverCached(result) }
            return readAhead.read { result in replyQueue.async { completion(result) } }
        }
        if let frame = audioBuffer?.takeCached() { return deliverCached(.success(.audio(frame))) }
        if audioBuffer?.isAtEnd == true { return deliverCached(.success(nil)) }
        client.read(token) { result in replyQueue.async { completion(result) } }
    }

    public func seek(toSeconds seconds: Double, preferredTimescale: Int32, completion: @escaping (Bool) -> Void) {
        guard seconds.isFinite, seconds >= 0, preferredTimescale > 0 else {
            replyQueue.async { completion(false) }
            return
        }
        seek(to: MediaTime(seconds: seconds, preferredTimescale: preferredTimescale), completion: completion)
    }

    public func seek(toTimestamp time: MediaDecodeTimestamp?, completion: @escaping (Bool) -> Void) {
        seek(to: time?.mediaTime ?? .invalid, completion: completion)
    }

    public func seek(to time: MediaTime, completion: @escaping (Bool) -> Void) {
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

public final class MediaDecodeClient {
    public static let shared = MediaDecodeClient(poisonFile: MediaDecodeFailurePolicy.defaultPoisonFile, standby: { Platform.current.isolatedService(.mediaDecodeStandby) },
                                                 service: { Platform.current.isolatedService(.mediaDecode) })

    private enum Batch {
        case video(MediaDecodeVideoFrame)
        case audio([MediaDecodeAudioFrame], ended: Bool)
    }

    private enum Operation {
        case open((Result<MediaDecodeInfo, MediaDecodeError>) -> Void)
        case read((Result<MediaDecodeOutput?, MediaDecodeError>) -> Void)
        case seek(MediaTime, (Bool) -> Void)
        case picture((Result<MediaDecodeFirstFrame, MediaDecodeError>) -> Void)

        func fail(_ error: MediaDecodeError) {
            switch self {
            case let .open(completion): completion(.failure(error))
            case let .read(completion): completion(.failure(error))
            case let .seek(_, completion): completion(false)
            case let .picture(completion): completion(.failure(error))
            }
        }
    }

    private final class Worker {
        let service: () -> IsolatedService
        var lease: IsolatedLease?
        var epoch: UInt64 = 0
        var isReady = false

        init(_ service: @escaping () -> IsolatedService) { self.service = service }
    }

    private final class Entry {
        let token = UUID()
        let key: String
        let input: MediaDecodeInputSource
        let size: Int64
        let audio: Bool
        let hardware: Bool
        let ignoreEditList: Bool
        let editPixels: Int32
        var resourceKey: String?
        var pictureSize: CGSize?
        var inputTimeout: TimeInterval?
        var downloading: UInt64?
        var id: Int64 = 0
        var attempt: UInt64 = 0
        var isRequesting = false
        var isFetching = false
        var roomsMade = 0
        var blame: IsolatedServiceError?
        var isRecovering = false
        var isClosing = false
        var failure: MediaDecodeError?
        var operation: Operation?
        var info: MediaDecodeInfo?
        var initialVideo: MediaDecodeVideoFrame?
        var ahead: [Result<Batch?, MediaDecodeError>] = []
        var hasEnded = false
        weak var readAhead: MediaDecodeBufferedReader<MediaDecodeOutput, MediaTime>?
        var recovery = MediaDecodeRecoveryBudget()
        var discardBefore = MediaTime.zero
        var released: [Int64] = []
        var releaseStamp: UInt64 = 0
        var releaseFlush: DispatchWorkItem?
        var state: MediaDecodeStreamState = .ready
        var lastUse = 0.0
        var longestPicture = 0.0
        var stateHandler: ((MediaDecodeStreamState) -> Void)?
        let bufferedAudio = MediaDecodeAudioReadBuffer()

        init(key: String, input: MediaDecodeInputSource, size: Int64, audio: Bool, hardware: Bool, ignoreEditList: Bool, editPixels: Int32 = 0) {
            self.key = key; self.input = input; self.size = size
            self.audio = audio; self.hardware = hardware; self.ignoreEditList = ignoreEditList; self.editPixels = editPixels
        }

        deinit { releaseFlush?.cancel() }

        var readsAhead: Bool { !audio || size <= MediaDecodeClient.bufferedInputBytes }

        var resumeTime: MediaTime {
            get { bufferedAudio.resumeTime }
            set { bufferedAudio.resumeTime = newValue }
        }

        func finish() {
            operation = nil
            lastUse = ProcessInfo.processInfo.systemUptime
        }

        var isResting: Bool {
            !audio && id != 0 && info != nil && operation == nil && !isRequesting && !isRecovering && !isClosing && lastUse + longestPicture + 0.5 < ProcessInfo.processInfo.systemUptime
        }

        func takeReleased() -> [Int64] {
            defer { released.removeAll() }
            releaseFlush?.cancel()
            releaseFlush = nil
            return Array(released.prefix(MediaDecodeCommand.maximumReleasedFrames))
        }

        func forgetHelper() {
            attempt &+= 1
            id = 0
            isRequesting = false
            isFetching = false
            initialVideo = nil
            ahead = []
            hasEnded = false
            bufferedAudio.reset()
            _ = takeReleased()
        }

        func setState(_ state: MediaDecodeStreamState) {
            self.state = state
            if case let .failed(error) = state { readAhead?.fail(error) }
            stateHandler?(state)
        }
    }

    static let roomWanted = Notification.Name("org.telegram.MediaDecode.room-wanted")
    private static let bufferedInputBytes: Int64 = 64 * 1024
    private static let maximumPictures = 8
    private static let requestTimeout: TimeInterval = 30
    private let queue = DispatchQueue(label: "org.telegram.MediaDecode.client", qos: .userInteractive, autoreleaseFrequency: .workItem)
    private let inputQueue = DispatchQueue(label: "org.telegram.MediaDecode.inputs", qos: .userInitiated, attributes: .concurrent)
    private let hashQueue = DispatchQueue(label: "org.telegram.MediaDecode.poison-hashes", qos: .utility)
    private var active: Worker
    private var standby: Worker?
    private var policy = MediaDecodeFailurePolicy()
    private var entries: [UUID: Entry] = [:]
    private var pictures = 0
    private var waitingPictures: [Entry] = []
    private var fingerprintsBeingAttributed = Set<String>()
    private let admissions = MediaDecodeStreamBudget(maximum: MediaDecodeLimits.maximumStreams, reservedForAudio: MediaDecodeLimits.audioReservedStreams)
    private let metadataCache = MediaDecodeMetadataCache()
    private final class MetadataLookup {
        let cancellation = MediaDecodeOpenCancellation()
        var waiters: [UUID: (Result<MediaDecodeMetadata, MediaDecodeError>) -> Void] = [:]
    }
    private var metadataWaiters: [String: MetadataLookup] = [:]
    private var roomObserver: NSObjectProtocol?
    private var isMakingRoom = false
    private var roomsMade = 0
    var localInputTimeout = MediaDecodeLimits.timeout
    var pictureInputTimeout: TimeInterval = 5
    var releaseDelay: TimeInterval = 0.05
    private static let logLock = NSLock()
    private static var storedLog: ((String) -> Void)?
    public static var log: ((String) -> Void)? {
        get { logLock.withLock { storedLog } }
        set { logLock.withLock { storedLog = newValue } }
    }

    public init(poisonFile: URL? = nil, standby: (() -> IsolatedService)? = nil, service: @escaping () -> IsolatedService) {
        active = Worker(service)
        self.standby = standby.map(Worker.init)
        queue.async { [weak self] in self?.policy = MediaDecodeFailurePolicy(poisonFile: poisonFile) }
        roomObserver = NotificationCenter.default.addObserver(forName: Self.roomWanted, object: nil, queue: nil) { [weak self] _ in self?.queue.async { self?.makeRoom() } }
    }

    deinit { if let roomObserver { NotificationCenter.default.removeObserver(roomObserver) } }

    public func prewarm(completion: @escaping (Bool) -> Void = { _ in }) {
        queue.async { [self] in
            submit(.warmUp, to: active) { result in
                guard case .success = result else { return completion(false) }
                MediaDecodeFrames.prewarm()
                guard let standby = self.standby else { return completion(true) }
                self.submit(.warmUp, to: standby) { result in
                    if case .success = result { completion(true) } else { completion(false) }
                }
            }
        }
    }

    private func hold(_ worker: Worker) {
        guard worker.lease == nil else { return }
        worker.epoch &+= 1
        let epoch = worker.epoch
        worker.lease = worker.service().lease { [weak self, weak worker] in
            self?.queue.async { [weak self, weak worker] in if let worker { self?.lost(worker, epoch: epoch) } }
        }
        submit(.warmUp, to: worker) { [weak self] result in
            guard let self, worker.epoch == epoch, worker.lease != nil else { return }
            guard case .success = result else {
                if case .failure(.unavailable) = result { self.lost(worker, epoch: epoch, error: .unavailable) }
                return
            }
            worker.isReady = true
            if worker === self.active, let standby = self.standby { self.hold(standby) }
        }
    }

    private func submit(_ command: MediaDecodeCommand, file: FileHandle? = nil, priority: IsolatedRequestPriority = .user, to worker: Worker,
                        completion: @escaping (Result<IsolatedMessage, IsolatedServiceError>) -> Void) {
        hold(worker)
        let message = IsolatedMessage(command.data, attachments: IsolatedAttachments(files: file.map { [$0] } ?? []))
        worker.service().submit(command.kind.id, message: message, timeout: Self.requestTimeout, priority: priority) { result in
            self.queue.async { completion(result) }
        }
    }

    private func perform(_ command: MediaDecodeCommand, for entry: Entry, completion: @escaping (MediaDecodeReply, MediaDecodeSurface?) -> Void) {
        entry.attempt &+= 1
        entry.isRequesting = true
        let attempt = entry.attempt
        let worker = active
        submit(command, priority: entry.pictureSize != nil ? .background : .user, to: worker) { result in
            let epoch = worker.epoch
            guard self.entries[entry.token] === entry, entry.attempt == attempt else { return }
            switch result {
            case let .failure(error) where error.isBlame: entry.blame = error
            case .failure(.connectionLost): break
            case .failure(.unavailable): self.lost(worker, epoch: epoch, error: .unavailable)
            case let .failure(error):
                entry.isRequesting = false
                if error.isInvalidReply { entry.id = 0 }
                self.end(entry, MediaDecodeError(error))
            case let .success(message):
                entry.isRequesting = false
                guard let frames = MediaDecodeFrames(message) else { return self.end(entry, .invalidReply) }
                let reply = frames.reply
                if entry.isClosing { return self.closeRemote(entry) }
                if reply.status == .waiting, let need = reply.need { return self.supply(need, for: entry, completion: completion) }
                completion(reply, frames.surface)
            }
        }
    }

    private func supply(_ need: MediaDecodeNeed, for entry: Entry, completion: @escaping (MediaDecodeReply, MediaDecodeSurface?) -> Void) {
        let attempt = entry.attempt
        let resume: (Data?) -> Void = { [weak self, weak entry] data in
            guard let self, let entry, self.entries[entry.token] === entry, entry.attempt == attempt else { return }
            if entry.id == 0 {
                guard data != nil else { return self.end(entry, .interrupted) }
                entry.forgetHelper()
                entry.isRecovering = false
                if entry.operation != nil { self.proceed(entry) }
                return
            }
            self.perform(.supply(stream: entry.id, offset: need.offset, bytes: data.flatMap { $0.count <= need.count ? $0 : nil }), for: entry, completion: completion)
        }
        entry.downloading = entry.inputTimeout == nil && !entry.audio ? attempt : nil
        entry.input.read(need.offset, count: Int32(need.count)) { [queue] data in queue.async { resume(data) } }
        guard let timeout = entry.inputTimeout else { return }
        queue.asyncAfter(deadline: .now() + timeout) { [weak self, weak entry] in
            guard let self, let entry, self.entries[entry.token] === entry, entry.attempt == attempt else { return }
            if entry.pictureSize != nil { resume(nil) } else { self.end(entry, .interrupted) }
        }
    }

    private func lost(_ worker: Worker, epoch: UInt64, error: MediaDecodeError = .interrupted) {
        guard worker.epoch == epoch, worker.lease != nil else { return }
        worker.lease = nil
        worker.isReady = false
        guard worker === active else { return }
        MediaDecodeInputRecovery.cancelPendingReads(entries.values.map(\.input))
        if let ready = standby, ready.isReady { (active, standby) = (ready, worker) }
        var poisoned = 0
        var exhausted = 0
        let interrupted = Array(entries.values)
        for entry in interrupted {
            entry.forgetHelper()
            if let blame = entry.blame {
                poisoned += 1
                for key in [entry.key, entry.resourceKey] { key.map { attribute(blame, key: $0) } }
                end(entry, .poisoned)
            } else if entry.isClosing {
                remove(entry)
            } else if entry.failure == nil {
                if entry.info == nil {
                    end(entry, error)
                } else if entry.recovery.interrupted(at: PlatformClock.now) {
                    entry.isRecovering = true
                    entry.setState(.recovering)
                } else {
                    exhausted += 1
                    end(entry, .unavailable)
                }
            }
        }
        Self.log?("MediaDecodeService disconnected error=\(error) generation=\(epoch) streams=\(interrupted.count) poisoned=\(poisoned) recoveryBudgetExhausted=\(exhausted)")
        for entry in interrupted where entry.isRecovering { reopen(entry) }
        if active !== worker { hold(worker) }
    }

    private func attribute(_ error: IsolatedServiceError, key: String, file: MediaDecodeFile? = nil) {
        policy.record(key: key, isLate: error == .timeLimitExceeded)
        guard let file, fingerprintsBeingAttributed.insert(file.fingerprint).inserted else { return }
        hashQueue.async {
            let digest = file.digest
            self.queue.async {
                self.fingerprintsBeingAttributed.remove(file.fingerprint)
                if let digest { self.policy.record(fingerprint: file.fingerprint, digest: digest, isLate: error == .timeLimitExceeded) }
            }
        }
    }

    private func sendOpen(_ entry: Entry, completion: @escaping (MediaDecodeReply, MediaDecodeSurface?) -> Void) {
        entry.id = Int64.random(in: 1 ... Int64.max)
        perform(.open(stream: entry.id, size: entry.size, audio: entry.audio, hardware: entry.hardware, ignoreEditList: entry.ignoreEditList, editPixels: entry.editPixels), for: entry, completion: completion)
    }

    private func reopen(_ entry: Entry) {
        guard !policy.contains(entry.key) else { return end(entry, .poisoned) }
        sendOpen(entry) { reply, surface in
            guard reply.status == .opened else {
                entry.id = 0
                guard reply.status == .busy else { return self.end(entry, .rejected) }
                self.makeRoom()
                let attempt = entry.attempt
                return self.queue.asyncAfter(deadline: .now() + 0.1) {
                    if self.entries[entry.token] === entry, entry.isRecovering, entry.attempt == attempt { self.reopen(entry) }
                }
            }
            guard let previous = entry.info, let info = MediaDecodeInfo(values: reply.info),
                  info.width == previous.width, info.height == previous.height, info.sampleRate == previous.sampleRate, info.channels == previous.channels,
                  info.frameRate == previous.frameRate else { return self.end(entry, .rejected) }
            guard self.receiveFirst(reply, surface, for: entry, info: info) else { return self.end(entry, .invalidReply) }
            guard entry.resumeTime > .zero else { return self.resumed(entry) }
            self.perform(.seek(stream: entry.id, value: entry.resumeTime.value, timescale: entry.resumeTime.timescale, released: entry.takeReleased()), for: entry) { reply, _ in
                guard reply.status == .sought else { return self.end(entry, .rejected) }
                entry.initialVideo = nil
                entry.bufferedAudio.reset()
                self.resumed(entry)
            }
        }
    }

    private func makeRoom(takesStalled: Bool = true) {
        let resting = entries.values.filter(\.isResting).min(by: { $0.lastUse < $1.lastUse })
        guard !isMakingRoom, let entry = resting ?? entries.values.first(where: { takesStalled && $0.id != 0 && $0.downloading == $0.attempt }) else { return }
        isMakingRoom = true
        submit(.close(stream: entry.id), to: active) { _ in
            self.isMakingRoom = false
            self.roomsMade += 1
        }
        if resting != nil {
            entry.forgetHelper()
        } else {
            entry.id = 0
            entry.isRecovering = true
        }
    }

    private func resumed(_ entry: Entry) {
        entry.isRecovering = false
        entry.discardBefore = entry.resumeTime
        entry.setState(.ready)
        proceed(entry)
    }

    private func end(_ entry: Entry, _ error: MediaDecodeError) {
        guard entry.failure == nil else { return closeRemote(entry) }
        entry.failure = error
        entry.isRecovering = false
        entry.initialVideo = nil
        entry.ahead = []
        entry.isClosing = entry.isClosing || entry.info == nil
        let operation = entry.operation
        entry.finish()
        operation?.fail(error)
        entry.setState(.failed(error))
        closeRemote(entry)
    }

    fileprivate func close(_ token: UUID) {
        queue.async { [self] in if let entry = entries[token] { close(entry) } }
    }

    private func close(_ entry: Entry) {
        guard !entry.isClosing else { return }
        entry.isClosing = true
        entry.stateHandler = nil
        entry.initialVideo = nil
        entry.ahead = []
        entry.bufferedAudio.close()
        _ = entry.takeReleased()
        let operation = entry.operation
        entry.finish()
        operation?.fail(.closed)
        closeRemote(entry)
    }

    private func closeRemote(_ entry: Entry) {
        guard entries[entry.token] === entry, !entry.isRequesting else { return }
        guard entry.id != 0 else {
            if entry.isClosing { remove(entry) }
            return
        }
        let id = entry.id
        entry.id = 0
        perform(.close(stream: id), for: entry) { _, _ in }
    }

    private func remove(_ entry: Entry) {
        guard entries.removeValue(forKey: entry.token) != nil else { return }
        admissions.release(audio: entry.audio)
        guard entry.pictureSize != nil else { return }
        pictures -= 1
        startPictures()
    }

    fileprivate func setStateHandler(_ token: UUID, handler: @escaping (MediaDecodeStreamState) -> Void) {
        queue.async {
            guard let entry = self.entries[token], !entry.isClosing else { return handler(.failed(.closed)) }
            entry.stateHandler = handler
            handler(entry.state)
        }
    }

    private static func accepts(size: Int64, identity: String) -> Bool { MediaDecodeInput.accepts(size: size) && !identity.isEmpty && identity.utf8.count <= 8192 }
    private static func key(_ identity: String) -> String { MediaDecodeInput.digest(Data(("resource:" + identity).utf8)) }

    private func open(_ entry: Entry, replyQueue: DispatchQueue?, prefetchVideo: Bool, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) -> Bool {
        guard !policy.contains(entry.key) else {
            admissions.release(audio: entry.audio)
            completion(.failure(.poisoned))
            return false
        }
        entries[entry.token] = entry
        entry.operation = .open { result in
            completion(result.map { info in
                let stream = MediaDecodeStream(client: self, token: entry.token, info: info, replyQueue: replyQueue, audioBuffer: entry.audio ? entry.bufferedAudio : nil, prefetchVideo: prefetchVideo)
                entry.readAhead = stream.readAhead
                stream.readAhead?.start()
                return stream
            })
        }
        start(entry)
        return true
    }

    private func start(_ entry: Entry) {
        sendOpen(entry) { reply, surface in
            guard reply.status == .opened else {
                entry.id = 0
                if reply.status == .busy { self.makeRoom() }
                return self.end(entry, reply.status == .busy ? .busy : reply.status == .missingTrack ? .missingTrack : .rejected)
            }
            guard let info = MediaDecodeInfo(values: reply.info), (info.channels > 0) == entry.audio else { return self.end(entry, .rejected) }
            guard self.receiveFirst(reply, surface, for: entry, info: info) else { return self.end(entry, .invalidReply) }
            entry.info = info
            entry.bufferedAudio.enableCachedReads()
            guard case let .open(opened)? = entry.operation else { return }
            entry.finish()
            opened(.success(info))
            self.fetchAhead(entry)
        }
    }

    public func open(input: MediaDecodeInputSource, size: Int64, identity: String, audio: Bool, hardware: Bool = true, ignoreEditList: Bool = false, editPixels: Int32 = 0, prefetchVideo: Bool = false, replyQueue: DispatchQueue? = nil, cancellation: MediaDecodeOpenCancellation? = nil, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
        let deliver: (Result<MediaDecodeStream, MediaDecodeError>) -> Void = { result in
            let answer = cancellation?.isCancelled == true ? .failure(.closed) : result
            if let replyQueue { replyQueue.async { completion(answer) } } else { completion(answer) }
        }
        guard cancellation?.isCancelled != true, Self.accepts(size: size, identity: identity) else { return queue.async { deliver(.failure(.rejected)) } }
        guard admissions.reserve(audio: audio) else { return queue.async { deliver(.failure(.busy)) } }
        queue.async {
            let entry = Entry(key: Self.key(identity), input: input, size: size, audio: audio, hardware: hardware, ignoreEditList: ignoreEditList, editPixels: editPixels)
            entry.inputTimeout = cancellation == nil ? nil : self.localInputTimeout
            guard self.open(entry, replyQueue: replyQueue, prefetchVideo: prefetchVideo && !audio, completion: deliver) else { return }
            cancellation?.register { [weak self, weak entry] in
                guard let self else { return }
                self.queue.async { if let entry { self.close(entry) } }
            }
        }
    }

    private func video(_ values: [Int64], _ surface: MediaDecodeSurface?, for entry: Entry) -> MediaDecodeVideoFrame? {
        guard !entry.audio, values.count == MediaDecodeReply.frameWords, let surface,
              MediaDecodeLimits.acceptsTime(value: values[0], timescale: values[2]), values[1] >= 0, MediaDecodeLimits.acceptsTime(value: values[1], timescale: values[2]),
              values[3] > 0, values[3] < Int64.max, (0 ... 3).contains(values[4]), (0 ... 3).contains(values[5]), (0 ... 4).contains(values[6]),
              (0 ... 1).contains(values[7]), (0 ... 1).contains(values[8]),
              let pixels = MediaDecodeFrames.pixels(surface, color: MediaPlaneBuffer.Color(matrix: values[4], primaries: values[5], transfer: values[6]), chromaLeft: values[8] == 1,
                                                    lease: MediaDecodeFrameLease(client: self, token: entry.token, id: entry.id, frame: values[3])) else { return nil }
        return MediaDecodeVideoFrame(pixels: pixels, pts: MediaTime(value: values[0], timescale: Int32(values[2])), duration: MediaTime(value: values[1], timescale: Int32(values[2])))
    }

    private func audio(_ reply: MediaDecodeReply, info: MediaDecodeInfo) -> Batch? {
        guard info.channels > 0, reply.values.count == 2, reply.values[0] > 0, reply.values[0] <= MediaDecodeAudioBatch.maximumCount, (0 ... 1).contains(reply.values[1]),
              let frames = MediaDecodeAudioBatch.decode(reply.bytes, count: Int(reply.values[0]), sampleRate: info.sampleRate, channels: info.channels) else { return nil }
        return .audio(frames, ended: reply.values[1] == 1)
    }

    private func receiveFirst(_ reply: MediaDecodeReply, _ surface: MediaDecodeSurface?, for entry: Entry, info: MediaDecodeInfo) -> Bool {
        guard !reply.values.isEmpty else { return true }
        if entry.audio {
            guard case let .audio(frames, ended)? = audio(reply, info: info) else { return false }
            buffer(frames, ended: ended, for: entry)
            return true
        }
        entry.initialVideo = video(reply.values, surface, for: entry)
        return entry.initialVideo != nil
    }

    private func buffer(_ frames: [MediaDecodeAudioFrame], ended: Bool, for entry: Entry) {
        entry.bufferedAudio.append(frames)
        guard ended else { return }
        entry.bufferedAudio.markEnded()
        entry.hasEnded = true
    }

    private func begin(_ operation: Operation, _ token: UUID) {
        guard let entry = entries[token], !entry.isClosing else { return operation.fail(.closed) }
        if let failure = entry.failure { return operation.fail(failure) }
        guard entry.operation == nil else { return operation.fail(.busy) }
        entry.operation = operation
        proceed(entry)
    }

    fileprivate func read(_ token: UUID, completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) {
        queue.async { self.begin(.read(completion), token) }
    }

    fileprivate func seek(_ token: UUID, to time: MediaTime, completion: @escaping (Bool) -> Void) {
        queue.async {
            guard time.isNumeric, time.timescale > 0, time.value >= 0 else { return completion(false) }
            self.begin(.seek(time, completion), token)
        }
    }

    private func proceed(_ entry: Entry) {
        guard !entry.isRecovering, entry.failure == nil else { return }
        guard entry.id != 0 else {
            guard entry.info != nil else { return start(entry) }
            entry.isRecovering = true
            return reopen(entry)
        }
        switch entry.operation {
        case let .read(completion): proceed(entry, reading: completion)
        case let .seek(time, completion) where !entry.isFetching:
            entry.ahead = []
            perform(.seek(stream: entry.id, value: time.value, timescale: time.timescale, released: entry.takeReleased()), for: entry) { reply, _ in
                entry.finish()
                guard reply.status == .sought else { return completion(false) }
                entry.initialVideo = nil
                entry.hasEnded = false
                entry.resumeTime = time
                entry.discardBefore = time
                entry.bufferedAudio.reset()
                completion(true)
            }
        default: return
        }
    }

    private func proceed(_ entry: Entry, reading completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) {
        func finish(_ result: Result<MediaDecodeOutput?, MediaDecodeError>) {
            entry.finish()
            completion(result)
            fetchAhead(entry)
        }
        while true {
            if let frame = entry.initialVideo {
                entry.initialVideo = nil
                if let output = accept(frame, for: entry) { return finish(.success(output)) }
            } else if let frame = entry.bufferedAudio.take() {
                if let output = accept(frame, for: entry) { return finish(.success(output)) }
            } else if entry.ahead.isEmpty {
                if !entry.isFetching { fetch(entry) }
                return
            } else {
                switch entry.ahead.removeFirst() {
                case let .failure(error): return finish(.failure(error))
                case .success(nil): return finish(.success(nil))
                case let .success(.video(frame)?): entry.initialVideo = frame
                case let .success(.audio(frames, ended)?): buffer(frames, ended: ended, for: entry)
                }
            }
        }
    }

    private func fetchAhead(_ entry: Entry) {
        guard entry.readsAhead, !entry.hasEnded, !entry.isClosing, !entry.isRecovering, entry.failure == nil, entry.operation == nil, !entry.isFetching, entry.ahead.isEmpty else { return }
        fetch(entry)
    }

    private func fetch(_ entry: Entry) {
        entry.isFetching = true
        entry.roomsMade = roomsMade
        perform(.read(stream: entry.id, released: entry.takeReleased()), for: entry) { self.fetched($0, $1, for: entry) }
    }

    private func fetched(_ reply: MediaDecodeReply, _ surface: MediaDecodeSurface?, for entry: Entry) {
        entry.isFetching = false
        let result: Result<Batch?, MediaDecodeError>
        switch reply.status {
        case .frame:
            guard let frame = video(reply.values, surface, for: entry) else { return end(entry, .invalidReply) }
            result = .success(.video(frame))
        case .audio:
            guard entry.audio, let info = entry.info, let batch = audio(reply, info: info) else { return end(entry, .invalidReply) }
            result = .success(batch)
        case .ended: result = .success(nil)
        case .busy:
            if reply.needsRoom, entry.operation != nil, entry.roomsMade == roomsMade { makeRoom(takesStalled: entry.editPixels > 0) }
            result = .failure(.busy)
        case .rejected: result = .failure(.rejected)
        case .unknownStream:
            entry.id = 0
            return end(entry, .interrupted)
        default: return end(entry, .invalidReply)
        }
        if case .success(.some) = result {} else { entry.hasEnded = reply.status != .busy }
        if let need = reply.need {
            entry.isFetching = true
            supply(need, for: entry) { self.fetched($0, $1, for: entry) }
        }
        if reply.status != .busy || entry.operation != nil { entry.ahead.append(result) }
        proceed(entry)
    }

    private func accept(_ frame: MediaDecodeVideoFrame, for entry: Entry) -> MediaDecodeOutput? {
        let end = frame.pts + frame.duration
        if entry.discardBefore > .zero, end <= entry.discardBefore { return nil }
        entry.longestPicture = max(entry.longestPicture, min(5, frame.duration.seconds))
        advance(entry, to: end)
        return .video(frame)
    }

    private func accept(_ frame: MediaDecodeAudioFrame, for entry: Entry) -> MediaDecodeOutput? {
        let start = entry.discardBefore
        var frame = frame
        if start > .zero {
            guard frame.pts + frame.duration > start else { return nil }
            if frame.pts < start {
                let trim = max(0, Int((start - frame.pts).roundedUp(timescale: Int32(frame.sampleRate))))
                guard trim < frame.sampleCount else { return nil }
                let count = frame.sampleCount - trim
                frame = MediaDecodeAudioFrame(data: Data(frame.data.dropFirst(trim * frame.channels * 2)), sampleCount: count, sampleRate: frame.sampleRate, channels: frame.channels,
                                              pts: frame.pts + MediaTime(value: Int64(trim), timescale: Int32(frame.sampleRate)),
                                              duration: MediaTime(value: Int64(count), timescale: Int32(frame.sampleRate)))
            }
        }
        advance(entry, to: frame.pts + frame.duration)
        entry.bufferedAudio.enableCachedReads()
        return .audio(frame)
    }

    private func advance(_ entry: Entry, to end: MediaTime) {
        entry.recovery.progressed(from: entry.resumeTime, to: end)
        entry.resumeTime = end
        entry.discardBefore = .zero
    }

    fileprivate func releaseFrame(_ token: UUID, id: Int64, frame: Int64) {
        queue.async { [self] in
            guard let entry = entries[token], entry.id == id, !entry.isClosing else { return }
            if entry.released.count == MediaDecodeCommand.maximumReleasedFrames { sendReleased(entry) }
            entry.released.append(frame)
            entry.releaseStamp &+= 1
            if entry.releaseFlush == nil { scheduleRelease(entry) }
        }
    }

    private func scheduleRelease(_ entry: Entry) {
        let stamp = entry.releaseStamp
        let item = DispatchWorkItem { [weak self, weak entry] in
            guard let self, let entry else { return }
            entry.releaseFlush = nil
            guard entry.id != 0, !entry.released.isEmpty else { return }
            if entry.releaseStamp == stamp { self.sendReleased(entry) } else { self.scheduleRelease(entry) }
        }
        entry.releaseFlush = item
        queue.asyncAfter(deadline: .now() + releaseDelay, execute: item)
    }

    private func sendReleased(_ entry: Entry) {
        submit(.release(stream: entry.id, frames: entry.takeReleased()), to: active) { _ in }
    }

    private func probe(_ command: MediaDecodeCommand, path: String, cancellation: MediaDecodeOpenCancellation? = nil, completion: @escaping (Result<MediaDecodeReply, MediaDecodeError>) -> Void) {
        guard admissions.reserve() else { return queue.async { completion(.failure(.busy)) } }
        var answered = false
        let finish: (Result<MediaDecodeReply, MediaDecodeError>) -> Void = { result in
            guard !answered else { return }
            answered = true
            cancellation?.register(nil)
            self.admissions.release()
            completion(result)
        }
        cancellation?.register { self.queue.async { finish(.failure(.interrupted)) } }
        inputQueue.async {
            guard cancellation?.isCancelled != true else { return }
            let file: MediaDecodeFile
            do throws(MediaDecodeError) { file = try MediaDecodeFile(path: path) } catch { return self.queue.async { finish(.failure(error)) } }
            self.queue.async {
                guard cancellation?.isCancelled != true else { return }
                guard !self.policy.contains(file.key) else { return finish(.failure(.poisoned)) }
                guard !self.fingerprintsBeingAttributed.contains(file.fingerprint) else { return finish(.failure(.busy)) }
                guard self.policy.contains(fingerprint: file.fingerprint) else { return self.probe(command, file: file, cancellation: cancellation, completion: finish) }
                self.hashQueue.async {
                    let digest = file.digest
                    self.queue.async {
                        guard cancellation?.isCancelled != true else { return }
                        guard let digest else { return finish(.failure(.interrupted)) }
                        guard !self.policy.contains(fingerprint: file.fingerprint, digest: digest) else { return finish(.failure(.poisoned)) }
                        self.probe(command, file: file, cancellation: cancellation, completion: finish)
                    }
                }
            }
        }
    }

#if os(Linux) || os(Android) || os(Windows)
    private struct FileProbe {
        let stream = Int64.random(in: 1 ... Int64.max)
        let deadline = PlatformClock.now + MediaDecodeClient.requestTimeout
        let file: MediaDecodeFile
        let kind: MediaDecodeCommand.Kind
        let worker: Worker
        let epoch: UInt64
        let service: IsolatedService
        let cancellation: MediaDecodeOpenCancellation?
        let finish: (Result<MediaDecodeReply, MediaDecodeError>) -> Void

        var connected: Bool { worker.epoch == epoch && worker.lease != nil }

        func abort(_ error: MediaDecodeError) {
            if connected {
                let close = MediaDecodeCommand.close(stream: stream)
                service.submit(close.kind.id, payload: close.data, timeout: MediaDecodeLimits.timeout, priority: .user) { _ in }
            }
            finish(.failure(error))
        }
    }

    private func probe(_ command: MediaDecodeCommand, file: MediaDecodeFile, cancellation: MediaDecodeOpenCancellation?, completion: @escaping (Result<MediaDecodeReply, MediaDecodeError>) -> Void) {
        hold(active)
        let probe = FileProbe(file: file, kind: command.kind, worker: active, epoch: active.epoch, service: active.service(), cancellation: cancellation, finish: completion)
        send(.probe(stream: probe.stream, size: file.size, command), for: probe)
    }

    private func send(_ command: MediaDecodePortableCommand, for probe: FileProbe) {
        guard probe.connected else { return probe.finish(.failure(.interrupted)) }
        guard probe.cancellation?.isCancelled != true else { return probe.abort(.interrupted) }
        let remaining = probe.deadline - PlatformClock.now
        guard remaining > 0 else { return probe.abort(.interrupted) }
        let kind = command.kind
        probe.service.submit(kind.id, payload: command.data, timeout: remaining, priority: .background) { result in
            self.queue.async {
                switch result {
                case let .failure(error):
                    switch error {
                    case .crashed, .timeLimitExceeded: self.attribute(error, key: probe.file.key, file: probe.file)
                    case .cancelled, .deadlineExceeded: return probe.abort(.interrupted)
                    case .overloaded, .invalidRequest, .unsupportedOperation, .rejected:
                        if kind == .supply { return probe.abort(MediaDecodeError(error)) }
                    case .connectionLost, .unavailable, .protocolViolation, .invalidReply: break
                    }
                    probe.finish(.failure(MediaDecodeError(error)))
                case let .success(data):
                    let message = IsolatedMessage(data)
                    guard let frames = MediaDecodeFrames(message), frames.surface == nil, frames.answers(kind, surfaces: 0) else { return probe.abort(.invalidReply) }
                    let reply = frames.reply
                    switch reply.status {
                    case .facts, .artwork where reply.answers(probe.kind, surfaces: 0): probe.finish(.success(reply))
                    case .rejected: probe.finish(.failure(.rejected))
                    case .busy: probe.finish(.failure(.busy))
                    case .unknownStream: probe.finish(.failure(.interrupted))
                    case .waiting:
                        guard probe.cancellation?.isCancelled != true else { return probe.abort(.interrupted) }
                        guard let need = reply.need, need.fits(probe.file.size) else { return probe.abort(.invalidReply) }
                        self.supply(need, for: probe)
                    default: probe.abort(.invalidReply)
                    }
                }
            }
        }
    }

    private func supply(_ need: MediaDecodeNeed, for probe: FileProbe) {
        probe.cancellation?.register { self.queue.async { probe.abort(.interrupted) } }
        inputQueue.async {
            guard probe.cancellation?.isCancelled != true else { return }
            let bytes = probe.file.readChunk(at: need.offset, count: need.count, allowEmpty: false)
            self.queue.async {
                guard probe.cancellation?.isCancelled != true else { return }
                probe.cancellation?.register { self.queue.async { probe.finish(.failure(.interrupted)) } }
                guard let bytes else { return probe.abort(.interrupted) }
                self.send(.session(.supply(stream: probe.stream, offset: need.offset, bytes: bytes)), for: probe)
            }
        }
    }
#else
    private func probe(_ command: MediaDecodeCommand, file: MediaDecodeFile, cancellation _: MediaDecodeOpenCancellation?, completion: @escaping (Result<MediaDecodeReply, MediaDecodeError>) -> Void) {
        submit(command, file: file.handle, priority: .background, to: active) { result in
            switch result {
            case let .success(message):
                guard let reply = MediaDecodeFrames(message)?.reply else { return completion(.failure(.invalidReply)) }
                completion(reply.status == .facts || reply.status == .artwork ? .success(reply) : .failure(.rejected))
            case let .failure(error):
                if error.isBlame { self.attribute(error, key: file.key, file: file) }
                completion(.failure(MediaDecodeError(error)))
            }
        }
    }
#endif

    public func timing(path: String, fragment: Bool = false, cancellation: MediaDecodeOpenCancellation? = nil, completion: @escaping (Result<MediaDecodeTiming, MediaDecodeError>) -> Void) {
        probe(.timing(fragment: fragment), path: path, cancellation: cancellation) { result in
            completion(result.flatMap { reply in
                guard reply.title == nil, reply.performer == nil else { return .failure(.invalidReply) }
                return MediaDecodeTiming(values: reply.values).map { .success($0) } ?? .failure(.invalidReply)
            })
        }
    }

    public func artwork(path: String, completion: @escaping (Result<Data, MediaDecodeError>) -> Void) {
        probe(.artwork, path: path) { result in completion(result.map { Data($0.bytes) }) }
    }

    public func metadata(path: String, cancellation: MediaDecodeOpenCancellation? = nil, completion: @escaping (Result<MediaDecodeMetadata, MediaDecodeError>) -> Void) {
        guard !path.utf8.contains(0) else { return completion(.failure(.rejected)) }
        let fileExtension = URL(fileURLWithPath: path).pathExtension.lowercased()
        guard fileExtension.utf8.count <= 16 else { return completion(.failure(.rejected)) }
        queue.async {
            guard cancellation?.isCancelled != true else { return }
            let cached = self.metadataCache.lookup(path)
            if let value = cached.value { return completion(.success(value)) }
            let waiting = "\(cached.key ?? UUID().uuidString)|\(fileExtension)"
            let lookup = self.metadataWaiters[waiting] ?? MetadataLookup(), id = UUID()
            lookup.waiters[id] = { result in
                cancellation?.register(nil)
                if cancellation?.isCancelled != true { completion(result) }
            }
            cancellation?.register {
                self.queue.async {
                    guard self.metadataWaiters[waiting] === lookup else { return }
                    lookup.waiters.removeValue(forKey: id)
                    if lookup.waiters.isEmpty {
                        self.metadataWaiters.removeValue(forKey: waiting)
                        lookup.cancellation.cancel()
                    }
                }
            }
            guard self.metadataWaiters[waiting] == nil else { return }
            self.metadataWaiters[waiting] = lookup
            self.probe(.metadata(fileExtension: fileExtension), path: path, cancellation: lookup.cancellation) { result in
                guard self.metadataWaiters[waiting] === lookup else { return }
                self.metadataWaiters.removeValue(forKey: waiting)
                let metadata = result.flatMap { reply in
                    MediaDecodeMetadata(values: reply.values, title: reply.title, performer: reply.performer).map { .success($0) } ?? .failure(MediaDecodeError.invalidReply)
                }
                if let key = cached.key, case let .success(value) = metadata { self.metadataCache.store(value, key: key) }
                for waiter in lookup.waiters.values { waiter(metadata) }
            }
        }
    }

    @discardableResult
    public func firstFrame(input: MediaDecodeInputSource, size: Int64, identity: String, resourceIdentity: String? = nil, maximumSize: CGSize, completion: @escaping (Result<MediaDecodeFirstFrame, MediaDecodeError>) -> Void) -> MediaDecodeRequest {
        let request = MediaDecodeRequest()
        let deliver: (Result<MediaDecodeFirstFrame, MediaDecodeError>) -> Void = { result in
            request.register(nil)
            if !request.isCancelled { completion(result) }
        }
        func refuse(_ error: MediaDecodeError) -> MediaDecodeRequest {
            queue.async { deliver(.failure(error)) }
            return request
        }
        let sides = CGFloat(1) ... CGFloat(MediaDecodeLimits.maximumPictureSide)
        guard sides.contains(maximumSize.width), sides.contains(maximumSize.height), Self.accepts(size: size, identity: identity),
              resourceIdentity.map({ !$0.isEmpty && $0.utf8.count <= 8192 }) ?? true else { return refuse(.rejected) }
        guard admissions.reserve() else { return refuse(.busy) }
        queue.async {
            let entry = Entry(key: Self.key(identity), input: input, size: size, audio: false, hardware: false, ignoreEditList: false)
            entry.resourceKey = resourceIdentity.map(Self.key)
            entry.inputTimeout = self.pictureInputTimeout
            entry.operation = .picture(deliver)
            entry.pictureSize = maximumSize
            self.waitingPictures.append(entry)
            request.register {
                self.queue.async {
                    if let index = self.waitingPictures.firstIndex(where: { $0 === entry }) {
                        self.waitingPictures.remove(at: index)
                        self.admissions.release()
                    } else if self.entries[entry.token] === entry {
                        self.close(entry)
                    }
                }
            }
            self.startPictures()
        }
        return request
    }

    private func startPictures() {
        while pictures < Self.maximumPictures, !waitingPictures.isEmpty {
            let entry = waitingPictures.removeFirst()
            guard case let .picture(completion)? = entry.operation, let maximumSize = entry.pictureSize else { continue }
            let keys = [entry.key] + (entry.resourceKey.map { [$0] } ?? [])
            guard !policy.refuses(keys) else {
                admissions.release()
                completion(.failure(.poisoned))
                continue
            }
            pictures += 1
            entries[entry.token] = entry
            entry.id = Int64.random(in: 1 ... Int64.max)
            perform(.firstFrame(stream: entry.id, size: entry.size, width: Int32(maximumSize.width), height: Int32(maximumSize.height)), for: entry) { reply, surface in
                entry.id = 0
                guard reply.status == .picture else { return self.end(entry, reply.status == .busy ? .busy : .rejected) }
                guard let buffer = Self.picture(reply.values, surface, maximumSize: maximumSize) else { return self.end(entry, .invalidReply) }
                entry.finish()
                entry.isClosing = true
                completion(.success(buffer))
                self.closeRemote(entry)
            }
        }
    }

    private static func picture(_ values: [Int64], _ surface: MediaDecodeSurface?, maximumSize: CGSize) -> MediaDecodeFirstFrame? {
        guard let surface, values.count == 3,
              let sourceSize = MediaDecodeFirstFrame.validatedSourceSize(CGSize(width: MediaDecodeWire.double(values[1]), height: MediaDecodeWire.double(values[2]))),
              let image = MediaDecodeFrames.still(surface, colorSpace: values[0], maximumSize: maximumSize) else { return nil }
        return MediaDecodeFirstFrame(image: image, sourceSize: sourceSize)
    }
}

private extension IsolatedServiceError {
    var isBlame: Bool { self == .crashed || self == .timeLimitExceeded }

    var isInvalidReply: Bool {
        if case .protocolViolation = self { return true }
        return self == .invalidReply
    }
}

private extension MediaDecodeError {
    init(_ error: IsolatedServiceError) {
        switch error {
        case .crashed, .timeLimitExceeded: self = .poisoned
        case .connectionLost, .cancelled, .deadlineExceeded: self = .interrupted
        case .unavailable: self = .unavailable
        case .overloaded, .rejected(.resourceLimit): self = .busy
        case .invalidReply, .protocolViolation: self = .invalidReply
        case .unsupportedOperation, .invalidRequest, .rejected: self = .rejected
        }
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

    mutating func progressed(from previous: MediaTime, to next: MediaTime) {
        guard next.isNumeric, previous.isNumeric, next > previous else { return }
        deadline = nil
        attempts = 0
    }
}

private final class MediaDecodeFrameLease {
    let client: MediaDecodeClient
    let token: UUID
    let id: Int64
    let frame: Int64

    init(client: MediaDecodeClient, token: UUID, id: Int64, frame: Int64) {
        self.client = client; self.token = token; self.id = id; self.frame = frame
    }

    deinit { client.releaseFrame(token, id: id, frame: frame) }
}
