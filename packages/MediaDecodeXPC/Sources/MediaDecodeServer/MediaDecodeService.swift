import Foundation
import CoreVideo
import CoreMedia
import IOSurface
import Security
import Darwin
import MediaDecodeXPC
import MediaDecodeFFmpeg
import MediaDecodeTransport
import BoundedMemory

private final class WeakCallbackContext<Value: AnyObject> {
    weak var value: Value?

    init(_ value: Value) { self.value = value }
}

public final class MediaDecodeService: NSObject, NSXPCListenerDelegate {
    public static func run() -> Never {
        guard MDCrashInstall() else { exit(EXIT_FAILURE) }
        MediaDecodeWatchdog.shared.start()
        let service = MediaDecodeService()
        let listener = NSXPCListener.service()
        listener.delegate = service
        withExtendedLifetime(service) { listener.resume() }
        exit(EXIT_FAILURE)
    }

    private let lock = NSLock()
    private var connections: [ObjectIdentifier: NSXPCConnection] = [:]

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard MDCrashInstall() else { return false }
        lock.lock()
        guard connections.count < 4 else { lock.unlock(); return false }
        let key = ObjectIdentifier(connection)
        connections[key] = connection
        lock.unlock()
        let session = MediaDecodeSession(sandboxed: MediaDecodeSandbox.isSandboxed)
        connection.exportedInterface = MediaDecodeLimits.interface()
        connection.exportedObject = session
        connection.invalidationHandler = { [weak self, weak session] in
            session?.invalidate()
            guard let self else { return }
            self.lock.lock(); self.connections.removeValue(forKey: key); self.lock.unlock()
        }
        connection.interruptionHandler = { [weak session] in session?.invalidate() }
        connection.resume()
        return true
    }
}

private final class MediaDecodeInputReader {
    let input: MediaDecodeInputXPC
    let marker: MediaDecodeLimits.Marker
    var willRead: (() -> Void)?
    var reserveThumbnailMemory: ((Int64) -> Bool)?
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled || marker.cancelled }
    private let lock = NSLock()
    private let size: Int64
    private var completeData: Data?
    var isBuffered: Bool { lock.lock(); defer { lock.unlock() }; return !cancelled && completeData != nil }
    private var cancelled = false
    private var cancelPending: (() -> Void)?

    static let contexts = CallbackContexts<WeakCallbackContext<MediaDecodeInputReader>>()
    private(set) var contextToken: UInt = 0

    init(input: MediaDecodeInputXPC, marker: MediaDecodeLimits.Marker, size: Int64 = 0) {
        self.input = input; self.marker = marker; self.size = size
        contextToken = Self.contexts.register(WeakCallbackContext(self))
    }

    deinit {
        Self.contexts.remove(contextToken)
    }

    static func reader(_ token: UInt) -> MediaDecodeInputReader? {
        contexts.value(token)?.value
    }

    func read(offset: Int64, sink: OpaquePointer, count: Int32) -> Int32 {
        guard offset >= 0, count > 0, count <= 512 * 1024 else { return -1 }
        self.lock.lock()
        let cancelled = self.cancelled
        let cached = completeData
        self.lock.unlock()
        guard !cancelled, !isCancelled else { return -1 }
        if let cached {
            guard offset < cached.count else { return 0 }
            let length = min(Int(count), cached.count - Int(offset))
            return MDInputSinkWrite(sink, cached as CFData, offset, Int32(length))
        }
        let semaphore = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var response: Data?
        var completed = false
        self.lock.lock()
        guard !self.cancelled else { self.lock.unlock(); return -1 }
        cancelPending = {
            lock.lock(); defer { lock.unlock() }
            guard !completed else { return }
            completed = true
            semaphore.signal()
        }
        self.lock.unlock()
        MediaDecodeWatchdog.shared.suspend(marker: marker)
        defer { MediaDecodeWatchdog.shared.resume(marker: marker) }
        willRead?()
        input.read(offset, count: count) { data in
            lock.lock(); defer { lock.unlock() }
            guard !completed else { return }
            completed = true
            if let data, data.count <= Int(count) { response = data }
            semaphore.signal()
        }
        if reserveThumbnailMemory != nil {
            let deadline = DispatchTime.now() + 5
            while semaphore.wait(timeout: .now() + 0.01) != .success {
                if isCancelled || DispatchTime.now() >= deadline { cancel(); break }
            }
        } else {
            semaphore.wait()
        }
        self.lock.lock(); cancelPending = nil; self.lock.unlock()
        lock.lock(); defer { lock.unlock() }
        guard let response else { return -1 }
        if offset == 0, size > 0, size <= 65536, response.count == size {
            self.lock.lock(); completeData = response; self.lock.unlock()
        }
        return MDInputSinkWrite(sink, response as CFData, 0, Int32(response.count))
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let pending = cancelPending
        cancelPending = nil
        lock.unlock()
        pending?()
    }
}

private final class MediaDecodeSession: NSObject, MediaDecodeServiceXPC {
    private final class Entry {
        let reservation = UUID()
        let lane = MediaDecodeExecutionLane()
        let board: IOSurface
        let slot: Int32
        let ring: IOSurface?
        let budget: MediaDecodeSurfaceBudget
        var decoder: OpaquePointer?
        var openFailure: Int64 = 0
        var workingMaterialized = false
        var assetReader: MediaDecodeAssetReader?
        lazy var readAhead = MediaDecodeReadAhead<MDDecodedFrame>(read: { [weak self] in
            var frame = MDDecodedFrame()
            let status = self?.decoder.map { MDDecoderRead($0, &frame) } ?? -1
            return (status, frame)
        }, release: { frame in
            var frame = frame
            MDDecodedFrameRelease(&frame)
        })
        var pendingVideo: MDDecodedFrame?
        var info: MDMediaInfo { decoder.map(MDDecoderGetInfo) ?? assetReader?.info ?? MDMediaInfo() }
        func readFrame(_ frame: inout MDDecodedFrame) -> Int32 {
            if let pendingVideo {
                frame = pendingVideo
                self.pendingVideo = nil
                return Int32(MDDecodeFrame)
            }
            if decoder != nil {
                let next = readAhead.take()
                frame = next.1
                return next.0
            }
            return assetReader?.read(&frame) ?? -1
        }
        func deferVideo(_ frame: inout MDDecodedFrame) {
            pendingVideo = frame
            frame = MDDecodedFrame()
        }

        func resetVideo() {
            if var frame = pendingVideo { MDDecodedFrameRelease(&frame) }
            pendingVideo = nil
            readAhead.reset()
        }

        private let inputLock = NSLock()
        private var inputCancelled = false
        private var inputValue: MediaDecodeInputReader?
        var input: MediaDecodeInputReader? {
            get { inputLock.lock(); defer { inputLock.unlock() }; return inputValue }
            set {
                inputLock.lock()
                inputValue = newValue
                let cancelled = inputCancelled
                inputLock.unlock()
                if cancelled { newValue?.cancel() }
            }
        }

        func cancelInput() {
            inputLock.lock()
            inputCancelled = true
            let input = inputValue
            inputLock.unlock()
            input?.cancel()
        }
        var frames: [Int64: CVPixelBuffer] = [:]
        var nextFrame: Int64 = 1
        var released = false
        var closing = false
        var audioStarted = false
        var preparedAudio: (data: Data, count: Int, ended: Bool)?
        var pendingAudio: MediaDecodeAudioRecord?
        var audioEnd: Int32?

        static let contexts = CallbackContexts<WeakCallbackContext<Entry>>()
        private(set) var contextToken: UInt = 0

        init(board: IOSurface, slot: Int32, ring: IOSurface?, budget: MediaDecodeSurfaceBudget) {
            self.board = board; self.slot = slot; self.ring = ring; self.budget = budget
            contextToken = Self.contexts.register(WeakCallbackContext(self))
        }

        deinit {
            Self.contexts.remove(contextToken)
        }

        static func entry(_ token: UInt) -> Entry? {
            contexts.value(token)?.value
        }

        var marker: MediaDecodeLimits.Marker { MediaDecodeLimits.marker(board, slot: slot)! }
    }

    private static let audioBudget = MediaDecodeSurfaceBudget(maximumBytes: 128 * 1024 * 1024, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes)
    private static let surfaceBudget = MediaDecodeSurfaceBudget(maximumBytes: 432 * 1024 * 1024, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes, maximumResidentBytes: 448 * 1024 * 1024, residentBytes: { Int(clamping: MDDecoderResidentBytes()) })
    private static let streamBudget = MediaDecodeStreamBudget(maximum: MediaDecodeLimits.maximumStreams, reservedForAudio: MediaDecodeLimits.audioReservedStreams)
    private static let thumbnailAdmission = MediaDecodeWorkAdmission(queue: DispatchQueue(label: "org.telegram.MediaDecode.thumbnails", qos: .userInitiated, attributes: .concurrent, autoreleaseFrequency: .workItem), maximumPending: 8)
    private static let firstFrameAdmission = MediaDecodeWorkAdmission(queue: DispatchQueue(label: "org.telegram.MediaDecode.first-frame", qos: .userInitiated, attributes: .concurrent, autoreleaseFrequency: .workItem), maximumPending: 64, maximumConcurrent: 8, didFinish: { if surfaceBudget.reservedBytes == 0 { MDDecoderReclaimMemory() } })
    private let lock = NSLock()
    private let sandboxed: Bool
    private var activity: MediaDecodeServiceActivity? = MediaDecodeServiceActivity()
    private var invalidated = false
    private var entries: [Int64: Entry] = [:]
    private var thumbnailInputs: [UUID: MediaDecodeInputReader] = [:]

    init(sandboxed: Bool) { self.sandboxed = sandboxed }

    private func entry(_ id: Int64) -> Entry? {
        lock.lock(); defer { lock.unlock() }
        guard !invalidated, let entry = entries[id], !entry.closing else { return nil }
        return entry
    }

    private func remove(_ id: Int64) {
        lock.lock(); entries.removeValue(forKey: id); lock.unlock()
    }

    func invalidate() {
        lock.lock()
        invalidated = true
        let activity = self.activity
        self.activity = nil
        let discarded = Array(entries.values)
        entries.removeAll()
        let inputs = Array(thumbnailInputs.values)
        thumbnailInputs.removeAll()
        lock.unlock()
        for input in inputs { input.cancel() }
        for entry in discarded {
            entry.cancelInput()
            entry.lane.cleanup(key: .invalidation) { withExtendedLifetime(activity) { self.destroy(entry) } }
        }
    }

    private static let prewarmed: Bool = {
        guard let frame = MDDecoderPrewarm()?.takeRetainedValue(), let surface = CVPixelBufferGetIOSurface(frame)?.takeUnretainedValue() else { return false }
        return MediaDecodeLimits.pixelBuffer(surface) != nil
    }()

    func ping(reply: @escaping (Bool) -> Void) { reply(sandboxed && Self.prewarmed) }

    private func open(board: IOSurface, slot: Int32, audio: Bool, ring: IOSurface?, reply: @escaping (Int64, IOSurface?, Data?) -> Void, create: @escaping (Entry) -> Bool) {
        guard sandboxed, MediaDecodeLimits.marker(board, slot: slot) != nil, audio == (ring != nil) else { reply(0, nil, nil); return }
        if let ring, ring.allocationSize < MDRingSize(MediaDecodeLimits.audioCapacity) || ring.allocationSize > MDRingSize(MediaDecodeLimits.audioCapacity) + 16384 { reply(0, nil, nil); return }
        guard MDCrashInstall() else { _exit(EXIT_FAILURE) }
        lock.lock()
        guard !invalidated else { lock.unlock(); reply(0, nil, nil); return }
        guard Self.streamBudget.reserve(audio: audio) else { lock.unlock(); reply(MediaDecodeLimits.busy, nil, nil); return }
        var id = Int64.random(in: 1 ... Int64.max)
        while entries[id] != nil { id = Int64.random(in: 1 ... Int64.max) }
        let entry = Entry(board: board, slot: slot, ring: ring, budget: ring != nil ? Self.audioBudget : Self.surfaceBudget)
        guard entry.budget.reserveWorking(owner: entry.reservation, bytes: 4 * 1024 * 1024) else {
            Self.streamBudget.release(audio: audio); lock.unlock(); reply(MediaDecodeLimits.busy, nil, nil); return
        }
        entries[id] = entry
        lock.unlock()
        entry.lane.perform({ self.remove(id); entry.budget.releaseWorking(owner: entry.reservation); Self.streamBudget.release(audio: audio); reply(0, nil, nil) }) {
            guard self.entry(id) === entry else { self.destroy(entry); reply(0, nil, nil); return }
            MediaDecodeWatchdog.shared.guarded(marker: entry.marker) {
                guard create(entry) else { self.destroy(entry); self.remove(id); reply(entry.openFailure, nil, nil); return }
                if let decoder = entry.decoder {
                    MDDecoderSetOutputBudget(decoder, BMContextFromToken(entry.contextToken), { context, surface, bytes in
                        guard bytes > 0, bytes <= MediaDecodeLimits.maximumSurfaceBytes, let entry = Entry.entry(BMContextToken(context)) else { return false }
                        if !entry.workingMaterialized {
                            entry.workingMaterialized = true
                            entry.budget.materializeWorking(owner: entry.reservation)
                        }
                        if surface == 0 { return entry.budget.reserveAllocation(owner: entry.reservation, bytes: Int(bytes)) }
                        return entry.budget.reserve(owner: entry.reservation, surface: surface, bytes: Int(bytes))
                    }, { context, surface in
                        guard let entry = Entry.entry(BMContextToken(context)) else { return }
                        if surface == 0 { entry.budget.releaseAllocation(owner: entry.reservation) }
                        else { entry.budget.release(owner: entry.reservation, surface: surface) }
                    })
                }
                var initialAudioBytes: Int64 = 0
                if let decoder = entry.decoder, entry.ring != nil {
                    var accepted = true
                    self.readAudioBatch(entry, decoder: decoder, published: { initialAudioBytes = Int64($0) }) { status, _ in accepted = status >= 0 }
                    guard accepted else { self.destroy(entry); self.remove(id); reply(0, nil, nil); return }
                }
                var initialSurface: IOSurface?
                var initialFrame: Data?
                if entry.decoder != nil, entry.ring == nil {
                    var frame = MDDecodedFrame()
                    let status = entry.readFrame(&frame)
                    defer { MDDecodedFrameRelease(&frame) }
                    guard status >= 0 || status == MDDecodeBackpressure else { self.destroy(entry); self.remove(id); reply(0, nil, nil); return }
                    if status == MDDecodeFrame {
                        guard let buffer = frame.pixelBuffer?.takeUnretainedValue(), let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue(),
                              MediaDecodeLimits.pixelBuffer(surface) != nil else {
                            self.destroy(entry); self.remove(id); reply(0, nil, nil); return
                        }
                        if entry.budget.reserve(owner: entry.reservation, surface: IOSurfaceGetID(surface), bytes: IOSurfaceGetAllocSize(surface)) {
                            let frameID = entry.nextFrame; entry.nextFrame += 1
                            entry.frames[frameID] = buffer
                            initialSurface = surface
                            initialFrame = MediaDecodeWire.encode([frame.pts, frame.duration, Int64(frame.timescale), 0, 0, frameID, Int64(frame.colorMatrix), Int64(frame.colorPrimaries), Int64(frame.transferFunction), frame.fullRange ? 1 : 0, frame.hardwareAccelerated ? 1 : 0, 0, 0, 0])
                        } else {
                            entry.deferVideo(&frame)
                        }
                    }
                }
                entry.budget.materializeWorking(owner: entry.reservation)
                let info = entry.info
                let values = [Int64(info.width), Int64(info.height), Int64(info.sampleRate), Int64(info.channels), info.duration, Int64(info.durationTimescale), Int64(bitPattern: info.rotationRadians.bitPattern), Int64(bitPattern: info.sampleAspectRatio.bitPattern), Int64(bitPattern: info.transformA.bitPattern), Int64(bitPattern: info.transformB.bitPattern), Int64(bitPattern: info.transformC.bitPattern), Int64(bitPattern: info.transformD.bitPattern), Int64(bitPattern: info.transformTX.bitPattern), Int64(bitPattern: info.transformTY.bitPattern), 1, audio ? initialAudioBytes : Int64(bitPattern: info.frameRate.bitPattern)]
                guard self.entry(id) === entry, MediaDecodeInfo(wire: MediaDecodeWire.encode(values)) != nil, MediaDecodeLimits.writeMetadata(values, board: board, slot: slot) else { self.destroy(entry); self.remove(id); reply(0, nil, nil); return }
                reply(id, initialSurface, initialFrame)
                if let decoder = entry.decoder, entry.ring != nil, entry.input == nil || entry.input?.isBuffered == true {
                    self.readAudioBatch(entry, decoder: decoder, prefetch: true) { _, _ in }
                }
                if entry.decoder != nil, entry.ring == nil, entry.pendingVideo == nil { entry.readAhead.prefetch() }
            }
        }
    }

    func open(_ file: FileHandle, board: IOSurface, slot: Int32, audio: Bool, hardware: Bool, ignoreEditList: Bool, ring: IOSurface?, reply: @escaping (Int64, IOSurface?, Data?) -> Void) {
        open(board: board, slot: slot, audio: audio, ring: ring, reply: reply) { entry in
            entry.decoder = MDDecoderOpenWithBudget(file.fileDescriptor, !audio, hardware, ignoreEditList, BMContextFromToken(entry.contextToken), { context, bytes in
                guard bytes > 0, let entry = Entry.entry(BMContextToken(context)) else { return false }
                let accepted = entry.budget.resizeWorking(owner: entry.reservation, bytes: Int(bytes), outputHeadroom: Int(MDDecoderReservingOutputBytes()))
                if accepted {
                    entry.budget.materializeWorking(owner: entry.reservation)
                    entry.workingMaterialized = true
                }
                if !accepted { entry.openFailure = MediaDecodeLimits.busy }
                return accepted
            })
            if entry.decoder == nil, MDDecoderLastOpenHadNoTrack() { entry.openFailure = MediaDecodeLimits.missingTrack }
            return entry.decoder != nil
        }
    }

    func openAsset(_ file: FileHandle, board: IOSurface, slot: Int32, audio: Bool, options: Data, fileExtension: String, ring: IOSurface?, reply: @escaping (Int64) -> Void) {
        open(board: board, slot: slot, audio: audio, ring: ring, reply: { id, _, _ in reply(id) }) { entry in
            entry.assetReader = MediaDecodeAssetReader(file: file, audio: audio, options: options, fileExtension: fileExtension)
            return entry.assetReader != nil
        }
    }

    func openInput(_ input: MediaDecodeInputXPC, size: Int64, board: IOSurface, slot: Int32, audio: Bool, hardware: Bool, ignoreEditList: Bool, ring: IOSurface?, reply: @escaping (Int64, IOSurface?, Data?) -> Void) {
        guard size > 0, size <= 68_719_476_736 else { reply(0, nil, nil); return }
        open(board: board, slot: slot, audio: audio, ring: ring, reply: reply) { entry in
            let reader = MediaDecodeInputReader(input: input, marker: entry.marker, size: size)
            entry.input = reader
            entry.decoder = MDDecoderOpenInputWithBudget(BMContextFromToken(reader.contextToken), size, { context, offset, sink, count in
                guard let sink, let reader = MediaDecodeInputReader.reader(BMContextToken(context)) else { return -1 }
                return reader.read(offset: offset, sink: sink, count: count)
            }, !audio, hardware, ignoreEditList, BMContextFromToken(entry.contextToken), { context, bytes in
                guard bytes > 0, let entry = Entry.entry(BMContextToken(context)) else { return false }
                let accepted = entry.budget.resizeWorking(owner: entry.reservation, bytes: Int(bytes), outputHeadroom: Int(MDDecoderReservingOutputBytes()))
                if accepted {
                    entry.budget.materializeWorking(owner: entry.reservation)
                    entry.workingMaterialized = true
                }
                if !accepted { entry.openFailure = MediaDecodeLimits.busy }
                return accepted
            })
            if entry.decoder == nil, MDDecoderLastOpenHadNoTrack() { entry.openFailure = MediaDecodeLimits.missingTrack }
            return entry.decoder != nil
        }
    }

    func read(_ id: Int64, reply: @escaping (Int32, IOSurface?) -> Void) {
        read(id, releasingFrame: 0, reply: reply)
    }

    func read(_ id: Int64, releasingFrame: Int64, reply: @escaping (Int32, IOSurface?) -> Void) {
        guard let entry = entry(id) else { reply(-1, nil); return }
        entry.lane.perform({ reply(-2, nil) }) {
            guard entry.decoder != nil || entry.assetReader != nil else { reply(-1, nil); return }
            if releasingFrame > 0 {
                self.releaseFrame(entry, frame: releasingFrame)
            }
            guard entry.frames.count < 16 else { reply(-2, nil); return }
            MediaDecodeWatchdog.shared.guarded(marker: entry.marker) {
                if let decoder = entry.decoder, entry.ring != nil {
                    self.readAudioBatch(entry, decoder: decoder, reply: reply)
                    if entry.audioEnd == nil, entry.input == nil || entry.input?.isBuffered == true {
                        self.readAudioBatch(entry, decoder: decoder, prefetch: true) { _, _ in }
                    }
                    return
                }
                var frame = MDDecodedFrame()
                let status = entry.readFrame(&frame)
                defer { MDDecodedFrameRelease(&frame) }
                guard status == 1 else { reply(status, nil); return }
                var surface: IOSurface?
                var frameID: Int64 = 0
                if let value = frame.pixelBuffer?.takeUnretainedValue(), let valueSurface = CVPixelBufferGetIOSurface(value)?.takeUnretainedValue() {
                    guard MediaDecodeLimits.pixelBuffer(valueSurface) != nil else {
                        self.destroy(entry); self.remove(id); reply(-1, nil); return
                    }
                    guard entry.budget.reserve(owner: entry.reservation, surface: IOSurfaceGetID(valueSurface), bytes: IOSurfaceGetAllocSize(valueSurface)) else {
                        entry.deferVideo(&frame)
                        reply(-2, nil)
                        return
                    }
                    frameID = entry.nextFrame; entry.nextFrame += 1
                    entry.frames[frameID] = value
                    surface = valueSurface
                } else if let ring = entry.ring, MDDecodedFrameHasAudio(&frame), frame.audioByteCount > 0, frame.audioByteCount <= MediaDecodeLimits.audioCapacity {
                    let expected = entry.info
                    guard MediaDecodeAudioFormat.accepts(sampleRate: frame.sampleRate, channels: frame.channels, expectedRate: expected.sampleRate, expectedChannels: expected.channels) else {
                        self.destroy(entry); self.remove(id); reply(-1, nil); return
                    }
                    guard MDDecodedFrameWriteAudio(&frame, ring, MediaDecodeLimits.audioCapacity) == frame.audioByteCount else { reply(-1, nil); return }
                } else { reply(-1, nil); return }
                let values = [frame.pts, frame.duration, Int64(frame.timescale), Int64(frame.sampleCount), Int64(frame.audioByteCount), frameID, Int64(MDDecodedFrameHasAudio(&frame) ? frame.audioFormat : frame.colorMatrix), Int64(frame.colorPrimaries), Int64(frame.transferFunction), frame.fullRange ? 1 : 0, frame.hardwareAccelerated ? 1 : 0, Int64(frame.durationTimescale), Int64(frame.durationFlags), frame.explicitDuration ? 1 : 0]
                guard MediaDecodeLimits.writeMetadata(values, board: entry.board, slot: entry.slot) else { self.releaseFrame(entry, frame: frameID); reply(-1, nil); return }
                reply(1, surface)
                if entry.decoder != nil, entry.ring == nil, entry.pendingVideo == nil { entry.readAhead.prefetch() }
            }
        }
    }

    private func readAudioBatch(_ entry: Entry, decoder: OpaquePointer, published: ((Int) -> Void)? = nil, prefetch: Bool = false, reply: @escaping (Int32, IOSurface?) -> Void) {
        guard let ring = entry.ring else { reply(-1, nil); return }
        func publishData(_ data: Data, count: Int, ended: Bool) {
            if prefetch {
                entry.preparedAudio = (data, count, ended)
                reply(2, nil)
                return
            }
            let written = MDRingWrite(ring, MediaDecodeLimits.audioCapacity, data as CFData, 0, data.count)
            guard written == data.count,
                  MediaDecodeLimits.writeMetadata([Int64(count), Int64(data.count), ended ? 1 : 0], board: entry.board, slot: entry.slot) else {
                entry.audioEnd = -1
                reply(-1, nil)
                return
            }
            published?(data.count)
            reply(2, nil)
        }
        if let prepared = entry.preparedAudio {
            guard !prefetch else { reply(-2, nil); return }
            entry.preparedAudio = nil
            publishData(prepared.data, count: prepared.count, ended: prepared.ended)
            return
        }
        let info = MDDecoderGetInfo(decoder)
        let limit = entry.audioStarted ? MediaDecodeAudioBatch.maximumCount : 1
        var records: [MediaDecodeAudioRecord] = []
        var size = 0
        var replied = false
        func publish() {
            guard !replied, !records.isEmpty else { return }
            replied = true
            guard let data = MediaDecodeAudioBatch.encode(records, channels: Int(info.channels)) else {
                entry.audioEnd = -1
                reply(-1, nil)
                return
            }
            entry.audioStarted = true
            publishData(data, count: records.count, ended: entry.audioEnd == 0)
        }
        let input = entry.input
        input?.willRead = publish
        defer { input?.willRead = nil }
        while records.count < limit {
            let record: MediaDecodeAudioRecord
            if let pending = entry.pendingAudio {
                entry.pendingAudio = nil
                record = pending
            } else {
                if entry.audioEnd != nil { break }
                var frame = MDDecodedFrame()
                let status = MDDecoderRead(decoder, &frame)
                defer { MDDecodedFrameRelease(&frame) }
                guard status == 1 else {
                    if status != -2 { entry.audioEnd = status }
                    if replied { return }
                    if records.isEmpty { reply(status, nil); return }
                    break
                }
                guard frame.pixelBuffer == nil, MDDecodedFrameHasAudio(&frame), frame.timescale > 0,
                      frame.sampleCount > 0, frame.audioByteCount > 0,
                      frame.audioByteCount <= MediaDecodeLimits.audioCapacity - MediaDecodeAudioBatch.headerSize,
                      Int(frame.audioByteCount) == Int(frame.sampleCount) * Int(info.channels) * 2,
                      MediaDecodeAudioFormat.accepts(sampleRate: frame.sampleRate, channels: frame.channels, expectedRate: info.sampleRate, expectedChannels: info.channels),
                      let audio = MDDecodedFrameCopyAudio(&frame) as Data? else {
                    entry.audioEnd = -1
                    if replied { return }
                    if records.isEmpty { reply(-1, nil); return }
                    break
                }
                record = MediaDecodeAudioRecord(data: audio, pts: CMTime(value: frame.pts, timescale: frame.timescale), sampleCount: Int(frame.sampleCount))
            }
            if replied {
                if entry.audioEnd == nil { entry.pendingAudio = record }
                return
            }
            let bytes = record.data.count + MediaDecodeAudioBatch.headerSize
            guard bytes <= MediaDecodeLimits.audioCapacity - size else { entry.pendingAudio = record; break }
            records.append(record)
            size += bytes
        }
        guard !records.isEmpty else { reply(entry.audioEnd ?? -1, nil); return }
        publish()
    }

    func releaseFrame(_ id: Int64, frame: Int64) {
        guard let entry = entry(id) else { return }
        entry.lane.cleanup(key: .frame(id, frame)) { self.releaseFrame(entry, frame: frame) }
    }

    private func releaseFrame(_ entry: Entry, frame: Int64) {
        guard let buffer = entry.frames.removeValue(forKey: frame), let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() else { return }
        entry.budget.release(owner: entry.reservation, surface: IOSurfaceGetID(surface))
    }

    func seek(_ id: Int64, value: Int64, timescale: Int32, reply: @escaping (Bool) -> Void) {
        guard value >= 0, timescale > 0, let entry = entry(id) else { reply(false); return }
        entry.lane.perform({ reply(false) }) {
            guard let decoder = entry.decoder else { reply(false); return }
            let success = MediaDecodeWatchdog.shared.guarded(marker: entry.marker) {
                entry.resetVideo()
                return MDDecoderSeek(decoder, value, timescale)
            }
            if success { entry.preparedAudio = nil; entry.pendingAudio = nil; entry.audioEnd = nil; entry.audioStarted = false }
            reply(success)
        }
    }

    func close(_ id: Int64, reply: @escaping () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[id] else { reply(); return }
        if entry.closing {
            entry.lane.cleanup { reply() }
            return
        }
        entry.closing = true
        entry.cancelInput()
        entry.lane.cleanup { self.destroy(entry); self.remove(id); reply() }
    }

    private func destroy(_ entry: Entry) {
        guard !entry.released else { return }
        entry.released = true
        entry.frames.removeAll()
        entry.resetVideo()
        if let decoder = entry.decoder {
            MediaDecodeWatchdog.shared.guarded(marker: entry.marker) { MDDecoderClose(decoder) }
            entry.decoder = nil
        }
        entry.assetReader = nil
        entry.input = nil
        entry.budget.release(owner: entry.reservation)
        entry.budget.releaseWorking(owner: entry.reservation)
        Self.streamBudget.release(audio: entry.ring != nil)
        entry.lane.cleanup { if Self.surfaceBudget.reservedBytes == 0, Self.audioBudget.reservedBytes == 0 { MDDecoderReclaimMemory() } }
    }

    func timing(_ file: FileHandle, board: IOSurface, slot: Int32, fragment: Bool, reply: @escaping (Bool) -> Void) {
        guard sandboxed, let marker = MediaDecodeLimits.marker(board, slot: slot) else { reply(false); return }
        Self.thumbnailAdmission.perform({ reply(false) }) {
            self.lock.lock(); let invalidated = self.invalidated; self.lock.unlock()
            guard !invalidated else { reply(false); return }
            let result = MediaDecodeWatchdog.shared.guarded(marker: marker) {
                withExtendedLifetime(board) { () -> Bool in
                    guard let wire = MediaDecodeTimingProbe.read(file: file, fragment: fragment),
                          let values = MediaDecodeWire.decode(wire, count: 7) else { return false }
                    return MediaDecodeLimits.writeMetadata(values, board: board, slot: slot)
                }
            }
            reply(result)
        }
    }

    func metadata(_ file: FileHandle, board: IOSurface, slot: Int32, fileExtension: String, reply: @escaping (Bool, String?, String?, IOSurface?) -> Void) {
        guard sandboxed, fileExtension.utf8.count <= 16, let marker = MediaDecodeLimits.marker(board, slot: slot) else { reply(false, nil, nil, nil); return }
        Self.thumbnailAdmission.perform({ reply(false, nil, nil, nil) }) {
            self.lock.lock(); let invalidated = self.invalidated; self.lock.unlock()
            guard !invalidated else { reply(false, nil, nil, nil); return }
            let result = MediaDecodeWatchdog.shared.guarded(marker: marker) {
                withExtendedLifetime(board) { MediaDecodeMetadataProbe(file: file, fileExtension: fileExtension) }
            }
            guard let result, MediaDecodeLimits.writeMetadata(result.values, board: board, slot: slot) else { reply(false, nil, nil, nil); return }
            reply(true, result.title, result.performer, result.artwork)
        }
    }

    func firstFrame(_ input: MediaDecodeInputXPC, size: Int64, board: IOSurface, slot: Int32, width: Int32, height: Int32, reply: @escaping (Int32, IOSurface?) -> Void) {
        guard sandboxed, size > 0, size <= 68_719_476_736, width > 0, width <= 2048, height > 0, height <= 2048,
              let marker = MediaDecodeLimits.marker(board, slot: slot) else { reply(-1, nil); return }
        Self.firstFrameAdmission.perform({ reply(-2, nil) }) {
            let reader = MediaDecodeInputReader(input: input, marker: marker, size: size)
            let token = UUID()
            var memoryBusy = false
            reader.reserveThumbnailMemory = { [weak reader] bytes in
                guard let reader else { return false }
                MediaDecodeWatchdog.shared.suspend(marker: marker)
                defer { MediaDecodeWatchdog.shared.resume(marker: marker) }
                let accepted = Self.surfaceBudget.waitForWorking(owner: token, bytes: Int(bytes) + Int(width) * Int(height) * 8, cancelled: { reader.isCancelled })
                if accepted { Self.surfaceBudget.materializeWorking(owner: token) }
                memoryBusy = !accepted && !reader.isCancelled
                return accepted
            }
            self.lock.lock()
            guard !self.invalidated else { self.lock.unlock(); reply(-1, nil); return }
            let activity = self.activity
            self.thumbnailInputs[token] = reader
            self.lock.unlock()
            defer {
                reader.cancel()
                Self.surfaceBudget.releaseWorking(owner: token)
                self.lock.lock(); self.thumbnailInputs.removeValue(forKey: token); self.lock.unlock()
            }
            guard Self.surfaceBudget.waitForWorking(owner: token, bytes: 4 * 1024 * 1024, cancelled: { reader.isCancelled }) else {
                reply(reader.isCancelled ? -1 : -2, nil)
                return
            }
            let surface = autoreleasepool { MediaDecodeWatchdog.shared.guarded(marker: marker) { () -> IOSurface? in
                guard let decoder = MDDecoderOpenThumbnailInputWithBudget(BMContextFromToken(reader.contextToken), size, { context, offset, sink, count in
                    guard let sink, let reader = MediaDecodeInputReader.reader(BMContextToken(context)) else { return -1 }
                    return reader.read(offset: offset, sink: sink, count: count)
                }, { context, bytes in
                    guard let reader = MediaDecodeInputReader.reader(BMContextToken(context)) else { return false }
                    return reader.reserveThumbnailMemory?(bytes) ?? false
                }) else { return nil }
                return withExtendedLifetime((reader, activity)) {
                    MediaDecodeThumbnail.renderFirstFrame(decoder: decoder, maximumSize: CGSize(width: Int(width), height: Int(height))) { colorSpace, sourceSize in
                        _ = MediaDecodeLimits.writeMetadata([MediaDecodeImages.thumbnailColorSpaceID(colorSpace) ?? -1, Int64(bitPattern: Double(sourceSize.width).bitPattern), Int64(bitPattern: Double(sourceSize.height).bitPattern)], board: board, slot: slot)
                    }
                }
            } }
            reply(surface == nil ? (memoryBusy ? -2 : -1) : 1, surface)
        }
    }

    func thumbnail(_ file: FileHandle, board: IOSurface, slot: Int32, maximumSide: Int32, reply: @escaping (IOSurface?) -> Void) {
        guard sandboxed, maximumSide > 0, maximumSide <= 2048, let marker = MediaDecodeLimits.marker(board, slot: slot) else { reply(nil); return }
        Self.thumbnailAdmission.perform({ reply(nil) }) {
            self.lock.lock(); let invalidated = self.invalidated; self.lock.unlock()
            guard !invalidated else { reply(nil); return }
            let surface = MediaDecodeWatchdog.shared.guarded(marker: marker) {
                return withExtendedLifetime(board) { () -> IOSurface? in
                    var colorSpace: Int64?
                    var stage: Int64 = 0
                    let surface = MediaDecodeThumbnail.render(file: file, maximumSide: Int(maximumSide), colorSpace: { colorSpace = MediaDecodeImages.thumbnailColorSpaceID($0) }, stage: { stage = $0 })
                    guard MediaDecodeLimits.writeMetadata([colorSpace ?? -1, stage], board: board, slot: slot) else { return nil }
                    return surface
                }
            }
            reply(surface)
        }
    }
}

private enum MediaDecodeSandbox {
    static let isSandboxed: Bool = {
        guard let task = SecTaskCreateFromSelf(nil), let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil), value as? Bool == true,
              ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil,
              let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir else { return false }
        if let directory = opendir(home) { closedir(directory); return false }
        return true
    }()
}
