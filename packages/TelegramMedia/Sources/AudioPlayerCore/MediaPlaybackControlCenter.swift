import Foundation
import PlatformServices
import TelegramRust
#if !MEDIA_CONTROLS_ONLY
import ImageDecodeXPC
import MediaPlayerCore
import SwiftSignalKit
import TelegramCore
#endif

public final class MediaPlaybackControlCenter {
    private static var live: [UInt64: () -> MediaPlaybackControlCenter?] = [:]
    private static let states: [PlatformNowPlaying.State] = [.playing, .paused, .stopped]

    private static func call(_ id: UInt64, _ sub: UInt8, _ bytes: [UInt8] = [], words: [UInt64] = [], doubles: [Double] = [], strings: [String] = []) -> TelegramRustReader? {
        var req: [UInt8] = [4, sub]
        req.append(contentsOf: bytes)
        for word in words { req.append(littleEndian: word) }
        for value in doubles { req.append(littleEndian: value.bitPattern) }
        for text in strings { req.append(counted: text.utf8) }
        return telegram_audio_playback(id, req, req.count).bytes.map(TelegramRustReader.init)
    }

    private static func uuid(_ lo: UInt64) -> UUID {
        func b(_ s: Int) -> UInt8 { UInt8(truncatingIfNeeded: lo >> s) }
        return UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, b(56), b(48), b(40), b(32), b(24), b(16), b(8), b(0)))
    }

    public static var isLocked: Bool {
        get { call(0, 11)?.bytes.first == 1 }
        set {
            let activeNow = !newValue ? call(0, 11).flatMap { var r = $0; _ = r.u8(); return r.u64().flatMap { live[$0]?()?.now() } } ?? ProcessInfo.processInfo.systemUptime : 0
            guard var reply = call(0, 1, [newValue ? 1 : 0], doubles: [activeNow]),
                  reply.u8() == 1, let activeId = reply.u64(), let hasItem = reply.u8(), let dt = reply.f64() else { return }
            Platform.current.mediaControls.publish(hasItem != 0 ? live[activeId]?()?.published?.advanced(by: dt) : nil)
        }
    }

    private let id: UInt64
    private var generation: UInt64
    private var observations: [PlatformObservation] = []
    private var published: PlatformNowPlaying?
    #if !MEDIA_CONTROLS_ONLY
    private var audioEntry: APEntryId?
    private let artworkRequest = MetaDisposable()
    #endif
    public var restoreNowPlaying: (() -> Bool)?
    var commandGeneration: UUID { Self.uuid(generation) }
    private(set) var nowPlayingPublishCount = 0
    private(set) var controlsUpdateCount = 0
    var now = { ProcessInfo.processInfo.systemUptime }
    public var nextTrack = { false }
    public var prevTrack = { false }
    public var play = { false }
    public var pause = { false }
    public var togglePlayPause = { false }
    public var seek: (TimeInterval) -> Bool = { _ in false }

    public init() {
        guard var reply = Self.call(0, 0), let ownerId = reply.u64(), let gen = reply.u64() else { preconditionFailure() }
        (id, generation) = (ownerId, gen)
    }

    public func activate() {
        Self.live[id] = { [weak self] in self }
        guard var reply = Self.call(id, 2, [restoreNowPlaying != nil ? 1 : 0]),
              let detached = reply.u64(), let detachedGen = reply.u64(), let observe = reply.u8(), let gen = reply.u64() else { return }
        if detached != 0 { Self.live[detached]?()?.detachLocal(detachedGen) }
        generation = gen
        if observe != 0 { receiveCommands(gen) }
    }

    #if MEDIA_CONTROLS_ONLY
    public func setupNowPlaying(_ item: PlatformNowPlaying) {
        let flags: UInt8 = (published?.artwork != item.artwork ? 1 : 0) | (item.artwork != nil ? 2 : 0) | (item.artist != nil ? 4 : 0) | (item.trackIdentity != nil ? 8 : 0)
        let state = UInt8(Self.states.firstIndex(of: item.state) ?? 1)
        guard var reply = Self.call(id, 3, [flags, item.kind == .audio ? 0 : 1, state], doubles: [now(), item.duration, item.elapsed, item.rate], strings: [item.title, item.artist, item.trackIdentity?.uuidString].compactMap { $0 }) else { return }
        _ = applyPublish(&reply, title: item.title, artist: item.artist, kind: item.kind, artwork: item.artwork, trackIdentity: item.trackIdentity)
    }
    #else
    func setupNowPlaying(_ song: APSongItem, account: Account) {
        let resource = song.coverResource.map { EngineMediaResource($0) }
        let (kind, pos, dur): (UInt8, Double, Double) = switch song.state {
        case let .playing(p, d, _): (1, p, d)
        case let .paused(p, d, _): (2, p, d)
        case .stoped: (3, song.status.timestamp, song.status.duration)
        default: (0, song.status.timestamp, song.status.duration)
        }
        let strings = [song.songName, song.performerName] + (resource.map { [$0.id.stringRepresentation] } ?? [])
        guard var reply = Self.call(id, 5, [(audioEntry == song.stableId ? 1 : 0) | (resource != nil ? 2 : 0), kind], words: [UInt64(bitPattern: account.id.int64)], doubles: [now(), pos, dur, song.status.baseRate], strings: strings),
              let outcome = applyPublish(&reply, title: song.songName, artist: song.performerName, kind: .audio) else { return }
        if outcome.flags & 1 != 0 { audioEntry = song.stableId }
        guard #available(macOS 10.13.2, *), outcome.flags & 2 != 0, let resource else { return }
        artworkRequest.set((TelegramEngine(account: account).resources.data(resource: resource)
        |> filter { $0.isComplete }
        |> take(1)
        |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue))
        |> map { data in data.read().flatMap { isolatedCGImage(data: $0) }.flatMap { Platform.current.image($0) } }
        |> deliverOnMainQueue).start(next: { [weak self] image in
            guard let self, let image, var reply = Self.call(self.id, 6, words: [outcome.token], doubles: [self.now()]),
                  reply.u8() == 1, let emit = reply.u8(), let count = reply.u64(), let dt = reply.f64(), let last = self.published else { return }
            self.nowPlayingPublishCount = Int(count)
            var item = last.advanced(by: dt)
            item.artwork = image
            self.published = item
            if emit != 0 { Platform.current.mediaControls.publish(item) }
        }))
    }

    public func setupNowPlaying(videoTitle: String, status: MediaPlayerStatus) {
        guard var reply = Self.call(id, 4, [status.status.wireKind], doubles: [now(), status.duration, status.timestamp, status.baseRate], strings: [videoTitle]) else { return }
        _ = applyPublish(&reply, title: videoTitle, artist: nil, kind: .video)
    }
    #endif

    private func applyPublish(_ reader: inout TelegramRustReader, title: String, artist: String?, kind: PlatformNowPlaying.Kind, artwork: PlatformImage? = nil, trackIdentity: UUID? = nil) -> (flags: UInt8, token: UInt64)? {
        guard let flags = reader.u8(), let token = reader.u64(), let count = reader.u64() else { return nil }
        nowPlayingPublishCount = Int(count)
        if flags & 1 != 0 {
            published = nil
            #if !MEDIA_CONTROLS_ONLY
            artworkRequest.set(nil)
            #endif
        }
        if flags & 4 != 0, let state = reader.u8(), let dur = reader.f64(), let elapsed = reader.f64(), let rate = reader.f64(), let tid = reader.u64() {
            let item = PlatformNowPlaying(title: title, artist: artist, kind: kind, state: Self.states[Int(state)],
                                          duration: dur, elapsed: elapsed, rate: rate,
                                          artwork: flags & 16 != 0 ? published?.artwork : artwork,
                                          trackIdentity: tid != 0 ? Self.uuid(tid) : trackIdentity)
            published = item
            if flags & 8 != 0 { Platform.current.mediaControls.publish(item) }
        }
        return (flags, token)
    }

    public func updateControlsAvaiability(nextEnabled: Bool, prevEnabled: Bool, seekEnabled: Bool = true) {
        let bits: UInt8 = (nextEnabled ? 1 : 0) | (prevEnabled ? 2 : 0) | (seekEnabled ? 4 : 0)
        guard var reply = Self.call(id, 7, [bits]), let changed = reply.u8(), let outBits = reply.u8(), let count = reply.u64() else { return }
        controlsUpdateCount = Int(count)
        if changed != 0 { Platform.current.mediaControls.setAvailable(PlatformMediaCommands(rawValue: Int(outBits))) }
    }

    func performCommand(generation: UUID, action: (MediaPlaybackControlCenter) -> Bool) -> Bool {
        guard Thread.isMainThread else { return DispatchQueue.main.sync { performCommand(generation: generation, action: action) } }
        return Self.call(id, 9, [0], words: [generation == commandGeneration ? self.generation : 0])?.bytes.first == 1 && action(self)
    }

    private func receiveCommands(_ registration: UInt64) {
        let commands = Platform.current.mediaControls.observeCommands { [weak self] command in
            guard let self else { return false }
            let seekPos: Double? = if case let .seek(p) = command { p } else { nil }
            guard Self.call(self.id, 8, [(Thread.isMainThread ? 1 : 0) | (seekPos != nil ? 2 : 0)], words: [registration], doubles: [seekPos ?? 0])?.bytes.first == 1 else { return false }
            DispatchQueue.main.async { [weak self] in
                guard let self, Self.call(self.id, 9, [1], words: [registration])?.bytes.first == 1 else { return }
                _ = self.perform(command)
            }
            return true
        }
        let pause = { [weak self] in
            guard let self, Self.call(self.id, 9, [0], words: [registration])?.bytes.first == 1 else { return }
            _ = self.pause()
        }
        let sleep = Platform.current.workspace.observe(.willSleep) { Thread.isMainThread ? pause() : DispatchQueue.main.async(execute: pause) }
        observations = [commands, sleep].compactMap { $0 }
    }

    private func perform(_ command: PlatformMediaCommand) -> Bool {
        switch command {
        case .play: return play()
        case .pause: return pause()
        case .togglePlayPause: return togglePlayPause()
        case .nextTrack: return nextTrack()
        case .previousTrack: return prevTrack()
        case let .seek(position): return seek(position)
        }
    }

    private func detachLocal(_ nextGen: UInt64) {
        generation = nextGen
        published = nil
        #if !MEDIA_CONTROLS_ONLY
        audioEntry = nil
        artworkRequest.set(nil)
        #endif
        observations.forEach { $0.cancel() }
        observations.removeAll()
    }

    private static func finishRelease(_ reply: TelegramRustReader?) -> UInt64? {
        guard var reply, let gen = reply.u64(), let clear = reply.u8(), let restore = reply.u64() else { return nil }
        if clear != 0 { Platform.current.mediaControls.publish(nil) }
        if restore != 0, let persistent = live[restore]?() {
            persistent.activate()
            if persistent.restoreNowPlaying?() != true { persistent.clearNowPlaying() }
        }
        return gen
    }

    public func clearNowPlaying() {
        detachLocal(generation)
        if let gen = Self.finishRelease(Self.call(id, 10, [1])) { generation = gen }
    }

    deinit {
        #if !MEDIA_CONTROLS_ONLY
        artworkRequest.dispose()
        #endif
        let release = { [observations, id] in
            observations.forEach { $0.cancel() }
            Self.live.removeValue(forKey: id)
            _ = Self.finishRelease(Self.call(id, 10, [2]))
        }
        if Thread.isMainThread { release() } else { DispatchQueue.main.async(execute: release) }
    }
}
