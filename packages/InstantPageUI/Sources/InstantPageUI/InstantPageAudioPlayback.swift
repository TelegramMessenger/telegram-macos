import Cocoa
import AudioPlayerCore
import LoomCore
import Postbox
import RangeSet
import SwiftSignalKit
import TelegramContext
import TelegramCore
import InstantPageRendering

final class InstantPageAudioPlayback: NSObject, APDelegate {
    private let context: any AccountContextProtocol
    private var publish: ((Value) -> Void)?
    private var ownedController: APController?
    private weak var adoptedController: APController?
    private var published: Value?
    private var lastClock: Value = .null
    private var lastProgress = 0.0
    private var activeId: String?
    private var activeWrapper: APSingleWrapper?
    private var fetching: Double = 0
    private let buffering = MetaDisposable()

    init(context: any AccountContextProtocol) {
        self.context = context
        super.init()
    }

    deinit {
        releaseController()
    }

    static func wrapper(for media: InstantPageMedia) -> APSingleWrapper? {
        guard let file = media.media as? TelegramMediaFile else { return nil }
        return APSingleWrapper(resource: file.resource, name: nil, performer: nil, duration: file.duration, id: file.id ?? MediaId(namespace: 0, id: 0), file: file)
    }

    func attach(_ update: @escaping (Value) -> Void) {
        publish = update
        published = nil
        emit()
    }

    func sync(items: [String: InstantPageMedia]) {
        guard activeController == nil, !items.isEmpty, let global = InstantPageHooks.shared.audioPlayer(), let song = global.currentSong else { return }
        for (id, media) in items {
            if let wrapper = Self.wrapper(for: media), song.entry.isEqual(to: wrapper) {
                adopt(global, id: id, wrapper: wrapper, owned: false)
                break
            }
        }
    }

    func detach() {
        publish = nil
        published = nil
    }

    func toggle(id: String, media: InstantPageMedia) {
        if activeId == id, let controller = validController() {
            _ = controller.playOrPause()
            return
        }
        guard let wrapper = Self.wrapper(for: media) else { return }
        let audio = APSingleResourceController(context: context, wrapper: wrapper, streamable: true)
        adopt(audio, id: id, wrapper: wrapper, owned: true)
        audio.start()
    }

    func seek(id: String, progress: Double) {
        guard activeId == id, progress.isFinite, let controller = validController() else { return }
        _ = controller.set(trackProgress: Float(min(1, max(0, progress))))
    }

    private func adopt(_ controller: APController, id: String, wrapper: APSingleWrapper, owned: Bool) {
        releaseController()
        if owned {
            ownedController = controller
        } else {
            adoptedController = controller
        }
        activeId = id
        activeWrapper = wrapper
        buffering.set((controller.bufferingStatus |> deliverOnMainQueue).start(next: { [weak self] status in
            guard let self, let status else { return }
            self.updateFetching(status.0, status.1)
        }))
        controller.add(listener: self)
        emit()
    }

    private func releaseController() {
        buffering.set(nil)
        if let controller = activeController {
            controller.remove(listener: self)
            if ownedController != nil {
                controller.cleanup()
            }
        }
        ownedController = nil
        adoptedController = nil
        activeId = nil
        activeWrapper = nil
        fetching = 0
        lastClock = .null
        lastProgress = 0
    }

    private var activeController: APController? {
        ownedController ?? adoptedController
    }

    private func validController() -> APController? {
        if let ownedController {
            return ownedController
        }
        guard let adopted = adoptedController else {
            if activeId != nil {
                releaseController()
                emit()
            }
            return nil
        }
        guard InstantPageHooks.shared.audioPlayer() === adopted,
              let wrapper = activeWrapper, let song = adopted.currentSong, song.entry.isEqual(to: wrapper) else {
            releaseController()
            emit()
            return nil
        }
        return adopted
    }

    private func updateFetching(_ ranges: RangeSet<Int64>, _ size: Int64) {
        guard !ranges.isEmpty, size != 0 else { return }
        for range in ranges.ranges {
            var progress = Double(range.count) / Double(size)
            progress = progress == 1 ? 0 : progress
            fetching = progress
            break
        }
        emit()
    }

    private func emit() {
        guard let publish else { return }
        if ownedController == nil, activeId != nil, validController() == nil { return }
        let value = currentValue()
        guard published != value else { return }
        published = value
        publish(value)
    }

    private func currentValue() -> Value {
        guard let controller = activeController, let id = activeId else { return .null }
        var playing = false
        var progress = 0.0
        var clock: Value = .null
        if let song = controller.currentSong, let wrapper = activeWrapper, song.entry.isEqual(to: wrapper) {
            var duration = song.duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            switch song.state {
            case let .playing(_, playerDuration, fraction):
                playing = true
                if playerDuration.isFinite, playerDuration > 0 { duration = playerDuration }
                progress = fraction
            case let .paused(_, playerDuration, fraction):
                if playerDuration.isFinite, playerDuration > 0 { duration = playerDuration }
                progress = fraction
            case .waiting, .stoped, .fetching:
                break
            }
            let status = song.status
            if playing, controller.state.status == .playing, let duration,
               status.generationTimestamp.isFinite, status.generationTimestamp > 0,
               status.timestamp.isFinite, status.baseRate.isFinite, status.baseRate > 0 {
                clock = .record([
                    "duration": .double(duration),
                    "begin": .double(status.generationTimestamp),
                    "offset": .double(status.timestamp),
                    "speed": .double(status.baseRate),
                    "seek": .int(status.seekId)
                ])
            }
        }
        progress = progress.isFinite ? min(1, max(0, progress)) : 0
        if case .record = clock, clock == lastClock {
            progress = lastProgress
        }
        lastClock = clock
        lastProgress = progress
        return .record([
            "id": .string(id),
            "playing": .bool(playing),
            "progress": .double(progress),
            "clock": clock,
            "fetching": .double(fetching)
        ])
    }

    private func changed(for controller: APController) {
        guard activeController === controller else { return }
        emit()
    }

    func songDidChanged(song: APSongItem, for controller: APController, animated: Bool) {
        changed(for: controller)
    }

    func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) {
        changed(for: controller)
    }

    func songDidStartPlaying(song: APSongItem, for controller: APController, animated: Bool) {
        changed(for: controller)
    }

    func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) {
        guard activeController === controller else { return }
        buffering.set(nil)
        fetching = 0
        emit()
    }

    func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) {
        changed(for: controller)
    }

    func audioDidCompleteQueue(for controller: APController, animated: Bool) {
        changed(for: controller)
    }
}
