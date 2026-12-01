import AppKit
import AVFoundation
import CoreVideo
import IOSurface
import HLSPlayback
import MediaDecodeXPC
import Postbox
import SwiftSignalKit
import TelegramMediaPlayer
@testable import TelegramMedia

private func spin(_ condition: () -> Bool, timeout: Double) {
    let deadline = CACurrentMediaTime() + timeout
    while !condition(), CACurrentMediaTime() < deadline {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
    }
}

private final class Scheduled: HLSCancellable {
    var cancelled = false
    func cancel() { cancelled = true }
}

private final class ScenarioEnvironment: HLSPlaybackEnvironment {
    let isolated: Bool
    let data: [Data]
    let playlists: [HLSMediaPlaylist]
    var parts: [HLSSegmentKey: ChunkMediaPlayerPart] = [:]
    var files: [TempBoxFile] = []
    var stopped = false
    var now: Double { CACurrentMediaTime() }

    init(fixtures: URL, isolated: Bool) throws {
        self.isolated = isolated
        data = try ["hls-720p.mp4", "hls-1080p.mp4"].map { try Data(contentsOf: fixtures.appendingPathComponent($0)) }
        playlists = try data.enumerated().map { level, bytes in
            var offsets: [Int] = []
            var cursor = 0
            while cursor + 8 <= bytes.count {
                var size = bytes[cursor..<cursor + 4].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                if size == 1, cursor + 16 <= bytes.count { size = bytes[cursor + 8..<cursor + 16].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) } }
                if size == 0 { size = UInt64(bytes.count - cursor) }
                guard size >= 8, size <= bytes.count - cursor else { throw NSError(domain: "HLS fixture boxes", code: 1) }
                if String(data: bytes[cursor + 4..<cursor + 8], encoding: .ascii) == "moof" { offsets.append(cursor) }
                cursor += Int(size)
            }
            guard let first = offsets.first, offsets.count >= 30 else { throw NSError(domain: "HLS fixture lacks fragments", code: 1) }
            offsets.append(bytes.count)
            var text = "#EXTM3U\n#EXT-X-TARGETDURATION:3\n#EXT-X-MAP:URI=\"mtproto:\(level)\",BYTERANGE=\"\(first)@0\"\n"
            for index in 0..<offsets.count - 1 {
                let range = offsets[index]..<offsets[index + 1]
                let part = bytes.prefix(first) + bytes[range]
                guard let timing = HLSFragmentTiming.parse(part), let video = timing.video else { throw NSError(domain: "HLS fixture timing", code: 1) }
                text += "#EXTINF:\(video.duration)\n#EXT-X-BYTERANGE:\(range.count)@\(range.lowerBound)\nmtproto:\(level)\n"
            }
            return try HLSMediaPlaylist.parse(text + "#EXT-X-ENDLIST\n")
        }
    }

    deinit { for file in files { TempBox.shared.dispose(file) } }

    func schedule(after delay: Double, _ action: @escaping () -> Void) -> HLSCancellable {
        let token = Scheduled()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { if !token.cancelled { action() } }
        return token
    }

    func missingBytes(level: Int, range: Range<Int64>) -> Int64 { 0 }

    func load(level: Int, range: Range<Int64>, priority: HLSLoadPriority, progress: @escaping (Int64) -> Void, completion: @escaping (HLSLoadOutcome) -> Void) -> HLSCancellable {
        schedule(after: 0) { completion(.completed(networkBytes: 0, isSampleable: false)) }
    }

    func append(level: Int, request: HLSAppendRequest, completion: @escaping (HLSAppendOutcome) -> Void) {
        let file = TempBox.shared.tempFile(fileName: "part.mp4")
        files.append(file)
        let source = data[level]
        let isolated = self.isolated
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var bytes = Data()
            if let range = request.initRange { bytes.append(source[Int(range.lowerBound)..<Int(range.upperBound)]) }
            bytes.append(source[Int(request.dataRange.lowerBound)..<Int(request.dataRange.upperBound)])
            let finish: ((Double, Double)?) -> Void = { [weak self] timing in
                DispatchQueue.main.async {
                    guard let self, !self.stopped else { return }
                    guard let timing else { completion(.failed); return }
                    self.parts[request.key] = ChunkMediaPlayerPart(startTime: timing.0, endTime: timing.1, content: .init(file: file, ignoreAudioEditList: true), codecName: "h264", offsetTime: 0)
                    completion(.appended(start: timing.0, end: timing.1))
                }
            }
            do { try bytes.write(to: URL(fileURLWithPath: file.path)) }
            catch { finish(nil); return }
            if isolated {
                isolatedMediaTiming(path: file.path, fragment: true) { timing in
                    finish(timing.flatMap { HLSPartTiming.range(audio: $0.audio, video: $0.video) }.map { ($0.start, $0.end) })
                }
            } else {
                finish(HLSFragmentTiming.parse(bytes).flatMap { info in
                    HLSPartTiming.range(audio: info.audio.map { ($0.start, $0.duration) }, video: info.video.map { ($0.start, $0.duration) })
                }.map { ($0.start, $0.end) })
            }
        }
    }

    func remove(keys: [HLSSegmentKey]) { for key in keys { parts.removeValue(forKey: key) } }
}

@available(macOS 14.4, *)
private func frameNumber(_ buffer: CVPixelBuffer) -> Int? {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let planar = CVPixelBufferIsPlanar(buffer)
    let width = CVPixelBufferGetWidth(buffer)
    guard width >= 256, let base = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : CVPixelBufferGetBaseAddress(buffer) else { return nil }
    let stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) : CVPixelBufferGetBytesPerRow(buffer)
    let bytes = base.assumingMemoryBound(to: UInt8.self)
    var value = 0
    for bit in 0..<16 {
        let offset = 16 * stride + (bit * 16 + 8) * (planar ? 1 : 4)
        if bytes[offset] > 128 { value |= 1 << bit }
    }
    return value
}

@available(macOS 14.4, *)
private func hlsScenario(fixtures: URL, isolated: Bool) throws -> [String: Any] {
    let environment = try ScenarioEnvironment(fixtures: fixtures, isolated: isolated)
    let source = HLSNativePlayerSource()
    var configuration = HLSPlaybackController.Configuration()
    configuration.maxBufferAhead = 6
    let controller = HLSPlaybackController(levels: [.init(key: 720, width: 1280, height: 720, bandwidth: 2_000_000), .init(key: 1080, width: 1920, height: 1080, bandwidth: 4_000_000)], preloadLevel: 1, configuration: configuration, environment: environment)
    controller.onBufferChanged = { [weak source, weak environment] parts, duration in
        guard let source, let environment else { return }
        source.partsPromise.set(.single(ChunkMediaPlayerPartsState(duration: duration, content: .parts(parts.compactMap { environment.parts[$0.key] }))))
    }
    source.onSeek = { [weak controller] in controller?.seek(to: $0) }
    source.onPlaybackState = { [weak controller] in controller?.updatePlayback(position: $0, isPlaying: $1, rate: 1) }
    for (level, playlist) in environment.playlists.enumerated() { controller.setPlaylist(playlist, level: level) }
    let view = MediaPlayerView()
    let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 960, height: 540), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.orderFront(nil)
    let player: ChunkMediaPlayer
    if isolated {
        player = ProductionChunkMediaPlayer(params: .init(useV2Reader: true), source: .custom(source), video: true, enableSound: true, playerNode: view)
    } else {
        player = BaselineChunkMediaPlayerV2(params: .init(useV2Reader: true), source: .custom(source), video: true, enableSound: true, playerNode: view)
    }
    var status: MediaPlayerStatus?
    let subscription = player.status.start(next: { status = $0 })
    defer { subscription.dispose(); player.pause(); controller.stop(); environment.stopped = true; window.close() }
    let began = CACurrentMediaTime()
    var first: Double?
    var lastFrame: Int?
    var lastChange = began
    var frames = 0
    var stalls = 0
    var buffering = 0
    var wasBuffering = false
    var forward = false
    var backward = false
    var switched = false
    var requestedSwitch = false
    var requestedForward = false
    var requestedBackward = false
    var suppressUntil = began
    var maximumSync = 0.0
    controller.setManualLevel(1)
    controller.start()
    player.play()
    spin({
        let now = CACurrentMediaTime()
        let elapsed = now - began
        if elapsed >= 12, !requestedSwitch { requestedSwitch = true; controller.setManualLevel(0); suppressUntil = now + 1 }
        if elapsed >= 28, !requestedForward { requestedForward = true; player.seek(timestamp: 48, play: true); suppressUntil = now + 1 }
        if elapsed >= 44, !requestedBackward { requestedBackward = true; player.seek(timestamp: 12, play: true); controller.setManualLevel(1); suppressUntil = now + 1 }
        if let buffer = view.videoLayer?.sampleBufferRenderer.displayedPixelBuffer(), let frame = frameNumber(buffer) {
            if first == nil { first = (now - began) * 1000 }
            if frame != lastFrame { frames += 1; lastFrame = frame; lastChange = now }
            else if now > suppressUntil, now - lastChange > 0.2 { stalls += 1; lastChange = now }
            if requestedSwitch, CVPixelBufferGetHeight(buffer) == 720 { switched = true }
            if requestedForward, !requestedBackward, (1440..<1740).contains(frame) { forward = true }
            if requestedBackward, (360..<660).contains(frame) { backward = true }
            if let status, case .playing = status.status, now > suppressUntil, status.generationTimestamp > 0 {
                let audioClock = status.timestamp + max(0, now - status.generationTimestamp) * status.baseRate
                maximumSync = max(maximumSync, abs(audioClock - Double(frame) / 30) * 1000)
            }
        }
        if let status {
            let isBuffering: Bool
            if case .buffering = status.status { isBuffering = true } else { isBuffering = false }
            if isBuffering, !wasBuffering, first != nil, now > suppressUntil { buffering += 1 }
            wasBuffering = isBuffering
        }
        return elapsed >= 60
    }, timeout: 65)
    let audio = Mirror(reflecting: player).children.first { $0.label == "audioRenderer" }.flatMap { Mirror(reflecting: $0.value).children.first?.value as? AVSampleBufferAudioRenderer }
    return ["audio_renderer_present": audio != nil, "first_frame_ms": first ?? -1, "total_ms": (CACurrentMediaTime() - began) * 1000,
            "duration_seconds": CACurrentMediaTime() - began, "presented_frames": frames,
            "video_stalls": stalls, "audio_underruns": buffering, "av_sync_error_ms": maximumSync,
            "seek_forward": forward, "seek_backward": backward, "quality_switch": switched]
}

private func thumbnailScenario(fixtures: URL, isolated: Bool, scrolling: Bool) -> [String: Any] {
    let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 640, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let scroll = NSScrollView(frame: window.contentLayoutRect)
    let document = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: scrolling ? 2400 : 600))
    scroll.documentView = document
    window.contentView = scroll
    window.orderFront(nil)
    var subscriptions: [Disposable] = []
    var active = true
    defer { active = false; for subscription in subscriptions { subscription.dispose() }; window.close() }
    let count = scrolling ? 80 : 20
    var completed = 0
    var first: Double?
    var stalls = 0
    let began = CACurrentMediaTime()
    var lastTick = began
    let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { _ in
        let now = CACurrentMediaTime()
        if now - lastTick > 0.05 { stalls += 1 }
        lastTick = now
    }
    defer { timer.invalidate() }
    for index in 0..<count {
        let view = NSImageView(frame: NSRect(x: (index % 4) * 160, y: (index / 4) * 120, width: 156, height: 116))
        document.addSubview(view)
        let path = fixtures.appendingPathComponent(["h264.mp4", "hevc.mp4", "mpeg4.mp4", "h264-rotated.mp4"][index % 4]).path
        let submit = {
            guard active else { return }
            let deliver: (CGImage?) -> Void = { image in
                DispatchQueue.main.async {
                    guard active else { return }
                    if let image { view.image = NSImage(cgImage: image, size: view.frame.size); completed += 1 }
                    if first == nil, image != nil { first = (CACurrentMediaTime() - began) * 1000 }
                }
            }
            if isolated {
                subscriptions.append(isolatedMediaThumbnail(path: path, maximumSize: CGSize(width: 800, height: 800)).start(next: deliver))
            } else {
                DispatchQueue.global(qos: .userInitiated).async { deliver(try? baselineThumbnail(path: path)) }
            }
            if scrolling { scroll.contentView.scroll(to: CGPoint(x: 0, y: max(0, view.frame.minY - 240))); scroll.reflectScrolledClipView(scroll.contentView) }
        }
        if scrolling { DispatchQueue.main.asyncAfter(deadline: .now() + Double(index / 20) * 0.25, execute: submit) }
        else { submit() }
    }
    spin({ completed == count }, timeout: 20)
    return ["first_frame_ms": first ?? -1, "total_ms": (CACurrentMediaTime() - began) * 1000,
            "requested": count, "completed": completed, "main_thread_stalls": stalls]
}

func runProductionScenarios(fixtures: URL, output: URL) throws {
    guard #available(macOS 14.4, *) else { throw NSError(domain: "Displayed video instrumentation requires macOS 14.4", code: 1) }
    TempBox.initializeShared(basePath: NSTemporaryDirectory() + "media-p3-" + UUID().uuidString, processType: "lab", launchSpecificId: Int64.random(in: 1...Int64.max))
    let prewarm = Atomic<Bool?>(value: nil)
    MediaDecodeClient.shared.prewarm { _ = prewarm.swap($0) }
    spin({ prewarm.with { $0 != nil } }, timeout: 10)
    guard prewarm.with({ $0 == true }) else { throw NSError(domain: "Sandboxed production decoder prewarm failed", code: 1) }
    var scenarios: [[String: Any]] = []
    for name in ["hls-1080p", "chat-20-videos", "media-grid-scroll"] {
        var samples: [[String: Any]] = []
        for index in 0..<3 {
            var pair: [String: Any] = [:]
            for isolated in (index % 2 == 0 ? [false, true] : [true, false]) {
                if let path = ProcessInfo.processInfo.environment["MEDIA_LAB_MEMORY_CASE_FILE"] {
                    try (name + (isolated ? " isolated" : " baseline")).write(toFile: path, atomically: true, encoding: .utf8)
                }
                let result = name == "hls-1080p" ? try hlsScenario(fixtures: fixtures, isolated: isolated) : thumbnailScenario(fixtures: fixtures, isolated: isolated, scrolling: name == "media-grid-scroll")
                pair[isolated ? "isolated" : "baseline"] = result
            }
            samples.append(pair)
        }
        scenarios.append(["name": name, "samples": samples])
        try JSONSerialization.data(withJSONObject: ["scenarios": scenarios], options: [.prettyPrinted, .sortedKeys]).write(to: output, options: .atomic)
    }
}
