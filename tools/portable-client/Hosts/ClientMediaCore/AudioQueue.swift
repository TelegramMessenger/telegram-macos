import Foundation
import MediaPlayerCore
import Postbox

public protocol AudioQueueOutput: AnyObject {
    func open(_ track: AudioQueue.Track, session: UUID)
    func close()
    func resume()
    func pause()
    func seek(_ seconds: Double)
    func adjust(rate: Double, volume: Float)
    func consume(_ track: AudioQueue.Track)
    func changed()
    func finished()
}

public final class AudioQueue {
    public struct Track: Equatable {
        public let id: AnyHashable
        public let resource: MediaResourceId

        public init(id: AnyHashable, resource: MediaResourceId) { (self.id, self.resource) = (id, resource) }
    }

    private weak var output: AudioQueueOutput?
    private var model: APPlayback
    private var isListed = false
    public private(set) var tracks: [Track]

    public init(_ track: Track, isVoice: Bool, rate: Double, volume: Float, output: AudioQueueOutput) {
        (self.output, tracks) = (output, [track])
        model = APPlayback(kind: isVoice ? .voice : .music, rate: rate, volume: volume)
    }

    public var state: APPlaybackState { model.state }
    public var track: Track? { model.current.map { tracks[$0] } }
    public var isVoice: Bool { model.kind == .voice }
    public var hasNext: Bool { model.nextEnabled }
    public var hasPrevious: Bool { model.prevEnabled }

    public func start() {
        send(.start)
        send(.playlist(entries, preferred: 0, updated: false), from: model.subscription)
    }

    public func replace(_ list: [Track]) {
        guard model.subscription != nil, let track, isListed || list.contains(where: { $0.id == track.id }) else { return }
        (tracks, isListed) = (list, true)
        send(.playlist(entries, preferred: nil, updated: true), from: model.subscription)
    }

    @discardableResult public func toggle() -> Bool { send(state.status == .playing ? .pause : .play) }
    @discardableResult public func pause() -> Bool { send(.pause) }
    @discardableResult public func step(forward: Bool) -> Bool { send(.step(forward: forward)) }
    @discardableResult public func select(_ id: AnyHashable) -> Bool { tracks.firstIndex { $0.id == id }.map { send(.select($0)) } ?? false }
    @discardableResult public func seek(_ seconds: Double) -> Bool { send(.seek(seconds)) }
    public func cycleRepeat() { send(.cycleRepeat(oneFirst: false)) }
    public func rate(_ rate: Double) { send(.rate(rate)) }
    public func volume(_ volume: Float) { send(.volume(volume)) }
    public func close() { send(.cleanup) }

    public func report(position: Double, duration: Double, isPlaying: Bool, session: UUID) {
        let status = MediaPlayerStatus(generationTimestamp: 0, duration: duration, dimensions: .zero, timestamp: position, baseRate: state.baseRate, volume: state.volume, seekId: 0, status: isPlaying ? .playing : .paused)
        send(.status(status), from: session)
    }

    public func ended(session: UUID) { send(.ended, from: session) }

    private var entries: [APPlayback.Track] { tracks.map { APPlayback.Track(id: .id($0.id), resource: $0.resource) } }

    @discardableResult private func send(_ event: APPlayback.Event, from source: UUID? = nil) -> Bool {
        guard let effects = model.reduce(event, from: source, request: UUID(), choice: 0) else { return false }
        let session = model.session
        for effect in effects where model.session == session { apply(effect, session: session) }
        return true
    }

    private func apply(_ effect: APPlayback.Effect, session: UUID?) {
        switch effect {
        case .detach: output?.close()
        case let .authorize(token): send(.authorized(token, true, nil), from: session)
        case .open: if let track, let session { output?.open(track, session: session) }
        case .mark: if let track { output?.consume(track) }
        case .resume: output?.resume()
        case .pause: output?.pause()
        case .rate, .volume: output?.adjust(rate: state.baseRate, volume: state.volume)
        case let .seek(seconds): output?.seek(seconds)
        case .display, .notify(.state), .notify(.changed), .notify(.refresh): output?.changed()
        case let .advance(index): send(.select(index))
        case .finish: send(.complete)
        case .close:
            send(.closed, from: session)
            output?.finished()
        case .subscribe, .unsubscribe, .ready, .bind, .observe, .timer, .prefetch, .notify: break
        }
    }
}
