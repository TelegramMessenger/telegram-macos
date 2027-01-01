import Foundation
import LoomSignalBridge
import MediaPlayerCore
import PlatformServices
import RangeSet
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramRust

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
    public private(set) var timebase: MediaPlayerClock?
    private let source: APPlaylistSource
    private let streamable: Bool
    private let handle: UInt64
    private let center = MediaPlaybackControlCenter()
    private let playlist = MetaDisposable(), observation = MetaDisposable(), consumption = MetaDisposable()
    private let neighbors = MetaDisposable(), ticks = MetaDisposable()
    private let players = Promise<MediaPlayer?>(nil)
    private let ranges = Promise<(RangeSet<Int64>, Int64)?>()
    private let moved = ValuePipe<EngineMessage.Index>()
    private var listeners: [(target: Weak<AnyObject>, progressFrom: TimeInterval)] = []
    private var items: [APSongItem] = []
    private var song: APSongItem?
    private var mediaPlayer: MediaPlayer?
    private var playerSubscriptions: DisposableSet?
    private var pendingLoad: MetaDisposable?
    private var trackIds: [APEntryId: UInt64] = [:]
    private var resourceIds: [EngineMediaResource.Id: UInt64] = [:]
    private var session: UInt64 = 0
    private var subscription: UInt64 = 0
    private var currentIndex: Int?
    private var position: MediaPlayerStatus?

    public private(set) var state: State
    public private(set) var nextEnabled = false
    public private(set) var prevEnabled = false
    public var playbackPlayer: Signal<MediaPlayer?, NoError> { players.get() }
    public var bufferingStatus: Signal<(RangeSet<Int64>, Int64)?, NoError> { ranges.get() }
    public var currentSong: APSongItem? { currentIndex.map { items[$0] } ?? items.first }
    public var canMakeRepeat: Bool { self is APChatMusicController || source.kind == 2 }
    public var onCompletion: (() -> Void)?
    public var isPlaying: Bool { if case .playing = currentSong?.state { return true } else { return false } }
    public var baseRate: Double {
        get { state.baseRate }
        set { step(14) { $0.append(littleEndian: newValue.bitPattern) } }
    }
    public var volume: Float {
        get { state.volume }
        set { step(15) { $0.append(littleEndian: newValue.bitPattern) } }
    }

    init(context: any AccountContextProtocol, source: APPlaylistSource, streamable: Bool, baseRate: Double, volume: Float) {
        self.context = context
        self.source = source
        self.streamable = streamable
        state = State(volume: volume, baseRate: baseRate)
        var open: [UInt8] = [0, source.kind]
        open.append(littleEndian: baseRate.bitPattern)
        open.append(littleEndian: volume.bitPattern)
        guard let opened = telegram_audio_playback(0, open, open.count).object else { preconditionFailure() }
        handle = opened
        center.play = { [weak self] in self?.play() ?? false }
        center.pause = { [weak self] in self?.pause() ?? false }
        center.togglePlayPause = { [weak self] in self?.playOrPause() ?? false }
        center.nextTrack = { [weak self] in self?.next() ?? false }
        center.prevTrack = { [weak self] in self?.prev() ?? false }
        center.seek = { [weak self] in self?.set(seek: $0) ?? false }
        center.restoreNowPlaying = { [weak self] in self?.publish() ?? false }
        if case let .single(wrapper) = source { items = [APSongItem(.single(wrapper), account)] }
    }

    public func start() { step(0) }

    public func playFromPlaylist(_ track: EngineRawMessage, original: EngineMessage.Index) {
        guard let file = audioMessageFile(track), !select({ $0.isEqual(to: track.id) && $0.file?.fileId == file.fileId }),
              case let .chat(location, false, _, messages, false) = source, messages.isEmpty else { return }
        subscribe(.chat(location, isScheduled: false, EngineMessage.Index(track), [], voice: false), selection: (original, file.fileId))
    }

    private func subscribe(_ source: APPlaylistSource, selection: (anchor: EngineMessage.Index, file: EngineMedia.Id)? = nil) {
        let id = subscription
        guard id != 0 else { return }
        if source.kind == 3 {
            ready.set(.single(true))
            if subscription == id { receive(items, preferred: 0, updated: false, from: id) }
            return
        }
        let load = MetaDisposable()
        var pick = selection
        if pick != nil {
            pendingLoad?.dispose()
            pendingLoad = load
            step(20)
        } else { playlist.set(load) }
        load.set(source.snapshots(account: account, filter: messageFilter, moved: moved.signal(), original: selection?.anchor).start(next: { [weak self, weak load] snapshot in
            guard let self, let load, self.subscription == id else { return }
            let select = pick != nil
            if let target = pick {
                guard self.pendingLoad === load else { return }
                self.pendingLoad = nil
                guard Self.current(self.context) === self else { return load.dispose() }
                guard let index = snapshot.preferred, snapshot.items[index].mediaFile?.fileId == target.file else {
                    self.step(21)
                    return load.dispose()
                }
                pick = nil
                self.playlist.set(load)
            }
            self.receive(snapshot.items, preferred: snapshot.preferred, updated: snapshot.updated, from: id, selecting: select)
        }))
    }

    private func receive(_ list: [APSongItem], preferred: Int?, updated: Bool, from id: UInt64, selecting: Bool = false) {
        items = list
        var refreshed = updated
        if let song, let index = items.firstIndex(where: { $0.stableId == song.stableId }),
           song !== items[index], song.resource.id == items[index].resource.id {
            song.updateMetadata(from: items[index])
            items[index] = song
            refreshed = true
        }
        step(2, from: id) { out in
            out.append((preferred != nil ? 1 : 0) | (refreshed ? 2 : 0) | (selecting ? 4 : 0))
            out.append(littleEndian: UInt32(preferred ?? 0))
            out.append(littleEndian: UInt32(items.count))
            for item in items {
                out.append(littleEndian: intern(item.stableId, in: &trackIds))
                out.append(littleEndian: intern(EngineMediaResource.Id(item.resource.id), in: &resourceIds))
            }
        }
    }

    private func intern<Key: Hashable>(_ key: Key, in table: inout [Key: UInt64]) -> UInt64 {
        if let existing = table[key] { return existing }
        let next = UInt64(table.count + 1)
        table[key] = next
        return next
    }

    private static let statuses: [State.Status] = [.waiting, .playing, .paused, .stopped]
    private static let repeats: [State.RepeatState] = [.none, .circle, .one]
    private static let orders: [State.OrderState] = [.normal, .reversed, .random]

    static func ticks(while exposed: Signal<Bool, NoError>) -> Signal<Void, NoError> {
        exposed |> mapToSignal { $0 ? .single(()) |> then(.complete() |> delay(0.2, queue: .mainQueue())) |> restart : .complete() }
    }

    private static func writeStatus(_ status: MediaPlayerStatus, to out: inout [UInt8]) {
        out.append(littleEndian: status.generationTimestamp.bitPattern)
        out.append(littleEndian: status.duration.bitPattern)
        out.append(littleEndian: Double(status.dimensions.width).bitPattern)
        out.append(littleEndian: Double(status.dimensions.height).bitPattern)
        out.append(littleEndian: status.timestamp.bitPattern)
        out.append(littleEndian: status.baseRate.bitPattern)
        out.append(littleEndian: status.volume.bitPattern)
        out.append(littleEndian: Int64(status.seekId))
        let kind: UInt8 = switch status.status {
        case .playing: 0
        case .paused: 1
        case .buffering(false, false): 2
        case .buffering(true, false): 3
        case .buffering(false, true): 4
        case .buffering(true, true): 5
        }
        out.append(kind)
        out.append(status.isFailed ? 1 : 0)
    }

    private static func readStatus(_ reader: inout TelegramRustReader) -> MediaPlayerStatus? {
        guard let generation = reader.f64(), let duration = reader.f64(), let width = reader.f64(), let height = reader.f64(),
              let timestamp = reader.f64(), let rate = reader.f64(), let volBits = reader.u32(), let seekId: Int64 = reader.word(),
              let kind = reader.u8(), let failed = reader.u8() else { return nil }
        let playback: MediaPlayerPlaybackStatus = switch kind {
        case 0: .playing
        case 1: .paused
        case 2: .buffering(initial: false, whilePlaying: false)
        case 3: .buffering(initial: true, whilePlaying: false)
        case 4: .buffering(initial: false, whilePlaying: true)
        default: .buffering(initial: true, whilePlaying: true)
        }
        return MediaPlayerStatus(generationTimestamp: generation, duration: duration, dimensions: CGSize(width: width, height: height),
                                 timestamp: timestamp, baseRate: rate, volume: Float(bitPattern: volBits), seekId: Int(seekId), status: playback, isFailed: failed != 0)
    }

    @discardableResult private func step(_ event: UInt8, from source: UInt64 = 0, _ body: (inout [UInt8]) -> Void = { _ in }) -> Bool {
        var bytes: [UInt8] = [1]
        bytes.append(littleEndian: source)
        bytes.append(littleEndian: UInt64.random(in: 0 ..< UInt64(Int.max)))
        bytes.append(event)
        body(&bytes)
        guard let reply = telegram_audio_playback(handle, bytes, bytes.count).bytes else { return false }
        var reader = TelegramRustReader(reply)
        guard let accepted = reader.u8(), accepted != 0,
              let st = reader.u8(), let rep = reader.u8(), let ord = reader.u8(), let flags = reader.u8(),
              let volBits = reader.u32(), let rate = reader.f64(),
              let nextSession = reader.u64(), let nextSub = reader.u64(), let currentRaw = reader.u32() else { return false }
        state = State(status: Self.statuses[Int(st)], repeatState: Self.repeats[Int(rep)], orderState: Self.orders[Int(ord)], volume: Float(bitPattern: volBits), baseRate: rate)
        nextEnabled = flags & 1 != 0
        prevEnabled = flags & 2 != 0
        currentIndex = flags & 4 != 0 ? Int(currentRaw) : nil
        session = nextSession
        subscription = nextSub
        position = flags & 8 != 0 ? Self.readStatus(&reader) : nil
        if flags & 16 != 0 {
            pendingLoad?.dispose()
            pendingLoad = nil
        }
        guard let count = reader.count() else { return true }
        for _ in 0 ..< count {
            guard session == nextSession, let tag = reader.u8() else { break }
            apply(tag, reader: &reader, session: nextSession)
        }
        if flags & 32 != 0, subscription == source { ready.set(.single(true)) }
        return true
    }

    private func apply(_ tag: UInt8, reader: inout TelegramRustReader, session: UInt64) {
        switch tag {
        case 0: subscribe(self.source)
        case 1: playlist.set(nil)
        case 3:
            let old = mediaPlayer
            mediaPlayer = nil
            players.set(.single(nil))
            old?.actionAtEnd = .stop
            old?.pause()
            ticks.set(nil)
            playerSubscriptions?.dispose()
            playerSubscriptions = nil
            neighbors.set(nil)
            guard self.session == session else { return }
            observation.set(nil)
            timebase = nil
            ranges.set(.single(nil))
            if self.session == session { song?.state = .stoped }
        case 4:
            song = currentSong
            guard let song else { return }
            let sub = MetaDisposable()
            observation.set(sub)
            sub.set((song.stateValue |> distinctUntilChanged(isEqual: { $0.state == $1.state })).start(next: { [weak self] change in
                guard let self, self.session == session else { return }
                self.notify(0, interpolatedTime: change.interpolatedTime)
            }))
            if case let .song(message) = song.entry { moved.putNext(EngineMessage.Index(message)) }
        case 5:
            guard let token = reader.u64() else { return }
            let initial = song?.status
            let reply: (Bool) -> Void = { [weak self] allowed in
                self?.step(11, from: session) { out in
                    out.append(littleEndian: token)
                    out.append(allowed ? 1 : 0)
                    out.append(initial != nil ? 1 : 0)
                    if let initial { Self.writeStatus(initial, to: &out) }
                }
            }
            guard let file = song?.mediaFile else { return reply(true) }
            confirmLockdownFileAction(file, for: context.hostWindow, scope: .extended, title: L.lockdown.fileActionsPlayRiskyFileTitle, information: L.lockdown.fileActionsPlayRiskyFileInfo, action: L.lockdown.fileActionsPlayFile, completion: reply)
        case 6:
            guard let song else { return }
            let player = MediaPlayer(engine: TelegramEngine(account: song.account), userLocation: song.userLocation, userContentType: .audio, reference: song.reference, streamable: streamable, video: false, preferSoftwareDecoding: false, enableSound: true, baseRate: state.baseRate, volume: state.volume, fetchAutomatically: false, extractsAudioFeatures: self.source.kind == 2)
            player.actionAtEnd = .action { Queue.mainQueue().async { [weak self] in self?.step(7, from: session) } }
            mediaPlayer = player
            players.set(.single(player))
            if self.session == session { center.activate() }
        case 7:
            center.activate()
            mediaPlayer?.play()
        case 8: mediaPlayer?.pause()
        case 9: mediaPlayer?.setBaseRate(baseRate)
        case 10: mediaPlayer?.setVolume(volume)
        case 11:
            guard let mediaPlayer, let song else { return }
            if state.status == .playing { mediaPlayer.play() }
            let engine = TelegramEngine(account: song.account), size = song.resource.size ?? 0
            let set = DisposableSet()
            playerSubscriptions = set
            set.add((engine.resources.resourceRangesStatus(resource: EngineMediaResource(song.resource)) |> map { ($0, size) } |> deliverOnMainQueue).start(next: { [weak self] value in
                guard let self, self.session == session else { return }
                self.ranges.set(.single(value))
            }))
            set.add((mediaPlayer.timebase |> deliverOnMainQueue).start(next: { [weak self] value in
                guard let self, self.session == session else { return }
                self.timebase = value
                self.notify(5)
            }))
            set.add((mediaPlayer.status |> deliverOnMainQueue).start(next: { [weak self] value in
                self?.step(16, from: session) { Self.writeStatus(value, to: &$0) }
            }))
            if !streamable {
                set.add(song.pullResource().start(next: { [weak self] progress in
                    if let progress { self?.step(18, from: session) { $0.append(littleEndian: progress.bitPattern) } }
                    else { self?.step(19, from: session) }
                }))
            }
        case 12:
            guard let song else { return }
            let request = MetaDisposable()
            consumption.set(request)
            guard self.session == session else { return }
            request.set(context.engine.messages.markMessageContentAsConsumedInteractively(messageId: song.entry.index.id).start())
        case 13: if let notice = reader.u8() { notify(notice) }
        case 14:
            listeners.removeAll()
            center.clearNowPlaying()
            step(10, from: session)
        case 15: complete()
        case 16: if let index = reader.u32() { step(3) { $0.append(littleEndian: index) } }
        case 17:
            if let position { song?.status = position }
            switch reader.u8() {
            case 0: song?.state = .waiting
            case 1: if let c = reader.f64(), let d = reader.f64(), let p = reader.f64() { song?.state = .playing(current: c, duration: d, progress: p) }
            case 2: if let c = reader.f64(), let d = reader.f64(), let p = reader.f64() { song?.state = .paused(current: c, duration: d, progress: p) }
            case 3: song?.state = .stoped
            case 4: if let p = reader.u32() { song?.state = .fetching(Float(bitPattern: p)) }
            default: break
            }
        case 18:
            if let moves = reader.u8() {
                ticks.set(moves != 0 ? Self.ticks(while: windowsExposed()).start(next: { [weak song] in song?.tick() }) : nil)
            }
        case 19:
            guard let seconds = reader.f64(), let position else { return }
            mediaPlayer?.seek(timestamp: seconds)
            if self.session == session, self.position == position { song?.setProgress(seconds / position.duration) }
        case 20:
            guard let count = reader.count() else { return }
            let requests = DisposableSet()
            neighbors.set(requests)
            guard !LockdownContentPolicy.restrictsAutomaticMedia(scope: .extended) else { return }
            for _ in 0 ..< count {
                guard let index = reader.u32() else { break }
                let item = items[Int(index)]
                if item.mediaFile.map({ lockdownFileRule($0, scope: .extended) == .allow }) ?? true {
                    requests.add(TelegramEngine(account: item.account).resources.fetch(reference: item.reference, userLocation: item.userLocation, userContentType: .audio, statsCategory: .audio).start())
                }
            }
        default: break
        }
    }

    private func notify(_ event: UInt8, interpolatedTime: TimeInterval? = nil) {
        let session = self.session
        if event == 4 { onCompletion?() }
        for (listener, from) in listeners {
            guard self.session == session else { return }
            if let interpolatedTime, interpolatedTime < from { continue }
            guard let delegate = listener.value as? APDelegate else { continue }
            if event == 4 {
                delegate.audioDidCompleteQueue(for: self, animated: true)
                continue
            }
            guard let song else { return }
            switch event {
            case 0, 2: delegate.songDidChangedState(song: song, for: self, animated: event == 0)
            case 1: delegate.songDidChanged(song: song, for: self, animated: true)
            case 3: delegate.songDidStopPlaying(song: song, for: self, animated: false)
            case 5: delegate.playerDidChangedTimebase(song: song, for: self, animated: true)
            default: break
            }
        }
        if self.session == session, event == 0 || event == 1 || event == 2 { _ = publish() }
    }

    private func publish() -> Bool {
        guard let song else { return false }
        center.setupNowPlaying(song, account: account)
        center.updateControlsAvaiability(nextEnabled: nextEnabled, prevEnabled: prevEnabled)
        return true
    }
    public func notifyGlobalStateChanged(animated: Bool) { notify(animated ? 0 : 2) }
    public func add(listener: AnyObject, progressFrom: TimeInterval = 0) {
        listeners.removeAll { $0.target.value == nil }
        if let index = listeners.firstIndex(where: { $0.target.value === listener }) { listeners[index].progressFrom = progressFrom }
        else { listeners.append((Weak(listener), progressFrom)) }
    }
    public func remove(listener: AnyObject) { listeners.removeAll { $0.target.value == nil || $0.target.value === listener } }
    public func setOrder(_ mode: State.OrderState) { step(12) { $0.append(UInt8(Self.orders.firstIndex(of: mode) ?? 0)) } }
    public func nextRepeatState(oneFirst: Bool = false) { step(13) { $0.append(oneFirst ? 1 : 0) } }
    public func play() -> Bool { step(4) }
    public func pause() -> Bool { step(5) }
    @discardableResult public func next() -> Bool { step(6) { $0.append(1) } }
    @discardableResult public func prev() -> Bool { step(6) { $0.append(0) } }
    public func stop() { step(8) }
    public func complete() { step(9) }

    public func playOrPause() -> Bool {
        _ = step(24) { $0.append(song != nil ? 1 : 0) }
        return true
    }
    public func playOrPause(_ id: APSingleWrapper) -> Bool { select { $0.isEqual(to: id) } }
    public func playOrPause(_ id: EngineMessage.Id) -> Bool { select { $0.isEqual(to: id) } }
    public func playOrPause(profileFileId: EngineMedia.Id) -> Bool {
        select { if case let .savedMusic(reference, _) = $0 { reference.media.fileId == profileFileId } else { false } }
    }

    private func select(_ matches: (APEntry) -> Bool) -> Bool {
        guard let index = items.firstIndex(where: { matches($0.entry) }) else { return false }
        return currentIndex == index && song != nil ? playOrPause() : step(3) { $0.append(littleEndian: UInt32(index)) }
    }

    @discardableResult public func set(trackProgress: Float) -> Bool { step(23) { $0.append(littleEndian: trackProgress.bitPattern) } }
    @discardableResult public func set(seek: TimeInterval) -> Bool { step(17) { $0.append(littleEndian: seek.bitPattern) } }

    public func cleanup() {
        listeners.removeAll()
        step(1)
    }

    deinit {
        pendingLoad?.dispose()
        playlist.dispose()
        consumption.dispose()
        observation.dispose()
        ticks.dispose()
        playerSubscriptions?.dispose()
        neighbors.dispose()
        _ = loom_bridge_free(handle)
    }
}
