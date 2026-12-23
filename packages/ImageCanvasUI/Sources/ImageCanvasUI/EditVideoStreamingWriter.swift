import Foundation
import PlatformServices
import VideoToolbox
import FFMpegBinding

struct EditVideoStreamingConfiguration {
    var videoSettings: [String: Any]
    var audioSettings: [String: Any]
    var dimensions: CGSize
    var frameRate: Int32
}

final class EditVideoStreamingWriter {
    enum Status { case unknown, writing, completed, failed, cancelled }

    private struct Packet {
        let isVideo: Bool
        let data: Data
        let pts: Int64
        let dts: Int64
        let duration: Int64
        let isKeyframe: Bool
    }

    private static let videoTimescale: Int32 = 90000
    private static let interleaveWindow: Double = 1.0
    private static let maxKeyFrameInterval = 30
    private static let maxPendingVideoFrameCount = 8
    private static let encoderStallTimeout: Double = 0.02
    private static let reorderDepthProbeCount = 16
    private static let heldAudioPacketCount = 3

    static func reservedMoovSize(duration: Double, frameRate: Double, audioSampleRate: Int) -> Int64 {
        let videoSamples = ceil(duration * frameRate * 1.02) + 2
        let audioSamples = ceil(duration * Double(audioSampleRate) / 1024.0 * 1.02) + 2
        let chunks = ceil(duration / 0.5) + 4
        let videoBytes = videoSamples * (5.0 + 8.0 + 8.0 + 0.5) + chunks * 2.0 * 20.0
        let audioBytes = audioSamples * 5.0 + chunks * 20.0
        return max(64 * 1024, Int64(videoBytes + audioBytes) + 64 * 1024)
    }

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
    private var session: VTCompressionSession?
    private var frameDuration = CMTime(value: 1, timescale: 30)

    private var headerWritten = false
    private var pendingPackets: [Packet] = []
    private var pendingVideoPacketCount = 0
    private var videoReorderDepth: Int?
    private var videoFirstPts: Int64 = 0
    private var videoPacketIndex = 0
    private var videoPendingPts: [Int64] = []
    private var lastVideoDts: Int64?
    private var videoExtradata: Data?
    private var audioExtradata: Data?
    private var muxAudioPriming: Int64 = 0
    private var muxHasAudio = false
    private var videoStreamIndex: Int32 = -1
    private var audioStreamIndex: Int32 = -1

    private var statusValue: Status = .unknown
    private var wroteMoovAtEndValue = false

    var wroteMoovAtEnd: Bool { lock.withLock { wroteMoovAtEndValue } }
    private var hasAudio = false
    private var lastVideoTime: Double = 0.0
    private var lastAudioTime: Double = 0.0
    private var videoFinished = false
    private var audioFinished = false
    private var videoBlock: (() -> Void)?
    private var audioBlock: (() -> Void)?
    private var blockQueue: DispatchQueue?
    private var pumpScheduled = false
    private var pendingVideoFrames = 0
    private var pendingVideoFrameLimit = EditVideoStreamingWriter.maxPendingVideoFrameCount
    private var encodedVideoFrameCount = 0
    private var stallCheckScheduled = false

    private var audioEncoder: PlatformAACEncoder?
    private var audioPacketIndex: Int64 = 0
    private var audioPriming: Int64 = 0
    private var audioInputFrames: Int64 = 0
    private var audioInputSampleRate: Double = 0
    private var heldAudioPackets: [Packet] = []

    init(expectedDuration: Double) {
        self.expectedDuration = expectedDuration
    }

    deinit {
        if let session = self.session {
            VTCompressionSessionInvalidate(session)
        }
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
        if let channels = (configuration.audioSettings["AVNumberOfChannelsKey"] as? NSNumber)?.intValue {
            self.audioChannels = channels
        }
        if let bitrate = (configuration.audioSettings["AVEncoderBitRateKey"] as? NSNumber)?.intValue {
            self.audioBitrate = bitrate
        }
    }

    func setupVideoInput(configuration: EditVideoStreamingConfiguration, sourceFrameRate: Float) {
        guard self.status == .unknown else { return }
        if sourceFrameRate.isFinite, sourceFrameRate > 0 {
            self.frameDuration = CMTime(seconds: 1.0 / Double(sourceFrameRate), preferredTimescale: 600000)
        }
        let reservationFrameRate = sourceFrameRate.isFinite ? max(Double(sourceFrameRate), Double(configuration.frameRate), 240.0) : max(Double(configuration.frameRate), 240.0)
        let reservedMoovSize = EditVideoStreamingWriter.reservedMoovSize(duration: self.expectedDuration, frameRate: reservationFrameRate, audioSampleRate: self.audioSampleRate)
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

        let width = Int32(self.dimensions.width)
        let height = Int32(self.dimensions.height)
        let sourceAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil,
            width: width,
            height: height,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: sourceAttributes as CFDictionary,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &session
        )
        guard status == noErr, let session else {
            self.fail()
            return
        }

        let compressionSettings = configuration.videoSettings["AVVideoCompressionPropertiesKey"] as? [String: Any] ?? [:]
        var properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: kCFBooleanFalse as Any,
            kVTCompressionPropertyKey_ExpectedFrameRate: sourceFrameRate,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: EditVideoStreamingWriter.maxKeyFrameInterval
        ]
        if let bitrate = compressionSettings["AverageBitRate"] {
            properties[kVTCompressionPropertyKey_AverageBitRate] = bitrate
        }
        if let profileLevel = compressionSettings["ProfileLevel"] {
            properties[kVTCompressionPropertyKey_ProfileLevel] = profileLevel
        }
        if let entropyMode = compressionSettings["H264EntropyMode"] {
            properties[kVTCompressionPropertyKey_H264EntropyMode] = entropyMode
        }
        for (key, value) in properties {
            _ = VTSessionSetProperty(session, key: key, value: value as CFTypeRef)
        }
        VTCompressionSessionPrepareToEncodeFrames(session)
        self.session = session
    }

    func enableAudio() { lock.withLock { hasAudio = true } }

    func startWriting() -> Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        guard self.writer != nil, self.session != nil, self.statusValue == .unknown else {
            return false
        }
        self.statusValue = .writing
        return true
    }

    func startSession(atSourceTime time: CMTime) {
        self.lock.lock()
        self.lastVideoTime = time.seconds
        self.lastAudioTime = time.seconds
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

    private var isReadyForMoreVideoDataLocked: Bool {
        if self.videoFinished {
            return false
        }
        if self.statusValue == .failed || self.statusValue == .cancelled {
            return true
        }
        guard self.statusValue == .writing else {
            return false
        }
        if self.pendingVideoFrames >= self.pendingVideoFrameLimit {
            return false
        }
        if !self.hasAudio || self.audioFinished {
            return true
        }
        return self.lastVideoTime <= self.lastAudioTime + EditVideoStreamingWriter.interleaveWindow
    }

    private var isReadyForMoreAudioDataLocked: Bool {
        if self.audioFinished {
            return false
        }
        if self.statusValue == .failed || self.statusValue == .cancelled {
            return true
        }
        guard self.statusValue == .writing else {
            return false
        }
        if self.videoFinished {
            return true
        }
        return self.lastAudioTime <= self.lastVideoTime + EditVideoStreamingWriter.interleaveWindow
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
        guard let queue = self.blockQueue, !self.stallCheckScheduled, self.videoBlock != nil, self.statusValue == .writing, self.pendingVideoFrames >= self.pendingVideoFrameLimit else {
            self.lock.unlock()
            return
        }
        self.stallCheckScheduled = true
        let encodedCount = self.encodedVideoFrameCount
        self.lock.unlock()

        queue.asyncAfter(deadline: .now() + EditVideoStreamingWriter.encoderStallTimeout) {
            self.lock.lock()
            self.stallCheckScheduled = false
            if self.encodedVideoFrameCount == encodedCount && self.pendingVideoFrames >= self.pendingVideoFrameLimit {
                self.pendingVideoFrameLimit += 1
            }
            self.lock.unlock()
            self.schedulePump()
        }
    }

    func appendVideoBuffer(_ buffer: CMSampleBuffer) -> Bool {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(buffer) else {
            return false
        }
        let time = CMSampleBufferGetPresentationTimeStamp(buffer)
        self.lock.lock()
        guard let session = self.session, self.statusValue == .writing else {
            self.lock.unlock()
            return false
        }
        self.lastVideoTime = time.seconds
        self.pendingVideoFrames += 1
        self.lock.unlock()

        let status = VTCompressionSessionEncodeFrame(session, imageBuffer: pixelBuffer, presentationTimeStamp: time, duration: .invalid, frameProperties: nil, infoFlagsOut: nil, outputHandler: { [weak self] status, _, sampleBuffer in
            self?.handleEncodedFrame(status: status, sampleBuffer: sampleBuffer)
        })
        if status != noErr {
            self.lock.lock()
            self.pendingVideoFrames -= 1
            self.lock.unlock()
            self.fail()
            return false
        }
        return true
    }

    private func handleEncodedFrame(status: OSStatus, sampleBuffer: CMSampleBuffer?) {
        defer {
            self.lock.lock()
            self.pendingVideoFrames -= 1
            self.encodedVideoFrameCount += 1
            self.lock.unlock()
            self.schedulePump()
        }
        guard status == noErr else {
            self.fail()
            return
        }
        guard let sampleBuffer, let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
            return
        }

        var extradata: Data?
        if let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer), let atoms = CMFormatDescriptionGetExtension(formatDescription, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any] {
            extradata = atoms["avcC"] as? Data
        }

        let length = CMBlockBufferGetDataLength(dataBuffer)
        var bytes = [UInt8](repeating: 0, count: length)
        let copyStatus = length > 0 ? CMBlockBufferCopyDataBytes(dataBuffer, atOffset: 0, dataLength: length, destination: &bytes) : -1
        let data = Data(bytes)
        guard copyStatus == noErr else {
            self.fail()
            return
        }

        var isKeyframe = true
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]], let first = attachments.first {
            isKeyframe = !((first[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
        }

        let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let rawDecodeTime = CMSampleBufferGetDecodeTimeStamp(sampleBuffer)
        let decodeTime = rawDecodeTime.isValid ? rawDecodeTime : presentationTime
        let duration = CMSampleBufferGetDuration(sampleBuffer)

        let timescale = EditVideoStreamingWriter.videoTimescale
        let packet = Packet(
            isVideo: true,
            data: data,
            pts: CMTimeConvertScale(presentationTime, timescale: timescale, method: .roundHalfAwayFromZero).value,
            dts: CMTimeConvertScale(decodeTime, timescale: timescale, method: .roundHalfAwayFromZero).value,
            duration: CMTimeConvertScale(duration.isValid ? duration : self.frameDuration, timescale: timescale, method: .roundHalfAwayFromZero).value,
            isKeyframe: isKeyframe
        )
        self.muxQueue.async {
            if self.videoExtradata == nil {
                self.videoExtradata = extradata
            }
            self.enqueue(packet)
        }
    }

    func markVideoAsFinished() {
        self.lock.lock()
        self.videoFinished = true
        self.videoBlock = nil
        self.lock.unlock()
        self.schedulePump()
    }

    func appendAudioBuffer(_ buffer: CMSampleBuffer) -> Bool {
        guard let pcm = Platform.current.extractAudioPCM(from: buffer) else {
            self.fail()
            return false
        }
        let endTime = (CMSampleBufferGetPresentationTimeStamp(buffer) + CMSampleBufferGetDuration(buffer)).seconds
        self.lock.lock()
        guard self.statusValue == .writing else {
            self.lock.unlock()
            return false
        }
        self.lastAudioTime = endTime
        self.lock.unlock()

        self.audioQueue.async {
            autoreleasepool {
                self.audioInputFrames += Int64(pcm.frameCount)
                self.audioInputSampleRate = pcm.sampleRate
                self.encodeAudioChunk(pcm)
            }
            self.schedulePump()
        }
        return true
    }

    func markAudioAsFinished() {
        self.lock.lock()
        self.audioFinished = true
        self.audioBlock = nil
        self.lock.unlock()
        self.audioQueue.async {
            autoreleasepool {
                self.finishAudioEncoding()
            }
        }
        self.schedulePump()
    }

    private func makeAudioEncoder(sampleRate: Double, channels: Int) -> Bool {
        let configuration = PlatformAACEncoderConfiguration(
            inputSampleRate: sampleRate,
            inputChannels: channels,
            outputSampleRate: self.audioSampleRate,
            outputChannels: self.audioChannels,
            bitRate: self.audioBitrate
        )
        guard let encoder = Platform.current.makeAACEncoder(configuration) else {
            return false
        }
        self.audioPriming = encoder.primingFrames
        self.audioEncoder = encoder

        let audioSpecificConfig = makeAudioSpecificConfig(sampleRate: self.audioSampleRate, channels: self.audioChannels)
        let priming = self.audioPriming
        self.muxQueue.async {
            self.audioExtradata = audioSpecificConfig
            self.muxAudioPriming = priming
            self.muxHasAudio = true
            self.tryWriteHeader()
        }
        return true
    }

    private func encodeAudioChunk(_ pcm: PlatformAudioPCMChunk) {
        if self.audioEncoder == nil, !self.makeAudioEncoder(sampleRate: pcm.sampleRate, channels: pcm.channels) {
            self.fail()
            return
        }
        guard let encoded = self.audioEncoder?.encode(interleavedFloat32PCM: pcm.interleavedFloat32PCM) else {
            self.fail()
            return
        }
        self.emitAudioPackets(encoded, final: false)
    }

    private func finishAudioEncoding() {
        guard let encoder = self.audioEncoder else {
            return
        }
        guard let encoded = encoder.finish() else {
            self.fail()
            return
        }
        self.emitAudioPackets(encoded, final: true)
    }

    private func emitAudioPackets(_ encoded: [Data], final: Bool) {
        for data in encoded {
            let pts = self.audioPacketIndex * 1024 - self.audioPriming
            self.audioPacketIndex += 1
            self.heldAudioPackets.append(Packet(isVideo: false, data: data, pts: pts, dts: pts, duration: 1024, isKeyframe: true))
        }
        var packets: [Packet] = []
        if final {
            let expectedSamples = self.audioInputSampleRate > 0 ? Int64((Double(self.audioInputFrames) * Double(self.audioSampleRate) / self.audioInputSampleRate).rounded()) : Int64.max
            for packet in self.heldAudioPackets {
                let duration = max(1, min(1024, expectedSamples - packet.pts))
                packets.append(Packet(isVideo: false, data: packet.data, pts: packet.pts, dts: packet.dts, duration: duration, isKeyframe: true))
            }
            self.heldAudioPackets = []
        } else if self.heldAudioPackets.count > EditVideoStreamingWriter.heldAudioPacketCount {
            let count = self.heldAudioPackets.count - EditVideoStreamingWriter.heldAudioPacketCount
            packets = Array(self.heldAudioPackets.prefix(count))
            self.heldAudioPackets.removeFirst(count)
        }
        guard !packets.isEmpty else {
            return
        }
        self.muxQueue.async {
            for packet in packets {
                self.enqueue(packet)
            }
        }
    }

    private func enqueue(_ packet: Packet) {
        guard self.status == .writing else { return }
        if !self.headerWritten || self.videoReorderDepth == nil {
            self.pendingPackets.append(packet)
            if packet.isVideo {
                self.pendingVideoPacketCount += 1
                if self.pendingVideoPacketCount >= EditVideoStreamingWriter.reorderDepthProbeCount {
                    self.resolveVideoReorderDepth()
                }
            }
            self.tryWriteHeader()
            return
        }
        self.write(packet)
    }

    private func resolveVideoReorderDepth() {
        guard self.videoReorderDepth == nil else {
            return
        }
        let videoPts = self.pendingPackets.filter(\.isVideo).map(\.pts)
        let sortedPts = videoPts.sorted()
        var depth = 0
        for (index, pts) in videoPts.enumerated() {
            if let rank = sortedPts.firstIndex(of: pts) {
                depth = max(depth, index - rank)
            }
        }
        self.videoReorderDepth = depth
        self.videoFirstPts = sortedPts.first ?? 0
    }

    private func nextVideoDts(pts: Int64) -> Int64 {
        let depth = self.videoReorderDepth ?? 0
        let insertionIndex = self.videoPendingPts.firstIndex(where: { $0 > pts }) ?? self.videoPendingPts.count
        self.videoPendingPts.insert(pts, at: insertionIndex)
        let index = self.videoPacketIndex
        self.videoPacketIndex += 1
        if index < depth {
            let frameTicks = max(1, CMTimeConvertScale(self.frameDuration, timescale: EditVideoStreamingWriter.videoTimescale, method: .roundHalfAwayFromZero).value)
            return self.videoFirstPts - Int64(depth - index) * frameTicks
        }
        return self.videoPendingPts.removeFirst()
    }

    private func tryWriteHeader(force: Bool = false) {
        guard self.status == .writing else { return }
        if force {
            self.resolveVideoReorderDepth()
        }
        guard !self.headerWritten, self.videoReorderDepth != nil, let writer = self.writer, let videoExtradata = self.videoExtradata else {
            return
        }
        self.lock.lock()
        let expectsAudio = self.hasAudio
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
        var dts = packet.dts
        if packet.isVideo {
            dts = self.nextVideoDts(pts: packet.pts)
            if dts > packet.pts {
                dts = packet.pts
            }
            if let lastVideoDts = self.lastVideoDts, dts <= lastVideoDts {
                dts = lastVideoDts + 1
            }
            self.lastVideoDts = dts
        }
        if !writer.writePacket(withStreamIndex: streamIndex, data: packet.data, pts: packet.pts, dts: dts, duration: packet.duration, isKeyframe: packet.isKeyframe) {
            self.fail()
        }
    }

    func finishWriting(completion: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            if let session = self.session {
                VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            }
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
        let session = self.session
        self.session = nil
        self.lock.unlock()
        if let session {
            VTCompressionSessionInvalidate(session)
        }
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

private func makeAudioSpecificConfig(sampleRate: Int, channels: Int) -> Data {
    let sampleRates = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]
    let frequencyIndex = sampleRates.firstIndex(of: sampleRate) ?? 4
    let objectType = 2
    let value = (objectType << 11) | (frequencyIndex << 7) | (channels << 3)
    return Data([UInt8((value >> 8) & 0xff), UInt8(value & 0xff)])
}
