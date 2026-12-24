import AVFoundation
import PlatformServices

extension MacMediaEditing {
    func writeMovie(frames count: Int, size: CGSize, to url: URL, isCancelled: () -> Bool, frame: (Int) -> PlatformMovieFrame?) -> PlatformMovieResult {
        let sides = 1.0 ... 8192.0
        guard !Thread.isMainThread, (1 ... 4096).contains(count), sides.contains(size.width), sides.contains(size.height),
              size == CGSize(width: size.width.rounded(.down), height: size.height.rounded(.down)), size.width * size.height <= 16_777_216 else { return .failed }
        guard !isCancelled() else { return .cancelled }
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return .failed }
        let finished = Self.write(count, size, writer, isCancelled, frame)
        guard finished, !isCancelled() else {
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: url)
            return isCancelled() ? .cancelled : .failed
        }
        return .finished
    }

    private static func write(_ count: Int, _ size: CGSize, _ writer: AVAssetWriter, _ isCancelled: () -> Bool, _ frame: (Int) -> PlatformMovieFrame?) -> Bool {
        let width = Int(size.width), height = Int(size.height)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 512_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel, AVVideoAllowFrameReorderingKey: false] as [String: Any],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true, kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ])
        writer.shouldOptimizeForNetworkUse = true
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { return false }

        func waiting(until ready: () -> Bool) -> Bool {
            let deadline = PlatformClock.now + 15
            while !isCancelled(), writer.status == .writing, PlatformClock.now < deadline {
                if ready() { return true }
                usleep(2000)
            }
            return false
        }
        let limit = [kCVPixelBufferPoolAllocationThresholdKey: max(2, min(8, 134_217_728 / (width * height * 4)))] as CFDictionary
        var total = 0.0
        for index in 0 ..< count {
            let written = autoreleasepool { () -> Bool in
                guard waiting(until: { input.isReadyForMoreMediaData }), let frame = frame(index), frame.image.width == width, frame.image.height == height,
                      (0 ... 655.35).contains(frame.seconds) else { return false }
                let seconds = frame.seconds < 0.011 ? 0.1 : frame.seconds
                guard total + seconds <= 3600 else { return false }
                var buffer: CVPixelBuffer?
                var status = kCVReturnError
                guard waiting(until: {
                    status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, limit, &buffer)
                    return status != kCVReturnWouldExceedAllocationThreshold
                }), status == kCVReturnSuccess, let buffer, frame.image.fill(videoFrame: buffer, space: CGColorSpace(name: CGColorSpace.sRGB)),
                    adaptor.append(buffer, withPresentationTime: CMTime(seconds: total, preferredTimescale: 600)) else { return false }
                total += seconds
                return true
            }
            guard written else { return false }
        }
        writer.endSession(atSourceTime: CMTime(seconds: total, preferredTimescale: 600))
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0), deadline = PlatformClock.now + 15
        writer.finishWriting { done.signal() }
        while done.wait(timeout: .now() + 0.02) == .timedOut, !isCancelled(), PlatformClock.now < deadline {}
        return writer.status == .completed
    }
}
