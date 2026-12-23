import CLoomHost
import ClientMediaCore
import Foundation
import LoomCore
import Postbox
import TelegramCore

final class ClientAudio {
    private static let rates = [0.5, 1, 1.5, 2]

    var reveal: ((Message) -> Void)?
    private unowned let app: ClientApp
    private let account: Account
    private let engine: TelegramEngine
    private let media: ClientMedia
    private let labels: ClientLabels
    private let facts = ClientSource(.null)
    private let host = ClientSource(.null)
    private var shelf: ClientShelf?
    private var screen: Screen?
    private var queue: AudioQueue?
    private var messages: [MessageId: Message] = [:]
    private var speeds = [true: 1.0, false: 1.0]
    private var volume: Float = 1
    private var width: Double?

    init(_ app: ClientApp, account: Account, engine: TelegramEngine, media: ClientMedia, labels: ClientLabels) throws {
        (self.app, self.account, self.engine, self.media, self.labels) = (app, account, engine, media, labels)
        let screen = try app.screen("audio.playerbar", background: "#00000000", libraries: { [weak self] in self?.install($0) })
        screen.resized = { [weak self] size in
            self?.width = Double(size.width)
            self?.point(nil)
        }
        screen.moved = { [weak self] in self?.point($0) }
        screen.draw { [weak screen] name, canvas, rect in media.draw(name, canvas, rect, on: screen) }
        self.screen = screen
    }

    deinit { media.player = nil }

    func play(_ message: Message, at share: Double?) {
        if let queue, queue.track?.id == AnyHashable(message.id) {
            guard let share else { return _ = queue.toggle() }
            return scrub(share)
        }
        guard share == nil, queue?.select(message.id) != true, let track = track(message), let voice = media.item(message)?.isSpoken else { return }
        queue?.close()
        messages = [message.id: message]
        let made = AudioQueue(track, isVoice: voice, rate: speeds[voice] ?? 1, volume: volume, output: self)
        queue = made
        app.place(screen, "player")
        screen?.send("playerChanged")
        shelf = ClientShelf(account, tag: voice ? .voiceOrInstantVideo : .music, around: message) { [weak self] in self?.spread($0) }
        made.start()
        screen?.send("ready")
    }

    func interrupt() { queue?.pause() }

    private var message: Message? { (queue?.track?.id.base as? MessageId).flatMap { messages[$0] } }

    private func scrub(_ share: Double) { if let player = media.player { queue?.seek(share * player.duration) } }

    private func track(_ message: Message) -> AudioQueue.Track? { media.item(message)?.motion.map { AudioQueue.Track(id: message.id, resource: $0.resource.id) } }

    private func spread(_ found: [Message]) {
        messages = Dictionary((found + [message].compactMap { $0 }).map { ($0.id, $0) }) { first, _ in first }
        queue?.replace(found.reversed().compactMap(track))
    }

    private func point(_ point: CGPoint?) {
        guard let width else { return }
        var fields: [String: Value] = ["width": .double(width), "scale": .double(Screen.scale), "active": true]
        if let point { (fields["x"], fields["y"]) = (.double(Double(point.x)), .double(Double(point.y))) }
        host.send(.record(LoomRecord(fields)))
    }

    private func publish() {
        guard let queue, let message, let item = media.item(message) else { return }
        let player = media.player, state = queue.state, own = message.author?.id == account.peerId
        let title = item.isSpoken ? message.forwardInfo.map { $0.author.map(labels.person) ?? $0.authorSignature ?? labels.text("Peer.DeletedUser") } ?? (own ? labels.text("You") : labels.person(message.author)) : item.title
        let artist = item.isSpoken ? labels.text(item.kind == .voice ? "AudioController.voiceMessage" : "AudioController.videoMessage") : item.performer
        let track: Value = [
            "trackId": .string("\(message.id.id)"), "title": .string(title), "artist": .string(artist), "profileCover": false, "voice": .bool(item.kind == .voice), "roundVideo": .bool(item.kind == .round),
            "music": .bool(!item.isSpoken), "hasList": false, "canOpen": true, "sentAt": .int(Int(message.timestamp)), "stopped": .bool(state.status == .stopped), "canPause": .bool(state.status == .playing),
            "paused": .bool(state.status == .paused), "previous": .bool(queue.hasPrevious), "next": .bool(queue.hasNext), "canRepeat": .bool(!queue.isVoice), "order": .string(state.orderState.rawValue),
            "repeat": .string(state.repeatState.rawValue), "rate": .double(state.baseRate), "volume": .double(Double(state.volume)),
        ]
        let waits = player == nil || player?.state == .fetching
        let timeline: Value = [
            "phase": .string(waits ? "fetching" : state.status == .playing ? "playing" : "paused"), "position": .double(player?.position ?? 0), "length": .double(player?.duration ?? 0), "fraction": .double(player?.progress ?? 0),
            "songLength": .double(item.duration), "speed": .double(state.baseRate), "seek": 0, "running": false, "loaded": [], "size": 0,
        ]
        facts.send(["track": track, "timeline": timeline, "animated": true])
        loom_host_redraw()
    }

    private func install(_ libraries: LoomLibraries) {
        for (name, source) in ["playback": facts, "host": host] { libraries.implementSource("audioPlayer." + name) { _, _, emit in source.attach(emit) } }
        let actions: [String: (ClientAudio, [Value]) -> Void] = [
            "play": { audio, _ in audio.queue?.toggle() },
            "previous": { audio, _ in audio.queue?.step(forward: false) },
            "next": { audio, _ in audio.queue?.step(forward: true) },
            "close": { audio, _ in audio.queue?.close() },
            "seek": { audio, values in values.first?.asDouble.map(audio.scrub) },
            "setRate": { audio, values in values.first?.asDouble.map(audio.speed) },
            "setVolume": { audio, values in values.first?.asDouble.map { audio.queue?.volume(Float($0)) } },
            "cycleRepeat": { audio, _ in audio.queue?.cycleRepeat() },
            "openMessage": { audio, _ in audio.message.map { audio.reveal?($0) } },
            "setHeight": { audio, values in if audio.queue != nil, values.count > 1 { audio.app.show(["player": ["height": values[0], "real": values[1]]]) } },
        ]
        for (name, action) in actions { libraries.implementAction("audioPlayer." + name) { [weak self] values, _ in if let self { action(self, values) } } }
        libraries.implementAction("ui.menu") { [weak self] values, call in
            guard let self, let rate = self.queue?.state.baseRate else { return }
            self.app.choose(Self.rates.map { ["id": .double($0), "title": .string("\($0 == $0.rounded() ? String(Int($0)) : String($0))x"), "checked": .bool($0 == rate)] }) { call.send(values.first?.asString ?? "", [$0]) }
        }
    }

    private func speed(_ rate: Double) {
        guard let queue else { return }
        speeds[queue.isVoice] = rate
        queue.rate(rate)
    }
}

extension ClientAudio: AudioQueueOutput {
    func open(_ track: AudioQueue.Track, session: UUID) {
        guard let queue, let message, let item = media.item(message) else { return }
        let ended = { [weak queue] in if let queue { queue.ended(session: session) } }
        media.player = media.play(item, edge: Double(max(item.size.width, item.size.height)) * Screen.scale, changed: { [weak self] in
            guard let self, let queue = self.queue, let player = self.media.player else { return }
            queue.report(position: player.position, duration: player.duration, isPlaying: player.state == .playing, session: session)
            self.media.advanced?()
        }, ended: ended)
        media.player?.adjust(rate: queue.state.baseRate, volume: queue.state.volume)
        if media.player == nil { DispatchQueue.main.async(execute: ended) }
        shelf?.reach(message)
    }

    func close() { media.player = nil }

    func resume() { media.player?.pause(false) }

    func pause() { media.player?.pause(true) }

    func seek(_ seconds: Double) { if let player = media.player, player.duration > 0 { player.seek(seconds / player.duration) } }

    func adjust(rate: Double, volume: Float) {
        self.volume = volume
        media.player?.adjust(rate: rate, volume: volume)
    }

    func consume(_ track: AudioQueue.Track) { if let message { let _ = engine.messages.markMessageContentAsConsumedInteractively(messageId: message.id).start() } }

    func changed() { publish() }

    func finished() {
        (queue, shelf, messages) = (nil, nil, [:])
        app.show(["player": .null])
    }
}
