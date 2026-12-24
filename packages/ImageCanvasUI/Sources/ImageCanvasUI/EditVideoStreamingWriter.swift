import CanvasMetrics
import Foundation
import PlatformServices
import FFMpegBinding

struct EditVideoStreamingConfiguration {
    var videoBitRate: Int
    var audioBitRate: Int
    var audioChannels: Int
    var dimensions: CGSize
    var frameRate: Double
}

final class EditVideoStreamingWriter {
    enum Status { case unknown, writing, completed, failed, cancelled }

    private struct Packet {
        let isVideo: Bool
        let data: Data
        let pts: Int64
        let duration: Int64
        let isKeyframe: Bool
    }

    private static let videoTimescale: Int32 = 90000
    private static let maxKeyFrameInterval = 30
    private static let encoderStallTimeout: Double = 0.02
    private static let heldAudioPacketCount = 3

    private let expectedDuration: Double

    var onFileGrowth: ((Int64, Int64) -> Void)?
    private var headerEnd: Int64 = 0

    private let lock = NSLock()
    private let muxQueue = DispatchQueue(label: "EditVideoStreamingWriter.mux")
    private let audioQueue = DispatchQueue(label: "EditVideoStreamingWriter.audio")

    private var outputPath = ""
    private var dimensions = CGSize()
    private var audioSampleRate = 44100
    private var audioChannels = 2
    private var audioBitrate = 64000

    private var writer: FFMpegMP4StreamWriter?
    private var videoEncoder: PlatformH264Encoder?

    private var headerWritten = false
    private var pendingPackets: [Packet] = []
    private var pendingVideoPacketCount = 0
    private var videoTimeline = VideoExportTimeline(timescale: EditVideoStreamingWriter.videoTimescale, frameRate: 0)
    private var videoExtradata: Data?
    private var audioExtradata: Data?
    private var muxAudioPriming: Int64 = 0
    private var muxHasAudio = false
    private var videoStreamIndex: Int32 = -1
    private var audioStreamIndex: Int32 = -1

    private var statusValue: Status = .unknown
    private var wroteMoovAtEndValue = false

    var wroteMoovAtEnd: Bool { lock.withLock { wroteMoovAtEndValue } }
    private var interleaving = VideoExportInterleaving()
    private var videoBlock: (() -> Void)?
    private var audioBlock: (() -> Void)?
    private var blockQueue: DispatchQueue?
    private var pumpScheduled = false
    private var stallCheckScheduled = false

    private var audioEncoder: PlatformAACEncoder?
    private var audioHeaderSent = false
    private var audioPacketIndex: Int64 = 0
    private var audioPriming: Int64 = 0
    private var audioInputFrames: Int64 = 0
    private var audioInputSampleRate: Double = 0
    private var heldAudioPackets: [Packet] = []

    init(expectedDuration: Double) {
        self.expectedDuration = expectedDuration
    }

    func setup(configuration: EditVideoStreamingConfiguration, outputPath: String) {
        guard self.expectedDuration.isFinite, self.expectedDuration > 0,
            configuration.dimensions.width.isFinite, configuration.dimensions.height.isFinite,
            configuration.dimensions.width > 0, configuration.dimensions.height > 0 else {
            self.fail()
            return
        }
        self.outputPath = outputPath
        self.dimensions = configuration.dimensions
        self.audioChannels = configuration.audioChannels
        self.audioBitrate = configuration.audioBitRate
        self.audioEncoder = Platform.current.makeAACEncoder(PlatformAACEncoderConfiguration(outputSampleRate: self.audioSampleRate, outputChannels: self.audioChannels, bitRate: self.audioBitrate))
    }

    func setupVideoInput(configuration: EditVideoStreamingConfiguration) {
        guard self.status == .unknown else { return }
        self.videoTimeline = VideoExportTimeline(timescale: EditVideoStreamingWriter.videoTimescale, frameRate: configuration.frameRate)
        let reservationFrameRate = configuration.frameRate.isFinite ? max(configuration.frameRate, 240.0) : 240.0
        let reservedMoovSize = VideoExportTimeline.reservedHeaderSize(duration: self.expectedDuration, frameRate: reservationFrameRate, audioSampleRate: self.audioSampleRate)
        guard let writer = FFMpegMP4StreamWriter(path: self.outputPath, reservedMoovSize: reservedMoovSize) else {
            self.fail()
            return
        }
        writer.writeObserver = { [weak self] fileSize, finalizing in
            guard let self, !finalizing, self.headerEnd > 0, self.status == .writing else {
                return
            }
            self.onFileGrowth?(fileSize, self.headerEnd)
        }
        self.writer = writer

        self.videoEncoder = Platform.current.makeH264Encoder(PlatformH264EncoderConfiguration(
            width: Int(self.dimensions.width), height: Int(self.dimensions.height), frameRate: configuration.frameRate,
            keyFrameInterval: EditVideoStreamingWriter.maxKeyFrameInterval, bitRate: configuration.videoBitRate, timescale: EditVideoStreamingWriter.videoTimescale
        ))
        if self.videoEncoder == nil { self.fail() }
    }

    func enableAudio() { lock.withLock { interleaving.hasAudio = true } }

    func startWriting() -> Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        guard self.writer != nil, self.videoEncoder != nil, self.statusValue == .unknown else {
            return false
        }
        self.statusValue = .writing
        return true
    }

    func startSession(at seconds: Double) {
        self.lock.lock()
        self.interleaving.lastVideoTime = seconds
        self.interleaving.lastAudioTime = seconds
        self.lock.unlock()
    }

    func requestVideoDataWhenReady(on queue: DispatchQueue, using block: @escaping () -> Void) {
        self.lock.lock()
        self.blockQueue = queue
        self.videoBlock = block
        self.lock.unlock()
        self.schedulePump()
    }

    func requestAudioDataWhenReady(on queue: DispatchQueue, using block: @escaping () -> Void) {
        self.lock.lock()
        self.blockQueue = queue
        self.audioBlock = block
        self.lock.unlock()
        self.schedulePump()
    }

    private var isReadyForMoreVideoDataLocked: Bool { self.isReadyLocked(finished: self.interleaving.videoFinished, accepts: self.interleaving.acceptsVideo) }

    private var isReadyForMoreAudioDataLocked: Bool { self.isReadyLocked(finished: self.interleaving.audioFinished, accepts: self.interleaving.acceptsAudio) }

    private func isReadyLocked(finished: Bool, accepts: Bool) -> Bool {
        switch self.statusValue {
        case .failed, .cancelled: return !finished
        case .writing: return !finished && accepts
        case .unknown, .completed: return false
        }
    }

    var isReadyForMoreVideoData: Bool { lock.withLock { isReadyForMoreVideoDataLocked } }

    var isReadyForMoreAudioData: Bool { lock.withLock { isReadyForMoreAudioDataLocked } }

    private func schedulePump() {
        self.lock.lock()
        guard let queue = self.blockQueue, !self.pumpScheduled else {
            self.lock.unlock()
            return
        }
        self.pumpScheduled = true
        self.lock.unlock()

        queue.async {
            self.lock.lock()
            self.pumpScheduled = false
            let videoBlock = self.isReadyForMoreVideoDataLocked ? self.videoBlock : nil
            self.lock.unlock()
            if let videoBlock {
                autoreleasepool {
                    videoBlock()
                }
            }
            self.scheduleStallCheckIfNeeded()

            self.lock.lock()
            let audioBlock = self.isReadyForMoreAudioDataLocked ? self.audioBlock : nil
            self.lock.unlock()
            if let audioBlock {
                autoreleasepool {
                    audioBlock()
                }
            }
        }
    }

    private func scheduleStallCheckIfNeeded() {
        self.lock.lock()
        guard let queue = self.blockQueue, !self.stallCheckScheduled, self.videoBlock != nil, self.statusValue == .writing, self.interleaving.isEncoderFull else {
            self.lock.unlock()
            return
        }
        self.stallCheckScheduled = true
        let encodedCount = self.interleaving.encodedFrames
        self.lock.unlock()

        queue.asyncAfter(deadline: .now() + EditVideoStreamingWriter.encoderStallTimeout) {
            self.lock.lock()
            self.stallCheckScheduled = false
            self.interleaving.raiseLimit(ifStalledSince: encodedCount)
            self.lock.unlock()
            self.schedulePump()
        }
    }

    func appendVideoBuffer(_ sampleBuffer: AnyObject) -> Bool {
        self.lock.lock()
        guard let encoder = self.videoEncoder, self.statusValue == .writing, let buffer = encoder.prepareBuffer(from: sampleBuffer) else {
            self.lock.unlock()
            return false
        }
        self.interleaving.submitFrame(at: buffer.presentationTime)
        self.lock.unlock()

        guard encoder.encode(buffer, completion: { [weak self] in self?.handleEncodedFrame($0) }) else {
            self.lock.withLock { self.interleaving.withdrawFrame() }
            self.fail()
            return false
        }
        return true
    }

    private func handleEncodedFrame(_ output: PlatformH264Output) {
        switch output {
        case .dropped: break
        case .failed: self.fail()
        case let .frame(frame):
            self.muxQueue.async {
                if self.videoExtradata == nil {
                    self.videoExtradata = frame.decoderConfiguration
                }
                self.enqueue(Packet(isVideo: true, data: frame.data, pts: frame.presentationTime, duration: frame.duration ?? self.videoTimeline.frameTicks, isKeyframe: frame.isKeyFrame))
            }
        }
        self.lock.withLock { self.interleaving.finishFrame() }
        self.schedulePump()
    }

    func markVideoAsFinished() {
        self.lock.lock()
        self.interleaving.videoFinished = true
        self.videoBlock = nil
        self.lock.unlock()
        self.schedulePump()
    }

    func appendAudioBuffer(_ buffer: AnyObject) -> Bool {
        guard let encoder = self.audioEncoder, let pcmBuffer = encoder.prepareBuffer(from: buffer) else {
            self.fail()
            return false
        }
        self.lock.lock()
        guard self.statusValue == .writing else {
            self.lock.unlock()
            return false
        }
        self.interleaving.lastAudioTime = pcmBuffer.endTime
        self.lock.unlock()

        self.audioQueue.async {
            autoreleasepool {
                self.audioInputFrames += pcmBuffer.frameCount
                self.audioInputSampleRate = pcmBuffer.sampleRate
                self.encodeAudioBuffer(pcmBuffer)
            }
            self.schedulePump()
        }
        return true
    }

    func markAudioAsFinished() {
        self.lock.lock()
        self.interleaving.audioFinished = true
        self.audioBlock = nil
        self.lock.unlock()
        self.audioQueue.async {
            autoreleasepool { self.finishAudioEncoding() }
        }
        self.schedulePump()
    }

    private func encodeAudioBuffer(_ buffer: PlatformAudioBuffer) {
        guard let encoder = self.audioEncoder else {
            self.fail()
            return
        }
        let needsHeader = !self.audioHeaderSent
        guard let encoded = encoder.encode(buffer) else {
            self.fail()
            return
        }
        if needsHeader {
            self.audioHeaderSent = true
            self.audioPriming = encoder.primingFrames
            let audioSpecificConfig = Data(VideoExportTimeline.aacDecoderConfiguration(sampleRate: self.audioSampleRate, channels: self.audioChannels))
            let priming = self.audioPriming
            self.muxQueue.async {
                self.audioExtradata = audioSpecificConfig
                self.muxAudioPriming = priming
                self.muxHasAudio = true
                self.tryWriteHeader()
            }
        }
        self.appendAudioPackets(encoded, final: false)
    }

    private func finishAudioEncoding() {
        guard self.audioHeaderSent, let encoder = self.audioEncoder else { return }
        guard let encoded = encoder.finish() else {
            self.fail()
            return
        }
        self.appendAudioPackets(encoded, final: true)
    }

    private func appendAudioPackets(_ encoded: [Data], final: Bool) {
        for data in encoded {
            let pts = self.audioPacketIndex * 1024 - self.audioPriming
            self.audioPacketIndex += 1
            self.heldAudioPackets.append(Packet(isVideo: false, data: data, pts: pts, duration: 1024, isKeyframe: true))
        }
        var packets: [Packet] = []
        if final {
            let expectedSamples = self.audioInputSampleRate > 0 ? Int64((Double(self.audioInputFrames) * Double(self.audioSampleRate) / self.audioInputSampleRate).rounded()) : Int64.max
            for packet in self.heldAudioPackets {
                let duration = max(1, min(1024, expectedSamples - packet.pts))
                packets.append(Packet(isVideo: false, data: packet.data, pts: packet.pts, duration: duration, isKeyframe: true))
            }
            self.heldAudioPackets = []
        } else if self.heldAudioPackets.count > EditVideoStreamingWriter.heldAudioPacketCount {
            let count = self.heldAudioPackets.count - EditVideoStreamingWriter.heldAudioPacketCount
            packets = Array(self.heldAudioPackets.prefix(count))
            self.heldAudioPackets.removeFirst(count)
        }
        guard !packets.isEmpty else { return }
        self.muxQueue.async {
            for packet in packets { self.enqueue(packet) }
        }
    }

    private func enqueue(_ packet: Packet) {
        guard self.status == .writing else { return }
        if !self.headerWritten || !self.videoTimeline.isResolved {
            self.pendingPackets.append(packet)
            if packet.isVideo {
                self.pendingVideoPacketCount += 1
                if self.pendingVideoPacketCount >= VideoExportTimeline.reorderProbeCount {
                    self.resolveVideoReorderDepth()
                }
            }
            self.tryWriteHeader()
            return
        }
        self.write(packet)
    }

    private func resolveVideoReorderDepth() {
        self.videoTimeline.resolve(presentationTimes: self.pendingPackets.filter(\.isVideo).map(\.pts))
    }

    private func tryWriteHeader(force: Bool = false) {
        guard self.status == .writing else { return }
        if force {
            self.resolveVideoReorderDepth()
        }
        guard !self.headerWritten, self.videoTimeline.isResolved, let writer = self.writer, let videoExtradata = self.videoExtradata else {
            return
        }
        self.lock.lock()
        let expectsAudio = self.interleaving.hasAudio
        self.lock.unlock()
        if expectsAudio && !self.muxHasAudio && !force {
            return
        }

        self.videoStreamIndex = writer.addVideoStream(with: .H264, width: Int32(self.dimensions.width), height: Int32(self.dimensions.height), extradata: videoExtradata, timescale: EditVideoStreamingWriter.videoTimescale)
        if self.muxHasAudio, let audioExtradata = self.audioExtradata {
            self.audioStreamIndex = writer.addAudioStream(withSampleRate: Int32(self.audioSampleRate), channels: Int32(self.audioChannels), bitrate: Int32(self.audioBitrate), initialPadding: Int32(self.muxAudioPriming), extradata: audioExtradata)
        }
        guard self.videoStreamIndex >= 0, !self.muxHasAudio || self.audioStreamIndex >= 0 else {
            self.fail()
            return
        }
        guard writer.writeHeader() else {
            self.fail()
            return
        }
        self.headerWritten = true
        self.headerEnd = writer.headerEnd
        self.onFileGrowth?(self.headerEnd, self.headerEnd)

        let pending = self.pendingPackets
        self.pendingPackets = []
        for packet in pending {
            self.write(packet)
        }
    }

    private func write(_ packet: Packet) {
        guard self.status == .writing, let writer = self.writer else {
            return
        }
        let streamIndex = packet.isVideo ? self.videoStreamIndex : self.audioStreamIndex
        guard streamIndex >= 0 else {
            return
        }
        let dts = packet.isVideo ? self.videoTimeline.decodeTime(presentationTime: packet.pts) : packet.pts
        if !writer.writePacket(withStreamIndex: streamIndex, data: packet.data, pts: packet.pts, dts: dts, duration: packet.duration, isKeyframe: packet.isKeyframe) {
            self.fail()
        }
    }

    func finishWriting(completion: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            self.lock.withLock { self.videoEncoder }?.finish()
            self.audioQueue.sync {}
            self.muxQueue.async {
                if !self.headerWritten {
                    self.tryWriteHeader(force: true)
                }
                if let writer = self.writer, self.headerWritten, self.status == .writing {
                    if writer.finish() {
                        self.lock.lock()
                        self.wroteMoovAtEndValue = writer.wroteMoovAtEnd
                        if self.statusValue == .writing && !writer.wroteMoovAtEnd {
                            self.statusValue = .completed
                        }
                        self.lock.unlock()
                        if writer.wroteMoovAtEnd {
                            self.fail()
                        }
                    } else {
                        self.fail()
                    }
                } else if self.status == .writing {
                    self.fail()
                }
                self.writer = nil
                completion()
            }
        }
    }

    func cancelWriting() {
        self.lock.lock()
        if self.statusValue == .completed || self.statusValue == .failed {
            self.lock.unlock()
            return
        }
        self.statusValue = .cancelled
        let encoder = self.videoEncoder
        self.videoEncoder = nil
        self.lock.unlock()
        encoder?.invalidate()
        self.schedulePump()
    }

    var status: Status { lock.withLock { statusValue } }

    private func fail() {
        self.lock.lock()
        if self.statusValue == .writing || self.statusValue == .unknown {
            self.statusValue = .failed
        }
        self.lock.unlock()
        self.schedulePump()
    }
}
