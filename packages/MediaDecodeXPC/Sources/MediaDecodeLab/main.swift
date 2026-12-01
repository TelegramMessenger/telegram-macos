import Foundation
import AppKit
import AVFoundation
import CoreMedia
import CoreVideo
import Darwin
import MediaDecodeXPC
import MediaDecodeServer
import VideoToolbox
#if canImport(MediaLabBeta)
import MediaLabBeta
#endif

if Bundle.main.bundleURL.pathExtension == "xpc" || CommandLine.arguments.contains("--service") {
    MediaDecodeService.run()
}

final class MediaLabReply<T> {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var value: T?
    private var completed = false

    func finish(_ value: T) {
        lock.lock()
        guard !completed else { lock.unlock(); return }
        self.value = value
        completed = true
        lock.unlock()
        semaphore.signal()
    }

    func wait() throws -> T {
        precondition(!Thread.isMainThread)
        guard semaphore.wait(timeout: .now() + 30) == .success else { throw MediaLabFailure.message("XPC response deadline") }
        lock.lock()
        defer { lock.unlock() }
        guard let value = value else { throw MediaLabFailure.message("Missing response") }
        return value
    }
}

func directDecode(path: String, audio: Bool, consume: ((CMSampleBuffer) throws -> Void)? = nil) -> MediaLabMeasurement {
    let result = MediaLabMeasurement()
    result.webm = path.hasSuffix("webm")
    result.frameSteps = []
    let start = mediaLabNow()
    #if canImport(MediaLabBeta)
    let videoSource = audio ? nil : SoftwareVideoSource(path: path, hintVP9: path.hasSuffix("webm"), unpremultiplyAlpha: true, useHardwareAcceleration: !path.hasSuffix("webm") && !path.hasSuffix("mpeg4.mp4"))
    let audioSource = audio ? MediaLabBetaSource.audio(path: path) : nil
    guard videoSource?.hasStream == true || audioSource?.hasStream == true else {
        result.error = "Unchanged beta decoder open failed"
        return result
    }
    result.total = mediaLabNow() - start
    let read: () -> (CMSampleBuffer?, Bool) = {
        if let videoSource = videoSource {
            let frame = videoSource.readFrame(maxPts: nil)
            return (frame.0?.sampleBuffer, frame.3)
        } else {
            let sample = audioSource?.readSampleBuffer()
            return (sample, sample == nil)
        }
    }
    let scheduled = consume.map { _ in
        let queue = DispatchQueue(label: "media.lab.baseline.read", qos: .userInteractive)
        var ended = false
        return MediaLabScheduledSource<(CMSampleBuffer?, Bool)>(capacity: audio ? 32 : 4, read: { completion in
            queue.async {
                guard !ended else { completion(.success(nil)); return }
                let value = read()
                ended = value.1
                completion(.success(value))
            }
        })
    }
    defer { scheduled?.close() }
    do {
        for _ in 0 ..< 100_000 {
            let readStart = mediaLabNow()
            let sample: CMSampleBuffer?
            let ended: Bool
            if let scheduled = scheduled {
                (sample, ended) = try scheduled.next() ?? (nil, true)
            } else {
                (sample, ended) = read()
            }
            let elapsed = mediaLabNow() - readStart
            result.total += elapsed
            if let sample = sample {
                if result.outputs == 0 { result.firstFrame = mediaLabNow() - start }
                result.steps.append(elapsed)
                if result.outputs > 0 { result.frameSteps?.append(elapsed) }
                if let consume = consume {
                    try consume(sample)
                    result.count(sample)
                } else {
                    result.appendSample(sample)
                }
            }
            if ended { result.eof = true; break }
        }
    } catch { result.error = String(describing: error) }
    #else
    result.error = "Pinned unchanged beta module is missing; run signed-run.sh"
    #endif
    return result
}

func isolatedDecode(client: MediaDecodeClient, path: String, audio: Bool, rangeInput: Bool = false, consume: ((CMSampleBuffer) throws -> Void)? = nil) -> MediaLabMeasurement {
    let result = MediaLabMeasurement()
    result.webm = path.hasSuffix("webm")
    result.frameSteps = []
    let start = mediaLabNow()
    var stage = "open"
    do {
        let opened = MediaLabReply<Result<MediaDecodeStream, MediaDecodeError>>()
        if rangeInput {
            let input = try MediaLabRangeInput(path: path)
            client.open(input: input, size: input.size, identity: "lab-range:" + path, audio: audio, prefetchVideo: path.hasSuffix("webm"), completion: opened.finish)
        } else if path.hasSuffix("webm") {
            mediaLabOpenIsolatedMedia(client: client, path: path, audio: audio, prefetchVideo: path.hasSuffix("webm"), completion: opened.finish)
        } else {
            client.open(path: path, audio: audio, completion: opened.finish)
        }
        let stream = try opened.wait().get()
        defer { stream.close() }
        result.total += mediaLabNow() - start
        result.width = stream.info.width
        result.height = stream.info.height
        let scheduled = consume.map { _ in
            MediaLabScheduledSource<MediaDecodeOutput>(capacity: audio ? 32 : 4, read: { completion in
                func attempt(deadline: Double) {
                    stream.read { result in
                        if case .failure(.busy) = result, mediaLabNow() < deadline {
                            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.001) { attempt(deadline: deadline) }
                        } else {
                            completion(result)
                        }
                    }
                }
                attempt(deadline: mediaLabNow() + 30_000)
            })
        }
        defer { scheduled?.close() }
        stage = "read"
        for _ in 0 ..< 100_000 {
            let readStart = mediaLabNow()
            let output = try mediaLabRetry(deadline: readStart + 30_000, now: mediaLabNow, wait: { Thread.sleep(forTimeInterval: 0.001) }, retryable: { error in
                if case MediaDecodeError.busy = error { return true }
                return false
            }, expired: { MediaLabFailure.message("Decode backpressure deadline") }) {
                if let scheduled = scheduled { return try scheduled.next() }
                let response = MediaLabReply<Result<MediaDecodeOutput?, MediaDecodeError>>()
                stream.read(completion: response.finish)
                return try response.wait().get()
            }
            let elapsed = mediaLabNow() - readStart
            result.total += elapsed
            guard let output = output else { result.eof = true; break }
            if result.outputs == 0 { result.firstFrame = mediaLabNow() - start }
            result.steps.append(elapsed)
            if result.outputs > 0 { result.frameSteps?.append(elapsed) }
            if case let .video(frame) = output {
                result.hardwareAccelerated = (result.frames == 0 || result.hardwareAccelerated) && frame.hardwareAccelerated
            }
            if let consume = consume {
                let sample = try mediaLabSample(output)
                try consume(sample)
                result.count(sample)
                continue
            }
            switch output {
            case let .video(frame):
                result.appendVideo(frame.pixelBuffer, pts: frame.pts, duration: frame.duration)
            case let .audio(frame):
                frame.data.withUnsafeBytes { bytes in
                    if let base = bytes.baseAddress {
                        result.appendAudio(base, count: bytes.count, sampleCount: frame.sampleCount, sampleRate: frame.sampleRate, channels: frame.channels, pts: frame.pts, duration: frame.duration)
                    }
                }
            }
        }
    } catch {
        result.error = "\(stage) after \(result.outputs) outputs: \(error)"
    }
    return result
}

func audiovisual(_ video: () -> MediaLabMeasurement, _ audio: () -> MediaLabMeasurement) -> MediaLabMeasurement {
    let result = video()
    let sound = audio()
    result.outputs += sound.outputs
    result.samples += sound.samples
    result.total += sound.total
    result.steps.append(contentsOf: sound.steps)
    result.content.append("audio")
    result.content.append(sound.content.text)
    result.timing.append("audio")
    result.timing.append(sound.timing.text)
    result.eof = result.eof && sound.eof
    if let error = sound.error { result.error = error }
    return result
}

func grid(instances: Int, _ body: @escaping () -> MediaLabMeasurement) -> MediaLabMeasurement {
    let group = DispatchGroup()
    let lock = NSLock()
    var values: [Int: MediaLabMeasurement] = [:]
    let start = mediaLabNow()
    for index in 0 ..< instances {
        group.enter()
        Thread.detachNewThread {
            Thread.current.qualityOfService = .userInteractive
            let value = body()
            lock.lock()
            values[index] = value
            lock.unlock()
            group.leave()
        }
    }
    let finished = group.wait(timeout: .now() + 60) == .success
    let result = MediaLabMeasurement()
    result.total = mediaLabNow() - start
    result.frameSteps = []
    lock.lock()
    let snapshots = values
    lock.unlock()
    result.eof = finished && snapshots.count == instances
    for index in 0 ..< instances {
        guard let value = snapshots[index] else { result.error = "Sticker grid deadline"; continue }
        result.outputs += value.outputs
        result.frames += value.frames
        result.samples += value.samples
        result.width = value.width
        result.height = value.height
        result.firstFrame = max(result.firstFrame, value.firstFrame)
        result.steps.append(contentsOf: value.steps)
        result.frameSteps?.append(contentsOf: value.frameSteps ?? [])
        result.content.append(value.content.text)
        result.timing.append(value.timing.text)
        result.eof = result.eof && value.eof
        if let error = value.error { result.error = error }
    }
    return result
}

func runMediaLab(fixtures: URL, output: URL, localOnly: Bool) throws {
    let encrypted = try MediaLabEncryptedFixtures(directory: output.deletingLastPathComponent().appendingPathComponent("encrypted-" + UUID().uuidString))
    defer { withExtendedLifetime(encrypted) {} }
    let sticker = try Data(contentsOf: fixtures.appendingPathComponent("sticker.webm"))
    let firstUsePath = try encrypted.write(sticker, name: "sticker.webm").path
    let encryptedThumbnail = try encrypted.write(Data(contentsOf: fixtures.appendingPathComponent("h264.mp4")), name: "thumbnail.mp4").path
    let client = MediaDecodeClient(serviceName: "org.telegram.MediaDecodeLab.Service", recoveryServiceName: "org.telegram.MediaDecodeLab.StandbyService")
    let prewarmStart = mediaLabNow()
    let prewarm = MediaLabReply<(Bool, Double)>()
    var sandboxed = false
    var prewarmMS = 0.0
    let coldIsolated: MediaLabMeasurement
    if !localOnly {
        client.prewarm { accepted in prewarm.finish((accepted, mediaLabNow() - prewarmStart)) }
        if let ready = try? prewarm.wait() {
            sandboxed = ready.0
            prewarmMS = ready.1
        }
        coldIsolated = isolatedDecode(client: client, path: firstUsePath, audio: false)
    } else {
        coldIsolated = MediaLabMeasurement()
        coldIsolated.error = "Local-only diagnostic; no startup measurement"
    }
    let coldBaseline = directDecode(path: firstUsePath, audio: false)
    let plainPath = fixtures.appendingPathComponent("sticker.webm").path
    let plainBaseline = directDecode(path: plainPath, audio: false)
    let plainIsolated = localOnly ? plainBaseline : isolatedDecode(client: client, path: plainPath, audio: false)
    let plaintextFirstUse: [String: Any] = ["input_path": "production-plaintext-MediaBox", "workload": "webm-sticker", "policy": "completed-prewarm-before-decode", "baseline": plainBaseline.json, "isolated": plainIsolated.json]
    let firstUse: [String: Any] = ["plaintext": plaintextFirstUse, "input_path": mediaLabEncryptedInputPath, "workload": "webm-sticker", "policy": "completed-prewarm-before-decode", "baseline": coldBaseline.json, "isolated": coldIsolated.json]
    mediaLabMemoryCase("webm-recovery")
    let recovery = localOnly ? ["native_decoder_fault": false] : mediaLabRecovery(fixtures: fixtures, output: output.deletingLastPathComponent(), webmOnly: true)
    let thumbnailRecovery = localOnly ? [:] : mediaLabThumbnailRecovery(fixtures: fixtures, output: output.deletingLastPathComponent())
    let thumbnailPressure = localOnly ? [:] : mediaLabThumbnailPressure(client: client, fixtures: fixtures)
    mediaLabMemoryCase("metadata/informational")
    let metadataParity = !localOnly && mediaLabMetadata(client: client, fixtures: fixtures)
    var cases: [[String: Any]] = []
    let plans: [(String, String, Bool, Int)] = [
        ("webm-grid", "sticker.webm", false, 30),
        ("webm-emoji-chat", "sticker.webm", false, 20),
        ("1080p-h264", "h264.mp4", false, 1),
        ("1080p-hevc", "hevc.mp4", false, 1),
        ("av1-hardware", "av1.mp4", false, 1),
        ("mpeg4-part2", "mpeg4.mp4", false, 1),
        ("voice-opus", "voice.ogg", true, 1),
        ("voice-opus-range", "voice.ogg", true, 1),
        ("thumbnail-h264", "h264.mp4", false, 1),
        ("thumbnail-hevc", "hevc.mp4", false, 1),
        ("thumbnail-gif-mp4", "mpeg4.mp4", false, 1),
        ("thumbnail-rotated", "h264-rotated.mp4", false, 1),
        ("thumbnail-encrypted", "h264.mp4", false, 1),
        ("thumbnail-trimmed", "h264-trimmed.mp4", false, 1),
        ("thumbnail-prores", "prores.mov", false, 1),
        ("thumbnail-mjpeg", "mjpeg.mov", false, 1)
    ]
    for (name, file, audio, instances) in plans {
        let path = name == "thumbnail-encrypted" ? encryptedThumbnail : (name.hasPrefix("webm-") ? firstUsePath : fixtures.appendingPathComponent(file).path)
        let isThumbnail = name.hasPrefix("thumbnail")
        let local = { () -> MediaLabMeasurement in
            mediaLabMemoryCase(name + "/baseline")
            if isThumbnail { return thumbnail(client: nil, path: path) }
            if instances > 1 { return grid(instances: instances) { directDecode(path: path, audio: audio) } }
            if name.hasPrefix("1080p") {
                return audiovisual({ directDecode(path: path, audio: false) }, { directDecode(path: path, audio: true) })
            }
            return directDecode(path: path, audio: audio)
        }
        let remote = { () -> MediaLabMeasurement in
            mediaLabMemoryCase(name + "/isolated")
            if localOnly {
                let measurement = MediaLabMeasurement()
                measurement.error = "Local-only diagnostic; no isolation measurement"
                return measurement
            }
            if isThumbnail { return thumbnail(client: client, path: path) }
            if instances > 1 { return grid(instances: instances) { isolatedDecode(client: client, path: path, audio: audio) } }
            if name.hasPrefix("1080p") {
                return audiovisual({ isolatedDecode(client: client, path: path, audio: false) }, { isolatedDecode(client: client, path: path, audio: true) })
            }
            return isolatedDecode(client: client, path: path, audio: audio, rangeInput: name == "voice-opus-range")
        }
        var samples: [[String: Any]] = []
        var width = 0
        var height = 0
        for index in 0 ..< 7 {
            let left: MediaLabMeasurement
            let right: MediaLabMeasurement
            if index % 2 == 0 { left = local(); right = remote() } else { right = remote(); left = local() }
            width = left.width
            height = left.height
            var leftJSON = left.json
            var rightJSON = right.json
            if !isThumbnail {
                mediaLabMemoryCase(name + "/playback")
                let hasAudio = audio || name.hasPrefix("1080p")
                let videoCount = audio ? 0 : instances
                let leftPlayback: [String: Any]
                let rightPlayback: [String: Any]
                if index % 2 == 0 {
                    leftPlayback = mediaLabPlayback(client: nil, path: path, audio: hasAudio, videoCount: videoCount, emoji: name == "webm-emoji-chat")
                    rightPlayback = localOnly ? ["scheduled": false] : mediaLabPlayback(client: client, path: path, audio: hasAudio, videoCount: videoCount, rangeInput: name == "voice-opus-range", emoji: name == "webm-emoji-chat")
                } else {
                    rightPlayback = localOnly ? ["scheduled": false] : mediaLabPlayback(client: client, path: path, audio: hasAudio, videoCount: videoCount, rangeInput: name == "voice-opus-range", emoji: name == "webm-emoji-chat")
                    leftPlayback = mediaLabPlayback(client: nil, path: path, audio: hasAudio, videoCount: videoCount, emoji: name == "webm-emoji-chat")
                }
                leftJSON["playback"] = leftPlayback
                rightJSON["playback"] = rightPlayback
            }
            var sample: [String: Any] = ["baseline": leftJSON, "isolated": rightJSON]
            if isThumbnail {
                sample["visual"] = mediaLabThumbnailDifference(left.thumbnailImage, right.thumbnailImage)
                if index == 6 {
                    sample["preview_artifacts"] = mediaLabSaveThumbnailPair(baseline: left.thumbnailImage, isolated: right.thumbnailImage, source: fixtures.appendingPathComponent(file), directory: output.deletingLastPathComponent().appendingPathComponent("thumbnail-previews"), name: name)
                }
            }
            samples.append(sample)
            print("\(name) pair=\(index + 1) baseline=\(left.total)ms isolated=\(right.total)ms outputs=\(left.outputs)/\(right.outputs)")
            fflush(stdout)
        }
        cases.append([
            "input_path": name.hasPrefix("webm-") ? mediaLabEncryptedInputPath : (isThumbnail ? "production-MediaBox-FFmpeg-first-frame" : "informational"),
            "name": name, "baseline": isThumbnail ? "unchanged-beta-2e2f1ee125-MediaBox-AVFoundation" : "unchanged-beta-8c4109ea0-SoftwareVideoSource",
            "unchanged_baseline_verified": mediaLabHasBetaBaseline,
            "hardware_supported": name == "av1-hardware" && VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1),
            "width": width, "height": height, "instances": instances, "samples": samples
        ])
        let report: [String: Any] = [
            "thumbnail_pressure": thumbnailPressure, "thumbnail_recovery": thumbnailRecovery, "received_thumbnails": true, "slice": "media-p3", "schema": 1, "metadata_parity": metadataParity, "separate_process": !localOnly && sandboxed, "sandboxed": sandboxed,
            "recovery": recovery, "service_prewarm_ms": prewarmMS, "startup": ["launch_handshake_ms": prewarmMS, "prewarm_completed": sandboxed], "steady_state_first_use": firstUse, "cases": cases,
            "timing_scope": "Launch and handshake are measured separately. First use and paired cases start after prewarm completes, matching the off-main app-start prewarm. Paired cases use a warm service and fresh decoders. WebM inputs use verified encrypted MediaBox fixtures on both sides. The isolated production wrapper includes full-content decryption and quarantine hashing before open, then callback-based XPC reads. Only output digest hashing is excluded; first-frame and grid times include input preparation and decoder startup. Backpressure retries and waits count toward decode-call and first-frame time. Thumbnail control times unchanged AVFoundation parse/decode; isolated times production MediaBox content hashing, callback reads, attributed helper FFmpeg first frame and host scaling. Both include JPEG encoding and exclude identical digest rasterization. Thumbnails require matching dimensions, PSNR >=35 dB and SSIM >=0.97; microbenchmarks fail above 1.25x baseline. The driver adds mandatory paired production scenarios for 60-second HLS playback with seeking and quality switching, chat with 20 previews, and scrolling the media grid. Scheduled WebM uses the extracted production renderer, frame refill, conversion and scaling, with a fixed device-RGB lab profile. Per-frame render times and first rendered frame are gated separately; AVSampleBufferDisplayLayer presents the resulting host-rendered images.",
            "remaining_validation": ["App Metal compositor and display color-profile capture", "Deferred audio-device capture"]
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: output, options: .atomic)
    }
}

DispatchQueue.global(qos: .userInitiated).async {
    do {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.count == 2 && arguments[0] == "--prepare-fixtures" {
            try prepareMediaLabFixtures(directory: URL(fileURLWithPath: arguments[1], isDirectory: true))
        } else {
            let localOnly = arguments.first == "--local-only"
            let paths = localOnly ? Array(arguments.dropFirst()) : arguments
            guard paths.count == 2 else { throw MediaLabFailure.message("Usage: MediaDecodeLab [--local-only] FIXTURE_DIRECTORY OUTPUT_JSON") }
            try runMediaLab(fixtures: URL(fileURLWithPath: paths[0], isDirectory: true), output: URL(fileURLWithPath: paths[1]), localOnly: localOnly)
        }
        exit(0)
    } catch {
        fputs("Media lab failed: \(error)\n", stderr)
        exit(1)
    }
}
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
