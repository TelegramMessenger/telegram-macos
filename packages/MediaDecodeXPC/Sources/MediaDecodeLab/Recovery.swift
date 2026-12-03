import Foundation
import CoreMedia
import MediaDecodeXPC

private final class MediaLabDisconnects {
    private let lock = NSLock()
    private var values: [[String: Any]] = []

    func append(_ error: MediaDecodeError, markers: [Int32: UInt32]) {
        lock.lock(); defer { lock.unlock() }
        guard values.count < 16 else { return }
        values.append(["error": String(describing: error), "markers": Dictionary(uniqueKeysWithValues: markers.map { (String($0.key), Int($0.value)) })])
    }

    func snapshot() -> [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        return values
    }
}

private struct MediaLabRecoverySample {
    let pts: CMTime
    let duration: CMTime
    let pcm: Data?

    init(_ sample: CMSampleBuffer) {
        pts = CMSampleBufferGetPresentationTimeStamp(sample)
        duration = CMSampleBufferGetDuration(sample)
        if let block = CMSampleBufferGetDataBuffer(sample) {
            var data = Data(count: CMBlockBufferGetDataLength(block))
            let result = data.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            pcm = result == noErr ? data : nil
        } else { pcm = nil }
    }

    func matches(_ other: MediaLabRecoverySample) -> Bool {
        CMTimeCompare(pts, other.pts) == 0 && CMTimeCompare(duration, other.duration) == 0
    }
}

private final class MediaLabRecoveryTrace {
    private let lock = NSLock()
    private var recovering = false
    private var recovered = false
    private var failed = false
    private var samples: [MediaLabRecoverySample] = []
    private var error: String?

    func state(_ state: MediaDecodeStreamState) {
        lock.lock()
        defer { lock.unlock() }
        switch state {
        case .recovering: recovering = true
        case .ready: if recovering { recovered = true }
        case .failed: failed = true
        }
    }

    func append(_ sample: CMSampleBuffer) {
        lock.lock()
        samples.append(MediaLabRecoverySample(sample))
        lock.unlock()
    }

    func fail(_ error: Error) {
        lock.lock()
        self.error = String(describing: error)
        lock.unlock()
    }

    func snapshot() -> (Bool, [MediaLabRecoverySample], String?) {
        lock.lock()
        defer { lock.unlock() }
        return (recovered && !failed, samples, error)
    }
}

private func mediaLabRecoveryOpen(_ client: MediaDecodeClient, path: String, audio: Bool) throws -> MediaDecodeStream {
    let reply = MediaLabReply<Result<MediaDecodeStream, MediaDecodeError>>()
    if path.hasSuffix("webm") {
        mediaLabOpenIsolatedMedia(client: client, path: path, audio: audio, prefetchVideo: path.hasSuffix("webm"), completion: reply.finish)
    } else {
        client.open(path: path, audio: audio, completion: reply.finish)
    }
    return try reply.wait().get()
}

private func mediaLabRecoveryRead(_ stream: MediaDecodeStream) throws -> CMSampleBuffer? {
    try mediaLabRetry(deadline: mediaLabNow() + 30_000, now: mediaLabNow, wait: { Thread.sleep(forTimeInterval: 0.001) }, retryable: { ($0 as? MediaDecodeError) == .busy }, expired: { MediaLabFailure.message("Recovery read deadline") }) {
        let reply = MediaLabReply<Result<MediaDecodeOutput?, MediaDecodeError>>()
        stream.read(completion: reply.finish)
        return try reply.wait().get().map { try mediaLabSample($0) }
    }
}

private func mediaLabRecoveryPoisoned(_ client: MediaDecodeClient, path: String) throws -> Bool {
    do {
        let stream = try mediaLabRecoveryOpen(client, path: path, audio: false)
        stream.close()
        return false
    } catch MediaDecodeError.poisoned { return true }
}

func mediaLabRecovery(fixtures: URL, output: URL, webmOnly: Bool = false) -> [String: Any] {
    var report: [String: Any] = ["concurrent_healthy_streams": 0, "native_decoder_fault": false]
    let disconnects = MediaLabDisconnects()
    do {
        report["stage"] = "baseline controls"
        let encrypted = try MediaLabEncryptedFixtures(directory: output.appendingPathComponent("encrypted-recovery-" + UUID().uuidString))
        defer { withExtendedLifetime(encrypted) {} }
        let sticker = try Data(contentsOf: fixtures.appendingPathComponent("sticker.webm"))
        let healthy = webmOnly ? try encrypted.write(sticker, name: "sticker.webm").path : fixtures.appendingPathComponent("h264.mp4").path
        report["input_path"] = webmOnly ? mediaLabEncryptedInputPath : "informational"
        var baseline: [[MediaLabRecoverySample]] = []
        for audio in [false, !webmOnly] {
            var samples: [MediaLabRecoverySample] = []
            let decoded = directDecode(path: healthy, audio: audio, consume: { samples.append(MediaLabRecoverySample($0)) })
            guard decoded.eof, decoded.error == nil, samples.count > 8 else { throw MediaLabFailure.message("Recovery beta control failed") }
            baseline.append(samples)
        }
        if webmOnly {
            report["healthy_baseline_playback"] = mediaLabPlayback(client: nil, path: healthy, audio: false, videoCount: 2)
        }
        let journal = output.appendingPathComponent("poison-\(UUID().uuidString).json")
        var payload = sticker
        payload.append(Data("MEDIA-LAB-SIGSEGV".utf8))
        let poison = try encrypted.write(payload, name: "fault.webm")
        report["encrypted_inputs_verified"] = true
        defer { try? FileManager.default.removeItem(at: poison) }
        let service = "org.telegram.MediaDecodeLab.FaultService"
        let client = MediaDecodeClient(serviceName: service, recoveryServiceName: "org.telegram.MediaDecodeLab.FaultStandbyService", poisonFile: journal, onDisconnect: disconnects.append)
        let prewarmed = MediaLabReply<Bool>()
        client.prewarm(completion: prewarmed.finish)
        guard try prewarmed.wait() else { throw MediaLabFailure.message("Recovery services did not prewarm") }
        var streams: [MediaDecodeStream] = []
        defer { streams.forEach { $0.close() } }
        report["stage"] = "open healthy video"
        streams.append(try mediaLabRecoveryOpen(client, path: healthy, audio: false))
        report["stage"] = "open healthy audio"
        streams.append(try mediaLabRecoveryOpen(client, path: healthy, audio: !webmOnly))
        let traces = [MediaLabRecoveryTrace(), MediaLabRecoveryTrace()]
        report["stage"] = "create renderers"
        let sink = try MediaLabPlayback(videoCount: webmOnly ? 2 : 1, hasAudio: !webmOnly)
        var playbackFinished = false
        defer { if !playbackFinished { _ = sink.finish() } }
        for (index, pair) in zip(streams, traces).enumerated() {
            let (stream, trace) = pair
            stream.setStateHandler(trace.state)
            for frame in 0 ..< 3 {
                report["stage"] = "prime healthy \(index) frame \(frame)"
                guard let sample = try mediaLabRecoveryRead(stream) else { throw MediaLabFailure.message("Healthy stream ended before fault") }
                trace.append(sample)
                try sink.enqueue(webmOnly ? mediaLabWebMRenderedSample(sample) : sample, track: webmOnly ? index : 0, audio: !webmOnly && index == 1)
            }
        }
        let group = DispatchGroup()
        let started = DispatchGroup()
        for (index, pair) in zip(streams, traces).enumerated() {
            let (stream, trace) = pair
            group.enter()
            started.enter()
            Thread.detachNewThread {
                Thread.current.qualityOfService = .userInteractive
                started.leave()
                defer { group.leave() }
                do {
                    for _ in 0 ..< 10_000 {
                        guard let sample = try mediaLabRecoveryRead(stream) else { return }
                        trace.append(sample)
                        try sink.enqueue(webmOnly ? mediaLabWebMRenderedSample(sample) : sample, track: webmOnly ? index : 0, audio: !webmOnly && index == 1)
                    }
                    throw MediaLabFailure.message("Healthy recovery never reached EOF")
                } catch { trace.fail(error) }
            }
        }
        defer { _ = group.wait(timeout: .now() + 30) }
        guard started.wait(timeout: .now() + 5) == .success else { throw MediaLabFailure.message("Healthy streams did not start") }
        report["concurrent_healthy_streams"] = 2
        report["stage"] = "open culprit"
        let bad = try mediaLabRecoveryOpen(client, path: poison.path, audio: false)
        defer { bad.close() }
        bad.setStateHandler { _ in }
        report["stage"] = "faulting read"
        do {
            for _ in 0 ..< 4 { _ = try mediaLabRecoveryRead(bad) }
            throw MediaLabFailure.message("Native decoder did not fault; fault-injection helper is missing")
        } catch MediaDecodeError.poisoned { report["native_decoder_fault"] = true }
        do {
            _ = try mediaLabRecoveryRead(bad)
            report["culprit_terminal"] = false
        } catch MediaDecodeError.poisoned { report["culprit_terminal"] = true }
        report["stage"] = "healthy recovery"
        guard group.wait(timeout: .now() + 30) == .success else { throw MediaLabFailure.message("Healthy streams did not recover") }
        let playback = sink.finish()
        playbackFinished = true
        report["healthy_playback"] = playback
        report["healthy_playback_uninterrupted"] = playback["scheduled"] as? Bool == true && playback["audio_underruns"] as? Int == 0 && playback["video_stalls"] as? Int == 0 && (webmOnly || (playback["audio_samples"] as? Int ?? 0) > 0) && (playback["video_frames"] as? Int ?? 0) > 0
        if webmOnly { report["healthy_video_playback_uninterrupted"] = report["healthy_playback_uninterrupted"] }
        let snapshots = traces.map { $0.snapshot() }
        report["healthy_recovered"] = snapshots.allSatisfy { $0.0 && $0.2 == nil }
        for (index, field) in ["video_timing_matches", "audio_timing_matches"].enumerated() {
            let samples = snapshots[index].1
            report[field] = samples.count == baseline[index].count && zip(samples, baseline[index]).allSatisfy { $0.matches($1) }
        }
        report["audio_pcm_matches"] = snapshots[1].1.count == baseline[1].count && zip(snapshots[1].1, baseline[1]).allSatisfy { $0.pcm != nil && $0.pcm == $1.pcm }
        report["stage"] = "poison persistence"
        report["reopen_poisoned"] = try mediaLabRecoveryPoisoned(client, path: poison.path)
        let restarted = MediaDecodeClient(serviceName: service, poisonFile: journal)
        report["poison_survives_restart"] = try mediaLabRecoveryPoisoned(restarted, path: poison.path)
        let reencryption = try MediaLabEncryptedFixtures(directory: output.appendingPathComponent("reencrypted-" + UUID().uuidString))
        defer { withExtendedLifetime(reencryption) {} }
        let downloadedAgain = try reencryption.write(payload, name: "redownload.webm")
        guard try Data(contentsOf: poison) != Data(contentsOf: downloadedAgain) else { throw MediaLabFailure.message("Quarantine control reused the encryption envelope") }
        report["reencrypted_poisoned"] = try mediaLabRecoveryPoisoned(restarted, path: downloadedAgain.path)
        _ = try reencryption.write(sticker, name: "redownload.webm")
        let changed = try mediaLabRecoveryOpen(restarted, path: downloadedAgain.path, audio: false)
        defer { changed.close() }
        report["changed_payload_not_poisoned"] = try mediaLabRecoveryRead(changed) != nil
        for audio in [false, !webmOnly] {
            let healthyStream = try mediaLabRecoveryOpen(restarted, path: healthy, audio: audio)
            healthyStream.close()
        }
        report["healthy_reopen_after_restart"] = true
        if webmOnly {
            report["video_timing_matches"] = snapshots.enumerated().allSatisfy { index, snapshot in
                snapshot.1.count == baseline[index].count && zip(snapshot.1, baseline[index]).allSatisfy { $0.matches($1) }
            }
            report["stage"] = "plaintext quarantine migration"
            let plain = encrypted.directory.appendingPathComponent("migration.webm")
            try payload.write(to: plain)
            defer { try? FileManager.default.removeItem(at: plain) }
            report["plaintext_redownload_poisoned"] = try mediaLabRecoveryPoisoned(restarted, path: plain.path)
            let migrationJournal = output.appendingPathComponent("migration-poison-\(UUID().uuidString).json")
            let migrationClient = MediaDecodeClient(serviceName: service, poisonFile: migrationJournal, onDisconnect: disconnects.append)
            let plainStream = try mediaLabRecoveryOpen(migrationClient, path: plain.path, audio: false)
            defer { plainStream.close() }
            do {
                for _ in 0 ..< 4 { _ = try mediaLabRecoveryRead(plainStream) }
                throw MediaLabFailure.message("Plaintext native decoder did not fault")
            } catch MediaDecodeError.poisoned {}
            _ = try encrypted.write(payload, name: "migration.webm")
            let migrationRestarted = MediaDecodeClient(serviceName: service, poisonFile: migrationJournal)
            report["plaintext_migration_poisoned"] = try mediaLabRecoveryPoisoned(migrationClient, path: plain.path) && mediaLabRecoveryPoisoned(migrationRestarted, path: plain.path)
            report["stage"] = "complete"
            report["disconnects"] = disconnects.snapshot()
            return report
        }
        report["stage"] = "seek after recovery"
        var seekMatches = true
        var syncError = playback["av_sync_error_ms"] as? Double ?? .infinity
        for seconds in [0.25, 1.6, 0.2] {
            let target = CMTime(seconds: seconds, preferredTimescale: 44100)
            var offsets: [Double] = []
            for (index, stream) in streams.enumerated() {
                let reply = MediaLabReply<Bool>()
                stream.seek(to: target, completion: reply.finish)
                guard try reply.wait(), let sample = try mediaLabRecoveryRead(stream),
                      let expected = baseline[index].first(where: { CMTimeAdd($0.pts, $0.duration) > target }) else { throw MediaLabFailure.message("Seek after recovery failed") }
                let actual = MediaLabRecoverySample(sample)
                let expectedPTS: CMTime
                let expectedEnd = CMTimeAdd(expected.pts, expected.duration)
                if index == 1, expected.pts < target {
                    let trim = CMTimeConvertScale(CMTimeSubtract(target, expected.pts), timescale: 44100, method: .roundTowardPositiveInfinity)
                    expectedPTS = CMTimeAdd(expected.pts, trim)
                } else {
                    expectedPTS = expected.pts
                }
                let error = CMTimeSubtract(actual.pts, expectedPTS).seconds
                offsets.append(error)
                seekMatches = seekMatches && abs(error) <= 1.0 / 44100 && abs(CMTimeSubtract(CMTimeAdd(actual.pts, actual.duration), expectedEnd).seconds) <= 1.0 / 44100
            }
            syncError = max(syncError, abs(offsets[0] - offsets[1]) * 1000)
        }
        report["seek_timing_matches"] = seekMatches
        report["av_sync_error_ms"] = syncError
        report["stage"] = "complete"
    } catch {
        report["error"] = "\(report["stage"] as? String ?? "unknown"): \(error)"
    }
    report["disconnects"] = disconnects.snapshot()
    return report
}
