import Foundation
import AppKit
import AVFoundation
import CoreMedia
import MediaDecodeXPC

final class MediaLabPlayback {
    let synchronizer = AVSampleBufferRenderSynchronizer()
    let audio = AVSampleBufferAudioRenderer()
    let videos: [AVSampleBufferDisplayLayer]
    private let lock = NSLock()
    private let readinessQueue = DispatchQueue(label: "media.lab.presentation-ready", qos: .userInteractive)
    private var started = false
    private var end = 0.0
    private var audioEnd: Double?
    private var videoEnd: [Int: Double] = [:]
    private var audioUnderruns = 0
    private var videoStalls = 0
    private var lateness: [Double] = []
    private var audioSamples = 0
    private var videoFrames = 0
    private var syncErrors: [Double] = []
    private var pacingWaits: [Double] = []
    private var rendererWaits: [Double] = []
    private var inputLateness: [Double] = []
    private var lateFrames: [[String: Double]] = []
    private var window: NSWindow?

    init(videoCount: Int, hasAudio: Bool, emoji: Bool = false) throws {
        videos = (0 ..< videoCount).map { _ in AVSampleBufferDisplayLayer() }
        if #available(macOS 11.3, *) { synchronizer.delaysRateChangeUntilHasSufficientMediaData = false }
        if hasAudio {
            audio.volume = 0
            synchronizer.addRenderer(audio)
        }
        for video in videos { synchronizer.addRenderer(video) }
        CATransaction.flush()
        let ready = MediaLabReply<Bool>()
        DispatchQueue.main.async {
            let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 640, height: 360), styleMask: [.titled], backing: .buffered, defer: false)
            window.title = "Media isolation lab"
            window.isReleasedWhenClosed = false
            window.contentView?.wantsLayer = true
            let columns = videoCount > 1 ? (emoji ? 5 : 6) : 1
            let rows = max(1, (videoCount + columns - 1) / columns)
            for (index, video) in self.videos.enumerated() {
                let width = 640 / CGFloat(columns)
                let height = 360 / CGFloat(rows)
                if emoji {
                    video.frame = CGRect(x: 220 + CGFloat(index % columns) * 42, y: 280 - CGFloat(index / columns) * 70, width: 36, height: 36)
                    if index % columns == 0 {
                        let label = NSTextField(labelWithString: "Received message \(index / columns + 1)")
                        label.frame = CGRect(x: 20, y: video.frame.minY + 8, width: 190, height: 24)
                        window.contentView?.addSubview(label)
                    }
                } else {
                    video.frame = CGRect(x: CGFloat(index % columns) * width, y: CGFloat(index / columns) * height, width: width, height: height)
                }
                window.contentView?.layer?.addSublayer(video)
            }
            window.orderFront(nil)
            self.window = window
            CATransaction.flush()
            ready.finish(true)
        }
        _ = try ready.wait()
    }

    private var presentationTime: CMTime {
        if #available(macOS 10.14, *) { return synchronizer.currentTime() }
        return CMTimebaseGetTime(synchronizer.timebase)
    }

    func enqueue(_ sample: CMSampleBuffer, track: Int, audio isAudio: Bool) throws {
        let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        let duration = CMSampleBufferGetDuration(sample).seconds
        guard pts.isFinite, duration.isFinite, duration >= 0 else { throw MediaLabFailure.message("Invalid scheduled timing") }
        lock.lock()
        if !started {
            started = true
            synchronizer.setRate(1, time: CMTime(seconds: min(0, pts) - 0.25, preferredTimescale: 1_000_000))
        }
        lock.unlock()
        let inputLate = max(0, presentationTime.seconds - pts) * 1000
        let deadline = mediaLabNow() + 30_000
        var pacingWait = 0.0
        var rendererWait = 0.0
        while true {
            let now = presentationTime.seconds
            guard mediaLabNow() < deadline else { throw MediaLabFailure.message("Presentation queue deadline") }
            if pts > now + 0.25 {
                let start = mediaLabNow()
                Thread.sleep(forTimeInterval: min(0.25, pts - now - 0.25))
                pacingWait += mediaLabNow() - start
                continue
            }
            let ready = isAudio ? audio.isReadyForMoreMediaData : videos[track].isReadyForMoreMediaData
            if ready { break }
            let start = mediaLabNow()
            let available = MediaLabReply<Bool>()
            if isAudio {
                audio.requestMediaDataWhenReady(on: readinessQueue) { [audio] in
                    audio.stopRequestingMediaData()
                    available.finish(true)
                }
            } else {
                let video = videos[track]
                video.requestMediaDataWhenReady(on: readinessQueue) {
                    video.stopRequestingMediaData()
                    available.finish(true)
                }
            }
            defer {
                if isAudio { audio.stopRequestingMediaData() } else { videos[track].stopRequestingMediaData() }
            }
            _ = try available.wait()
            rendererWait += mediaLabNow() - start
        }
        let now = presentationTime.seconds
        lock.lock()
        let late = max(0, now - pts) * 1000
        lateness.append(late)
        inputLateness.append(inputLate)
        pacingWaits.append(pacingWait)
        rendererWaits.append(rendererWait)
        if late > max(duration, 1.0 / 60.0) * 1000, lateFrames.count < 64 {
            lateFrames.append(["track": Double(track), "pts_seconds": pts, "clock_seconds": now, "input_lateness_ms": inputLate, "renderer_wait_ms": rendererWait, "pacing_wait_ms": pacingWait])
        }
        if isAudio {
            if let previous = audioEnd, now > previous + 0.002 { audioUnderruns += 1 }
            audioEnd = pts + duration
            audioSamples += CMSampleBufferGetNumSamples(sample)
        } else {
            if now > pts + max(duration, 1.0 / 60.0) { videoStalls += 1 }
            videoEnd[track] = pts + duration
            videoFrames += 1
            if let audioEnd = audioEnd {
                syncErrors.append(max(0, now - min(audioEnd, pts + duration)) * 1000)
            }
        }
        end = max(end, pts + duration)
        lock.unlock()
        if isAudio {
            audio.enqueue(sample)
            if let error = audio.error { throw error }
        } else {
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary], let first = attachments.first {
                first.removeObject(forKey: kCMSampleAttachmentKey_DisplayImmediately)
            }
            videos[track].enqueue(sample)
            CATransaction.flush()
            if let error = videos[track].error { throw error }
        }
    }

    func finish() -> [String: Any] {
        lock.lock()
        let end = self.end
        let started = self.started
        lock.unlock()
        let deadline = mediaLabNow() + 30_000
        while started && presentationTime.seconds < end && mediaLabNow() < deadline {
            Thread.sleep(forTimeInterval: 0.002)
        }
        synchronizer.setRate(0, time: presentationTime)
        let closed = MediaLabReply<Bool>()
        DispatchQueue.main.async {
            self.window?.close()
            self.window = nil
            closed.finish(true)
        }
        _ = try? closed.wait()
        lock.lock()
        defer { lock.unlock() }
        return ["scheduled": started, "audio_samples": audioSamples, "video_frames": videoFrames,
                "audio_underruns": audioUnderruns, "video_stalls": videoStalls,
                "p95_lateness_ms": mediaLabPercentile(lateness, fraction: 0.95),
                "p95_input_lateness_ms": mediaLabPercentile(inputLateness, fraction: 0.95),
                "p95_renderer_wait_ms": mediaLabPercentile(rendererWaits, fraction: 0.95),
                "p95_pacing_wait_ms": mediaLabPercentile(pacingWaits, fraction: 0.95),
                "late_frames": lateFrames,
                "av_sync_error_ms": syncErrors.max() ?? 0,
                "duration_seconds": end,
                "clock": "AVSampleBufferRenderSynchronizer", "audio_renderer": "AVSampleBufferAudioRenderer", "video_renderer": "AVSampleBufferDisplayLayer"]
    }
}

func mediaLabPlayback(client: MediaDecodeClient?, path: String, audio: Bool, videoCount: Int, rangeInput: Bool = false, emoji: Bool = false) -> [String: Any] {
    if path.hasSuffix("webm"), !audio {
        return mediaLabWebMPlayback(client: client, path: path, videoCount: videoCount, emoji: emoji)
    }
    do {
        let sink = try MediaLabPlayback(videoCount: videoCount, hasAudio: audio, emoji: emoji)
        let group = DispatchGroup()
        let lock = NSLock()
        var errors: [String] = []
        let tracks = (0 ..< videoCount).map { ($0, false) } + (audio ? [(0, true)] : [])
        for (track, isAudio) in tracks {
            group.enter()
            Thread.detachNewThread {
                Thread.current.qualityOfService = .userInteractive
                let consume: (CMSampleBuffer) throws -> Void = { try sink.enqueue($0, track: track, audio: isAudio) }
                let result = client.map { isolatedDecode(client: $0, path: path, audio: isAudio, rangeInput: rangeInput, consume: consume) } ?? directDecode(path: path, audio: isAudio, consume: consume)
                if let error = result.error ?? (result.eof ? nil : "Scheduled input did not reach EOF") {
                    lock.lock()
                    errors.append("track=\(track) audio=\(isAudio): \(error)")
                    lock.unlock()
                }
                group.leave()
            }
        }
        guard group.wait(timeout: .now() + 60) == .success else { throw MediaLabFailure.message("Scheduled playback deadline") }
        var result = sink.finish()
        if !errors.isEmpty { result["error"] = errors.joined(separator: "; ") }
        return result
    } catch {
        return ["scheduled": false, "error": String(describing: error)]
    }
}
