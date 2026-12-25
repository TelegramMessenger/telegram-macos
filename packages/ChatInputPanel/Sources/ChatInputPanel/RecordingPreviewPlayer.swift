import Foundation
import FoundationUtils
import LoomUI
import PlatformServices
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramMedia
import MediaRecorder

final class RecordingPreviewPlayer {
    private let player: MediaPlayer
    private let statusDisposable = MetaDisposable()
    private var status: MediaPlayerStatus?
    private var progressAnimator: LoomFrameLink?
    private var trimRange: Range<Double>

    private(set) var position: Double
    private(set) var isPlaying: Bool = false

    var onUpdate: (() -> Void)?

    init(postbox: Postbox, preview: ChatRecordingPreviewData, trimRange: Range<Double>) {
        self.trimRange = trimRange
        self.position = trimRange.lowerBound

        let resource = LocalFileReferenceMediaResource(localFilePath: preview.path, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: false, size: fileSize(preview.path))
        self.player = MediaPlayer(postbox: postbox, userLocation: .other, userContentType: preview.waveform == nil ? .video : .audio, reference: .standalone(resource: resource), streamable: false, video: false, preferSoftwareDecoding: false, enableSound: true, fetchAutomatically: true)

        player.actionAtEnd = .action { [weak self] in
            Queue.mainQueue().async { self?.restartFromTrimStart() }
        }

        let animator = LoomScreenFrames.shared.link(maxFps: 30, paused: true, { [weak self] _ in self?.updateProgress() })
        animator.isPaused = true
        self.progressAnimator = animator

        statusDisposable.set((player.status |> deliverOnMainQueue).start(next: { [weak self] status in self?.apply(status) }))
    }

    deinit {
        statusDisposable.dispose()
        progressAnimator?.isPaused = true
        player.pause()
    }

    func toggle() {
        if isPlaying {
            player.pause()
        } else {
            if position >= trimRange.upperBound - 0.05 || position < trimRange.lowerBound {
                player.seek(timestamp: trimRange.lowerBound)
            }
            player.play()
        }
    }

    func seek(to value: Double) {
        position = clampedToTrim(value)
        status = nil
        player.seek(timestamp: position)
        onUpdate?()
    }

    func updateTrim(_ range: Range<Double>, updatedEnd: Bool, applied: Bool) {
        trimRange = range
        if applied {
            seek(to: updatedEnd ? max(range.lowerBound, range.upperBound - 1.0) : range.lowerBound)
        } else if position < range.lowerBound || position > range.upperBound {
            seek(to: range.lowerBound)
        } else {
            onUpdate?()
        }
    }

    private func clampedToTrim(_ value: Double) -> Double { min(trimRange.upperBound, max(trimRange.lowerBound, value)) }

    private func apply(_ status: MediaPlayerStatus) {
        self.status = status
        switch status.status {
        case .playing: isPlaying = true
        case let .buffering(_, whilePlaying): isPlaying = whilePlaying
        default: isPlaying = false
        }
        progressAnimator?.isPaused = !isPlaying
        updateProgress()
    }

    private func updateProgress() {
        var position = self.position
        if let status {
            if isPlaying, status.generationTimestamp > 0 {
                position = status.timestamp + max(0.0, PlatformClock.now - status.generationTimestamp) * status.baseRate
            } else {
                position = status.timestamp
            }
        }
        if isPlaying, position >= trimRange.upperBound { return restartFromTrimStart() }
        self.position = clampedToTrim(position)
        onUpdate?()
    }

    private func restartFromTrimStart() {
        player.pause()
        status = nil
        player.seek(timestamp: trimRange.lowerBound)
        isPlaying = false
        progressAnimator?.isPaused = true
        position = trimRange.lowerBound
        onUpdate?()
    }
}
