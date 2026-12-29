import Foundation
import MediaPlayerCore
import TelegramCore

public struct APPlaybackState: Equatable {
    public enum Status { case playing, paused, waiting, stopped }
    public enum RepeatState: String { case none, circle, one }
    public enum OrderState: String { case normal, reversed, random }
    public internal(set) var status: Status = .waiting
    public internal(set) var repeatState: RepeatState = .none
    public internal(set) var orderState: OrderState = .normal
    public internal(set) var volume: Float = 1
    public internal(set) var baseRate: Double = 1
}

struct APPlayback {
    enum Kind { case music, voice, profile, single }
    struct Track: Equatable {
        let id: APEntryId
        let resource: EngineMediaResource.Id
    }
    enum Event {
        case start, cleanup, playlist([Track], preferred: Int?, updated: Bool, selecting: Bool = false)
        case select(Int), play, pause, step(forward: Bool), ended, stop, complete, closed
        case authorized(UUID, Bool, MediaPlayerStatus?), order(APPlaybackState.OrderState), cycleRepeat(oneFirst: Bool), rate(Double), volume(Float)
        case status(MediaPlayerStatus), seek(Double), tick(MediaPlayerStatus, Double), fetching(Float), fetched
    }
    enum Notice { case state, changed, refresh, stopped, completed, timebase }
    enum Effect {
        case subscribe, unsubscribe, ready, detach, bind, authorize(UUID), open, resume, pause, rate, volume, observe, mark
        case notify(Notice), close, finish, advance(Int)
        case display(APState), timer(MediaPlayerStatus?), seek(Double), prefetch([Int])
    }
    private enum Phase: Equatable {
        case waiting, opening(UUID), playing, paused, resuming(UUID), stopped, completing
        var status: APPlaybackState.Status {
            switch self {
            case .waiting: return .waiting
            case .playing: return .playing
            case .paused, .resuming: return .paused
            case .opening, .stopped, .completing: return .stopped
            }
        }
    }

    let kind: Kind
    private var phase: Phase = .waiting { didSet { state.status = phase.status } }
    private(set) var state: APPlaybackState
    private(set) var session: UUID?
    private(set) var position: MediaPlayerStatus?
    private(set) var current: Int?
    private var tracks: [Track] = []
    private var played: [APEntryId] = []
    private(set) var subscription: UUID?
    private var started = false

    init(kind: Kind, rate: Double, volume: Float) {
        self.kind = kind
        state = APPlaybackState(volume: volume, baseRate: rate)
    }

    var nextEnabled: Bool { kind == .voice ? (current ?? 0) > 0 : tracks.count > 1 }
    var prevEnabled: Bool { kind == .voice ? (current ?? 0) < tracks.count - 1 : tracks.count > 1 }

    private mutating func step(forward: Bool, choice: Int) -> Int? {
        guard forward ? nextEnabled : prevEnabled, let current else { return nil }
        if state.orderState != .random {
            let delta = (state.orderState == .normal) == forward ? -1 : 1
            return (current + delta + tracks.count) % tracks.count
        }
        while !forward, let last = played.popLast() { if let index = tracks.firstIndex(where: { $0.id == last }) { return index } }
        let others = tracks.indices.filter { $0 != current }
        let history = Set(played)
        var candidates = others.filter { !history.contains(tracks[$0].id) }
        if candidates.isEmpty {
            played.removeAll()
            candidates = others
        }
        if forward { played.append(tracks[current].id) }
        return candidates[choice % candidates.count]
    }

    private mutating func select(_ index: Int, _ request: UUID) -> [Effect] {
        let effects = stop(request)
        current = index
        phase = .opening(request)
        return effects + [.bind, .authorize(request)]
    }

    private mutating func replace(_ list: [Track], preferred: Int?, updated: Bool, selecting: Bool, request: UUID, choice: Int) -> [Effect] {
        let previous = tracks
        tracks = list
        if !started {
            current = nil
            played.removeAll()
            started = kind != .profile || !list.isEmpty
            guard !list.isEmpty else { return [] }
            return select(preferred ?? (kind == .profile ? list.count - 1 : 0), request)
        }
        let ids = Set(list.map(\.id))
        if selecting, let preferred, list.indices.contains(preferred) { return select(preferred, request) }
        guard let current else { return [] }
        let old = previous[current]
        if let index = list.firstIndex(where: { $0.id == old.id }) {
            self.current = index
            if list[index] != old {
                return phase == .playing ? select(index, request) : complete(request)
            }
            return updated || current != index || previous.count != list.count ? [.notify(.refresh)] : []
        }
        self.current = nil
        guard phase == .playing, !list.isEmpty else { return complete(request) }
        if state.orderState == .random { return select(choice % list.count, request) }
        let normal = state.orderState == .normal
        let neighbors = normal ? Array(previous[..<current].reversed()) : Array(previous.dropFirst(current + 1))
        if let next = neighbors.first(where: { ids.contains($0.id) }), let index = list.firstIndex(where: { $0.id == next.id }) {
            return select(index, request)
        }
        return state.repeatState == .circle ? select(normal ? list.count - 1 : 0, request) : complete(request)
    }

    private mutating func complete(_ request: UUID) -> [Effect] {
        guard phase != .completing else { return [] }
        session = request
        position = nil
        phase = .completing
        subscription = nil
        return [.unsubscribe, .detach, .notify(.completed), .close]
    }

    mutating func reduce(_ event: Event, from source: UUID?, request: UUID, choice: Int) -> [Effect]? {
        if case .playlist = event {
            guard let source, source == subscription else { return nil }
        } else if let source, source != session { return nil }
        switch event {
        case .start:
            guard subscription == nil || kind == .single else { return [] }
            subscription = request
            started = false
            return [.subscribe]
        case .cleanup:
            subscription = nil
            return [.unsubscribe] + (phase == .completing ? [] : stop(request)) + [.close]
        case let .playlist(list, preferred, updated, selecting):
            let ready = !started || kind == .profile
            let effects = replace(list, preferred: preferred, updated: updated, selecting: selecting, request: request, choice: choice)
            return ready && kind != .single ? effects + [.ready] : effects
        case let .select(index):
            guard tracks.indices.contains(index) else { return nil }
            return select(index, request)
        case let .step(forward):
            guard let index = step(forward: forward, choice: choice) else { return nil }
            return select(index, request)
        case .play:
            guard let current else { return nil }
            if phase == .stopped || phase == .completing { return select(current, request) }
            guard phase == .paused else { return nil }
            phase = .resuming(request)
            return [.authorize(request)]
        case let .authorized(token, allowed, initial):
            guard phase == .opening(token) || phase == .resuming(token) else { return nil }
            let resume = phase == .resuming(token)
            guard allowed else {
                phase = .stopped
                return resume ? [.notify(.state)] : []
            }
            phase = .playing
            if resume { return [.resume, .notify(.state)] }
            position = initial
            return [.open, .notify(.state), .observe] + (kind == .voice ? [.mark] : []) + [.notify(.changed)]
        case .pause:
            guard phase == .playing else { return nil }
            phase = .paused
            return [.pause, .notify(.state)]
        case .ended:
            return end(request, choice: choice, failed: false)
        case .stop:
            guard phase != .completing else { return [] }
            if !started { subscription = nil }
            return (started ? [] : [.unsubscribe]) + stop(request)
        case .complete: return complete(request)
        case .closed:
            phase = .stopped
            return []
        case let .order(mode):
            played.removeAll()
            state.orderState = mode
            return [.notify(.state)]
        case let .cycleRepeat(oneFirst):
            let (first, second): (APPlaybackState.RepeatState, APPlaybackState.RepeatState) = oneFirst ? (.one, .circle) : (.circle, .one)
            state.repeatState = state.repeatState == .none ? first : (state.repeatState == first ? second : .none)
            return [.notify(.state)]
        case let .rate(value):
            guard value != state.baseRate else { return [] }
            state.baseRate = value
            return [.rate, .notify(.state)]
        case let .volume(value):
            guard value != state.volume else { return [] }
            state.volume = value
            return [.volume, .notify(.state)]
        case let .status(value):
            if value.isFailed { return end(request, choice: choice, failed: true) }
            let status = value.withUpdatedDuration(max(value.duration, position?.duration ?? 0))
            position = status
            let interpolate = status.status == .playing && status.timestamp.isFinite && status.duration.isFinite && status.duration > 0
                && status.baseRate.isFinite && status.baseRate > 0 && status.generationTimestamp.isFinite && status.generationTimestamp > 0
            return [.timer(interpolate ? status : nil), .display(status.audioState)]
        case let .tick(status, time):
            guard position == status else { return nil }
            let value = status.timestamp + max(0, time - status.generationTimestamp) * status.baseRate
            guard value.isFinite else { return nil }
            return [.display(status.withUpdatedTimestamp(min(status.duration, max(0, value))).audioState)]
        case let .seek(value):
            guard phase != .stopped, let status = position, value.isFinite, status.duration.isFinite, status.duration > 0 else { return nil }
            let seconds = min(status.duration, max(0, value))
            position = apItemStatusAfterSeek(status, progress: seconds / status.duration)
            return [.timer(nil), .seek(seconds), .notify(.refresh)]
        case let .fetching(progress): return [.display(.fetching(progress))]
        case .fetched:
            guard let current else { return nil }
            return [.prefetch([current - 1, current + 1].filter(tracks.indices.contains))]
        }
    }

    private mutating func end(_ request: UUID, choice: Int, failed: Bool) -> [Effect]? {
        guard let current else { return nil }
        if failed && phase != .playing { return stop(request) + [.finish] }
        let end: Bool
        switch state.orderState {
        case .normal: end = current == 0
        case .reversed: end = current == tracks.count - 1
        case .random:
            let history = Set(played)
            end = tracks.indices.allSatisfy { $0 == current || history.contains(tracks[$0].id) }
        }
        if !failed, kind == .profile, state.repeatState == .none, end || !nextEnabled {
            phase = .paused
            return [.notify(.state)]
        }
        let next: Effect
        switch failed ? APPlaybackState.RepeatState.none : state.repeatState {
        case .one: next = .advance(current)
        case .circle: next = .advance(step(forward: true, choice: choice) ?? current)
        case .none: next = end ? .finish : step(forward: true, choice: choice).map(Effect.advance) ?? .finish
        }
        return stop(request) + [next]
    }

    private mutating func stop(_ request: UUID) -> [Effect] {
        let notify = session != nil && state.status != .stopped
        session = request
        position = nil
        phase = .stopped
        return [.detach] + (notify ? [.notify(.state)] : []) + [.notify(.stopped)]
    }
}
