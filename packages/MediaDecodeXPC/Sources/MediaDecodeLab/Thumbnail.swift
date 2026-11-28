import Foundation
import CoreMedia
import AVFoundation
import CoreVideo
import MediaDecodeXPC
import ImageIO
import CoreServices

func thumbnail(client: MediaDecodeClient?, path: String) -> MediaLabMeasurement {
    let result = MediaLabMeasurement()
    let start = mediaLabNow()
    do {
        let image: CGImage
        if let client = client {
            let response = MediaLabReply<CGImage?>()
            let cancel = mediaLabRequestThumbnail(client: client, path: path, completion: response.finish)
            defer { cancel() }
            guard let rendered = try response.wait() else { throw MediaLabFailure.message("Production FFmpeg first frame failed") }
            image = rendered
        } else {
            image = try mediaLabLegacyThumbnail(path: path)
        }
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded, kUTTypeJPEG, 1, nil) else {
            throw MediaLabFailure.message("Thumbnail JPEG destination failed")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw MediaLabFailure.message("Thumbnail JPEG encoding failed") }
        result.thumbnailImage = image
        result.total = mediaLabNow() - start
        result.firstFrame = result.total
        result.steps = [result.total]
        let pixelBuffer = try mediaLabRasterize(image)
        result.appendVideo(pixelBuffer, pts: .zero, duration: .zero)
        result.eof = true
    } catch {
        result.error = String(describing: error)
    }
    return result
}

func mediaLabThumbnailDifference(_ baseline: CGImage?, _ isolated: CGImage?) -> [String: Any] {
    guard let baseline, let isolated else { return [:] }
    let matches = baseline.width == isolated.width && baseline.height == isolated.height
    guard matches else { return ["width_matches": baseline.width == isolated.width, "height_matches": baseline.height == isolated.height] }
    func pixels(_ image: CGImage) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let valid = bytes.withUnsafeMutableBytes { storage -> Bool in
            guard let context = CGContext(data: storage.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return valid ? bytes : nil
    }
    guard let left = pixels(baseline), let right = pixels(isolated) else { return [:] }
    var total: Double = 0
    var squared: Double = 0
    var maximum = 0
    for index in left.indices {
        let delta = abs(Int(left[index]) - Int(right[index]))
        total += Double(delta)
        squared += Double(delta * delta)
        maximum = max(maximum, delta)
    }
    return ["width_matches": true, "height_matches": true, "mean_absolute_error": total / Double(left.count), "maximum_error": maximum, "psnr_db": squared == 0 ? 1000 : 10 * log10(255 * 255 * Double(left.count) / squared), "ssim": mediaLabThumbnailSSIM(left, right, width: baseline.width, height: baseline.height)]
}

func mediaLabThumbnailRecovery(fixtures: URL, output: URL) -> [String: Any] {
    var report = mediaLabThumbnailRecoveryCase(fixtures: fixtures, output: output, hang: false)
    let watchdog = mediaLabThumbnailRecoveryCase(fixtures: fixtures, output: output, hang: true)
    report["watchdog_terminal"] = watchdog["native_decoder_fault"] as? Bool == true && watchdog["culprit_terminal"] as? Bool == true
    report["watchdog_survives_restart"] = watchdog["poison_survives_restart"]
    report["watchdog_healthy_recovered"] = watchdog["healthy_recovered"]
    report["watchdog_growing_updates_poisoned"] = watchdog["growing_updates_poisoned"]
    report["watchdog_redownload_did_not_decode"] = watchdog["redownload_did_not_decode"]
    report["watchdog"] = watchdog
    return report
}

private func mediaLabThumbnailRecoveryCase(fixtures: URL, output: URL, hang: Bool) -> [String: Any] {
    mediaLabMemoryCase(hang ? "thumbnail-recovery/watchdog" : "thumbnail-recovery/crash")
    var report: [String: Any] = [:]
    do {
        let encrypted = try MediaLabEncryptedFixtures(directory: output.appendingPathComponent("thumbnail-recovery-" + UUID().uuidString))
        defer { withExtendedLifetime(encrypted) {} }
        let original = try Data(contentsOf: fixtures.appendingPathComponent("h264.mp4"))
        let payload = original + Data((hang ? "MEDIA-LAB-HANG001" : "MEDIA-LAB-FRAME01").utf8)
        let culprit = try encrypted.write(payload, name: "culprit.mp4")
        let healthy = try encrypted.write(original, name: "healthy.mp4")
        let journal = output.appendingPathComponent("thumbnail-poison-" + UUID().uuidString + ".json")
        let service = "org.telegram.MediaDecodeLab.FaultService"
        let markerLock = NSLock()
        var attributed = 0
        let disconnected: (MediaDecodeError, [Int32: UInt32]) -> Void = { _, markers in
            markerLock.lock(); defer { markerLock.unlock() }
            attributed += markers.values.filter { $0 == (hang ? 3 : 2) }.count
        }
        let client = MediaDecodeClient(serviceName: service, recoveryServiceName: "org.telegram.MediaDecodeLab.FaultStandbyService", poisonFile: journal, onDisconnect: disconnected)
        let prewarm = MediaLabReply<Bool>()
        client.prewarm(completion: prewarm.finish)
        guard try prewarm.wait() else { throw MediaLabFailure.message("Thumbnail recovery prewarm failed") }
        func poisoned(_ client: MediaDecodeClient, _ path: String, identity: String? = nil) throws -> Bool {
            #if canImport(Postbox)
            let input = IsolatedMediaThumbnailInput(path: path, identity: identity, cancelled: { false })!
            let response = MediaLabReply<Result<CVPixelBuffer, MediaDecodeError>>()
            client.firstFrame(input: input, size: input.size, identity: input.identity, resourceIdentity: input.resourceIdentity, maximumSize: CGSize(width: 800, height: 800), completion: response.finish)
            do { _ = try response.wait().get(); return false }
            catch MediaDecodeError.poisoned { return true }
            #else
            return false
            #endif
        }
        report["stage"] = "initial native fault"
        let failed = try poisoned(client, culprit.path, identity: "received-original")
        markerLock.lock()
        report["native_decoder_fault"] = failed && attributed == 1
        report["attributed_markers"] = attributed
        markerLock.unlock()
        report["stage"] = "terminal replay and healthy recovery"
        report["culprit_terminal"] = try poisoned(client, culprit.path, identity: "received-original")
        report["healthy_recovered"] = thumbnail(client: client, path: healthy.path).error == nil
        report["stage"] = "restart and redownload"
        let restarted = MediaDecodeClient(serviceName: service, poisonFile: journal, onDisconnect: disconnected)
        report["poison_survives_restart"] = try poisoned(restarted, culprit.path, identity: "received-reuploaded")
        let redownload = output.appendingPathComponent("thumbnail-redownload-" + UUID().uuidString + ".mp4")
        try payload.write(to: redownload)
        defer { try? FileManager.default.removeItem(at: redownload) }
        report["plaintext_redownload_poisoned"] = try poisoned(restarted, redownload.path, identity: "received-redownload")
        let growing = output.appendingPathComponent("thumbnail-growing-" + UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: growing) }
        try payload.write(to: growing)
        let stableIdentity = "growing-" + UUID().uuidString
        report["stage"] = "growing resource"
        report["growing_initial_poisoned"] = try poisoned(restarted, growing.path, identity: stableIdentity)
        for index in 0 ..< 8 {
            let handle = try FileHandle(forWritingTo: growing)
            handle.seekToEndOfFile()
            handle.write(Data(repeating: UInt8(index), count: 65536))
            handle.closeFile()
            guard try poisoned(restarted, growing.path, identity: stableIdentity) else { throw MediaLabFailure.message("Growing input replayed culprit") }
        }
        report["growing_updates_poisoned"] = true
        markerLock.lock()
        report["redownload_did_not_decode"] = attributed == 1
        markerLock.unlock()
        report["stage"] = "complete"
    } catch { report["error"] = String(describing: error) }
    return report
}

func mediaLabThumbnailPressure(client: MediaDecodeClient, fixtures: URL) -> [String: Any] {
    let path = fixtures.appendingPathComponent("h264-4k.mp4")
    let size = AVURLAsset(url: path).tracks(withMediaType: .video).first?.naturalSize ?? .zero
    let requests = 64
    func batch(_ client: MediaDecodeClient?) -> (Double, Int) {
        mediaLabMemoryCase("thumbnail-pressure/" + (client == nil ? "baseline" : "isolated"))
        let start = mediaLabNow()
        let group = DispatchGroup()
        let lock = NSLock()
        var images: [CGImage] = []
        for _ in 0 ..< requests {
            group.enter()
            Thread.detachNewThread { autoreleasepool {
                let result = thumbnail(client: client, path: path.path)
                lock.lock()
                if result.error == nil, let image = result.thumbnailImage { images.append(image) }
                lock.unlock()
                group.leave()
            } }
        }
        guard group.wait(timeout: .now() + 120) == .success else { return (120000, 0) }
        return (mediaLabNow() - start, images.count)
    }
    var baselineTimes: [Double] = []
    var isolatedTimes: [Double] = []
    var completed = requests
    for index in 0 ..< 3 {
        let baseline: (Double, Int)
        let isolated: (Double, Int)
        if index % 2 == 0 { baseline = batch(nil); isolated = batch(client) }
        else { isolated = batch(client); baseline = batch(nil) }
        baselineTimes.append(baseline.0)
        isolatedTimes.append(isolated.0)
        completed = min(completed, baseline.1, isolated.1)
    }
    return ["requests": requests, "source_width": Int(size.width), "source_height": Int(size.height), "completed": completed, "baseline_ms": baselineTimes.sorted()[1], "isolated_ms": isolatedTimes.sorted()[1]]
}

func mediaLabSaveThumbnailPair(baseline: CGImage?, isolated: CGImage?, source: URL, directory: URL, name: String) -> [String: Any] {
    var result: [String: Any] = [:]
    do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (kind, image) in [("baseline", baseline), ("isolated", isolated)] {
            guard let image else { continue }
            let url = directory.appendingPathComponent(name + "-" + kind + ".png")
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, kUTTypePNG, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, image, nil)
            if CGImageDestinationFinalize(destination) { result[kind] = url.lastPathComponent }
            result[kind + "_color_space"] = image.colorSpace.map { String(describing: $0) } ?? "missing"
        }
        let asset = AVURLAsset(url: source)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 800, height: 800)
        var actual = CMTime.zero
        _ = try generator.copyCGImage(at: .zero, actualTime: &actual)
        result["avfoundation_selected_time"] = CMTimeGetSeconds(actual)
        generator.maximumSize = .zero
        let full = try generator.copyCGImage(at: .zero, actualTime: &actual)
        result["full_resolution_selected_time"] = CMTimeGetSeconds(actual)
        let fullURL = directory.appendingPathComponent(name + "-baseline-full.png")
        if let destination = CGImageDestinationCreateWithURL(fullURL as CFURL, kUTTypePNG, 1, nil) {
            CGImageDestinationAddImage(destination, full, nil)
            if CGImageDestinationFinalize(destination) { result["baseline_full"] = fullURL.lastPathComponent }
        }
    } catch { result["error"] = String(describing: error) }
    return result
}
