import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramContext
import MediaPlayerCore
import RangeSet

public protocol SharedAudioPlayer: AnyObject {
    var inlineAudioController: Signal<APController?, NoError> { get }
    func getAudioPlayer() -> APController?
    func show(_ controller: APController, attachVisible: ((APController) -> Void)?)
    func endInlinePlayer(animated: Bool)
}

public protocol APDelegate: AnyObject {
    func songDidChanged(song: APSongItem, for controller: APController, animated: Bool)
    func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool)
    func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool)
    func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool)
    func audioDidCompleteQueue(for controller: APController, animated: Bool)
    func playbackDidChange(for controller: APController, animated: Bool)
}

public extension APDelegate {
    func songDidChanged(song: APSongItem, for controller: APController, animated: Bool) { playbackDidChange(for: controller, animated: animated) }
    func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) { playbackDidChange(for: controller, animated: animated) }
    func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) { playbackDidChange(for: controller, animated: animated) }
    func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) { playbackDidChange(for: controller, animated: animated) }
    func audioDidCompleteQueue(for controller: APController, animated: Bool) { playbackDidChange(for: controller, animated: animated) }
    func playbackDidChange(for controller: APController, animated: Bool) {}
}

public class APController: Equatable {
    public static func == (lhs: APController, rhs: APController) -> Bool { lhs === rhs }

    public static func current(_ context: (any AccountContextProtocol)?) -> APController? {
        shared(context)?.getAudioPlayer()
    }
    public static func shared(_ context: (any AccountContextProtocol)?) -> (any SharedAudioPlayer)? { context?.sharedContext as? any SharedAudioPlayer }
    public static func playOrToggle(_ message: EngineRawMessage, in context: any AccountContextProtocol, make: () -> APController) -> APController? {
        if let player = current(context), player.currentSong?.entry.isEqual(to: message) == true {
            _ = player.playOrPause()
            return nil
        }
        let player = make()
        player.show()
        return player
    }
    public func show(attachVisible: ((APController) -> Void)? = nil) { Self.shared(context)?.show(self, attachVisible: attachVisible) }
    public typealias State = APPlaybackState
    public let context: any AccountContextProtocol
    public var account: Account { context.account }
    public let ready = Promise<Bool>()
    public var messageFilter: ((EngineRawMessage) -> Bool)?
    public private(set) var currentState: ProfileSavedMusicContext.State?
    public private(set) var timebase: MediaPlayerClock?
    private let source: APPlaylistSource
    private let streamable: Bool
    private let center = MediaPlaybackControlCenter()
    private let playlist = MetaDisposable(), observation = MetaDisposable(), consumption = MetaDisposable()
    private let players = Promise<MediaPlayer?>(nil)
    private let ranges = Promise<(RangeSet<Int64>, Int64)?>()
    private let moved = ValuePipe<EngineMessage.Index>()
    private var listeners: [(target: Weak<AnyObject>, progressFrom: TimeInterval)] = []
    private var items: [APSongItem] = []
    private var song: APSongItem?
    private var adapter: APPlayerAdapter?
    private var pending: (load: MetaDisposable, end: UUID?)?
    private var model: APPlayback

    public var playbackPlayer: Signal<MediaPlayer?, NoError> { players.get() }
    public var bufferingStatus: Signal<(RangeSet<Int64>, Int64)?, NoError> { ranges.get() }
    public var state: State { model.state }
    public var currentSong: APSongItem? { model.current.map { items[$0] } ?? items.first }
    public var nextEnabled: Bool { model.nextEnabled }
    public var prevEnabled: Bool { model.prevEnabled }
    public var canMakeRepeat: Bool { self is APChatMusicController || model.kind == .profile }
    public var onCompletion: (() -> Void)?
    public var isPlaying: Bool { if case .playing = currentSong?.state { return true } else { return false } }
    public var duration: TimeInterval {
        switch currentSong?.state {
        case let .paused(_, length, _), let .playing(_, length, _): return length
        default: return 0
        }
    }
    public var baseRate: Double {
        get { state.baseRate }
        set { send(.rate(newValue)) }
    }
    public var volume: Float {
        get { state.volume }
        set { send(.volume(newValue)) }
    }

    init(context: any AccountContextProtocol, source: APPlaylistSource, streamable: Bool, baseRate: Double, volume: Float) {
        self.context = context
        self.source = source
        self.streamable = streamable
        model = APPlayback(kind: source.kind, rate: baseRate, volume: volume)
        center.play = { [weak self] in self?.play() ?? false }
        center.pause = { [weak self] in self?.pause() ?? false }
        center.togglePlayPause = { [weak self] in self?.playOrPause() ?? false }
        center.nextTrack = { [weak self] in self?.next() ?? false }
        center.prevTrack = { [weak self] in self?.prev() ?? false }
        center.seek = { [weak self] in self?.set(seek: $0) ?? false }
        center.restoreNowPlaying = { [weak self] in self?.publish() ?? false }
        if case let .single(wrapper) = source { items = [APSongItem(.single(wrapper), account)] }
    }

    public func start() { send(.start) }

    public func playFromPlaylist(_ track: EngineRawMessage, original: EngineMessage.Index) {
        guard let file = audioMessageFile(track), !select({ $0.isEqual(to: track.id) && $0.file?.fileId == file.fileId }),
              case let .chat(location, false, _, messages, false) = source, messages.isEmpty else { return }
        subscribe(.chat(location, isScheduled: false, EngineMessage.Index(track), [], voice: false), selection: (original, file.fileId))
    }

    private func subscribe(_ source: APPlaylistSource, selection: (anchor: EngineMessage.Index, file: EngineMedia.Id)? = nil) {
        guard let id = model.subscription else { return }
        if model.kind == .single {
            ready.set(.single(true))
            if model.subscription == id { receive(items, preferred: 0, updated: false, from: id) }
            return
        }
        let subscription = MetaDisposable()
        var pick = selection
        if pick != nil {
            pending?.load.dispose()
            pending = (subscription, pending?.end)
        } else { playlist.set(subscription) }
        subscription.set(source.snapshots(account: account, filter: messageFilter, moved: moved.signal(), original: selection?.anchor).start(next: { [weak self, weak subscription] snapshot in
            guard let self, let subscription, self.model.subscription == id else { return }
            let select = pick != nil
            if let target = pick {
                guard let pending = self.pending, pending.load === subscription else { return }
                self.pending = nil
                guard Self.current(self.context) === self else { return subscription.dispose() }
                guard let index = snapshot.preferred, snapshot.items[index].mediaFile?.fileId == target.file else {
                    if let end = pending.end { self.send(.ended, from: end) }
                    return subscription.dispose()
                }
                pick = nil
                self.playlist.set(subscription)
            }
            self.currentState = snapshot.profile
            self.receive(snapshot.items, preferred: snapshot.preferred, updated: snapshot.updated, from: id, selecting: select)
        }))
    }

    private func receive(_ list: [APSongItem], preferred: Int?, updated: Bool, from id: UUID, selecting: Bool = false) {
        items = list
        var refreshed = updated
        if let song, let index = items.firstIndex(where: { $0.stableId == song.stableId }),
           song !== items[index], song.resource.id == items[index].resource.id {
            song.updateMetadata(from: items[index])
            items[index] = song
            refreshed = true
        }
        let tracks = items.map { APPlayback.Track(id: $0.stableId, resource: EngineMediaResource.Id($0.resource.id)) }
        send(.playlist(tracks, preferred: preferred, updated: refreshed, selecting: selecting), from: id)
    }

    @discardableResult private func send(_ event: APPlayback.Event, from source: UUID? = nil) -> Bool {
        let request: UUID
        switch event {
        case let .status(status): request = status.isFailed ? UUID() : source ?? UUID()
        case .fetching, .fetched: request = source ?? UUID()
        // A row pressed just before the song ends wins unless that row went away.
        case .ended where pending != nil && source == model.session:
            pending?.end = source
            return true
        default: request = UUID()
        }
        guard let effects = model.reduce(event, from: source, request: request, choice: Int.random(in: 0..<Int.max)) else { return false }
        let session = model.session
        for effect in effects {
            if case .ready = effect {
                guard model.subscription == source else { continue }
            } else if model.session != session { continue }
            apply(effect, session: session)
        }
        return true
    }

    private func apply(_ effect: APPlayback.Effect, session: UUID?) {
        let forward: (APPlayback.Event) -> Void = { [weak self] event in self?.send(event, from: session) }
        switch effect {
        case .detach, .unsubscribe, .authorize, .pause, .seek:
            pending?.load.dispose()
            pending = nil
        default: break
        }
        switch effect {
        case .subscribe: subscribe(source)
        case .unsubscribe: playlist.set(nil)
        case .ready: ready.set(.single(true))
        case .detach:
            let old = adapter
            adapter = nil
            players.set(.single(nil))
            old?.stop()
            guard model.session == session else { return }
            observation.set(nil)
            timebase = nil
            ranges.set(.single(nil))
            if model.session == session { song?.state = .stoped }
        case .bind:
            song = currentSong
            guard let song else { return }
            let subscription = MetaDisposable()
            observation.set(subscription)
            subscription.set((song.stateValue |> distinctUntilChanged(isEqual: { $0.state == $1.state })).start(next: { [weak self] change in
                guard let self, self.model.session == session else { return }
                self.notify(.state, interpolatedTime: change.interpolatedTime)
            }))
            if case let .song(message) = song.entry { moved.putNext(EngineMessage.Index(message)) }
        case let .authorize(token):
            let initial = song?.status
            guard let file = song?.mediaFile else { return forward(.authorized(token, true, initial)) }
            confirmLockdownFileAction(file, for: context.hostWindow, scope: .extended, title: L.lockdown.fileActionsPlayRiskyFileTitle, information: L.lockdown.fileActionsPlayRiskyFileInfo, action: L.lockdown.fileActionsPlayFile) {
                forward(.authorized(token, $0, initial))
            }
        case .open:
            guard let song else { return }
            let player = APPlayerAdapter(item: song, state: state, streamable: streamable, profile: model.kind == .profile) { forward(.ended) }
            adapter = player
            players.set(.single(player.player))
            if model.session == session { center.activate() }
        case .observe:
            guard let adapter else { return }
            if state.status == .playing { adapter.player.play() }
            adapter.observe(buffer: { [weak self] value in
                guard let self, self.model.session == session else { return }
                self.ranges.set(.single(value))
            }, timebase: { [weak self] value in
                guard let self, self.model.session == session else { return }
                self.timebase = value
                self.notify(.timebase)
            }, send: forward)
        case .mark:
            guard let song else { return }
            let request = MetaDisposable()
            consumption.set(request)
            guard model.session == session else { return }
            request.set(context.engine.messages.markMessageContentAsConsumedInteractively(messageId: song.entry.index.id).start())
        case .resume:
            center.activate()
            adapter?.player.play()
        case .pause: adapter?.player.pause()
        case .rate: adapter?.player.setBaseRate(baseRate)
        case .volume: adapter?.player.setVolume(volume)
        case let .notify(event): notify(event)
        case .close:
            listeners.removeAll()
            center.clearNowPlaying()
            forward(.closed)
        case .finish: complete()
        case let .advance(index): send(.select(index))
        case let .display(value):
            if let position = model.position { song?.status = position }
            song?.state = value
        case let .timer(moves): adapter?.interpolate(moves)
        case let .seek(seconds):
            guard let position = model.position else { return }
            adapter?.player.seek(timestamp: seconds)
            if model.session == session, model.position == position { song?.setProgress(seconds / position.duration) }
        case let .prefetch(indices): adapter?.prefetch(indices.map { items[$0] })
        }
    }

    private func notify(_ event: APPlayback.Notice, interpolatedTime: TimeInterval? = nil) {
        let session = model.session
        if event == .completed { onCompletion?() }
        for (listener, from) in listeners {
            guard model.session == session else { return }
            if let interpolatedTime, interpolatedTime < from { continue }
            guard let delegate = listener.value as? APDelegate else { continue }
            if event == .completed {
                delegate.audioDidCompleteQueue(for: self, animated: true)
                continue
            }
            guard let song else { return }
            switch event {
            case .state, .refresh: delegate.songDidChangedState(song: song, for: self, animated: event == .state)
            case .changed: delegate.songDidChanged(song: song, for: self, animated: true)
            case .stopped: delegate.songDidStopPlaying(song: song, for: self, animated: false)
            case .timebase: delegate.playerDidChangedTimebase(song: song, for: self, animated: true)
            case .completed: break
            }
        }
        if model.session == session, event == .state || event == .refresh || event == .changed { _ = publish() }
    }

    private func publish() -> Bool {
        guard let song else { return false }
        center.setupNowPlaying(song, account: account)
        center.updateControlsAvaiability(nextEnabled: nextEnabled, prevEnabled: prevEnabled)
        return true
    }
    public func notifyGlobalStateChanged(animated: Bool) { notify(animated ? .state : .refresh) }
    public func add(listener: AnyObject, progressFrom: TimeInterval = 0) {
        listeners.removeAll { $0.target.value == nil }
        if let index = listeners.firstIndex(where: { $0.target.value === listener }) { listeners[index].progressFrom = progressFrom }
        else { listeners.append((Weak(listener), progressFrom)) }
    }
    public func remove(listener: AnyObject) { listeners.removeAll { $0.target.value == nil || $0.target.value === listener } }
    public func setOrder(_ mode: State.OrderState) { send(.order(mode)) }
    public func nextRepeatState(oneFirst: Bool = false) { send(.cycleRepeat(oneFirst: oneFirst)) }
    public func play() -> Bool { send(.play) }
    public func pause() -> Bool { send(.pause) }
    @discardableResult public func next() -> Bool { send(.step(forward: true)) }
    @discardableResult public func prev() -> Bool { send(.step(forward: false)) }
    public func stop() { send(.stop) }
    public func complete() { send(.complete) }

    public func playOrPause() -> Bool {
        if song != nil { send(state.status == .playing ? .pause : .play) }
        return true
    }
    public func playOrPause(_ id: APSingleWrapper) -> Bool { select { $0.isEqual(to: id) } }
    public func playOrPause(_ id: EngineMessage.Id) -> Bool { select { $0.isEqual(to: id) } }
    public func playOrPause(profileFileId: EngineMedia.Id) -> Bool {
        select { if case let .savedMusic(reference, _) = $0 { reference.media.fileId == profileFileId } else { false } }
    }

    private func select(_ matches: (APEntry) -> Bool) -> Bool {
        guard let index = items.firstIndex(where: { matches($0.entry) }) else { return false }
        return model.current == index && song != nil ? playOrPause() : send(.select(index))
    }

    @discardableResult public func set(trackProgress: Float) -> Bool {
        guard trackProgress.isFinite, let duration = model.position?.duration else { return false }
        return set(seek: duration * Double(min(max(trackProgress, 0), 1)))
    }
    @discardableResult public func set(seek: TimeInterval) -> Bool { send(.seek(seek)) }

    public func cleanup() {
        listeners.removeAll()
        send(.cleanup)
    }

    deinit {
        pending?.load.dispose()
        playlist.dispose()
        consumption.dispose()
        observation.dispose()
    }
}
