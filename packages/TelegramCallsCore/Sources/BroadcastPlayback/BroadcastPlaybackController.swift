import TelegramRust

// Carries out what the Rust rules of a broadcast order, for a listener and for the viewer of a stream.
public final class BroadcastPlaybackController<Environment: BroadcastPlaybackEnvironment> {
    private final class Task {
        var work: BroadcastCancellable?
        var isCancelled = false

        func cancel() {
            self.isCancelled = true
            self.work?.cancel()
            self.work = nil
        }
    }

    private weak var environment: Environment?
    private let id: UInt64
    private var requests: [UInt64: Task] = [:]
    private var timers: [UInt64: Task] = [:]
    private var endpoints: [String] = []
    private var channels: [BroadcastVideoChannelRequest] = []
    private var held: [BroadcastPartRequest: Environment.Part] = [:]

    public init(format: BroadcastFormat, environment: Environment) {
        let kind = format == .listener ? TelegramBroadcastListener : TelegramBroadcastStream
        guard let id = telegram_broadcast_open(kind.rawValue, [], 0).object else { preconditionFailure() }
        self.id = id
        self.environment = environment
        self.take(TelegramBroadcastOpen)
    }

    deinit { _ = loom_bridge_free(self.id) }

    // Unified: the call joined, for the first time or again.
    public func joined() { self.take(TelegramBroadcastJoined) }

    public func stop() { self.take(TelegramBroadcastStop) }

    // Listener format: the mode the call sets on its engine, with its keep flag, and the engine's own connection.
    public func setMode(_ mode: BroadcastMode, keepBroadcastIfWasEnabled: Bool) {
        self.take(TelegramBroadcastMode, value: mode.rawValue, isOn: keepBroadcastIfWasEnabled)
    }

    public func setRtcConnected(_ isConnected: Bool) { self.take(TelegramBroadcastRtc, isOn: isConnected) }

    public func setNetworkClass(_ networkClass: String) {
        var none: UInt8 = 0
        let name = Array(networkClass.utf8)
        let status = telegram_broadcast_network(self.id, name, name.count, &none, 0)
        precondition(status == TELEGRAM_RUST_DONE)
    }

    public func updatePlayback(position: Double, isPlaying: Bool) {
        self.take(TelegramBroadcastPlayback, isOn: isPlaying, time: position)
    }

    // What became of a part given to `read`: a film with so many seconds of sound, or nothing that can be played.
    public func read(_ id: UInt64, isFilm: Bool, sound: Double?) {
        self.take(TelegramBroadcastPartRead, id: id, isOn: isFilm, time: sound ?? 0, qualities: (sound == nil ? 0 : 1, 0))
    }

    public func setRequestedVideoChannels(_ channels: [BroadcastVideoChannelRequest]) {
        self.channels = channels
        for channel in channels {
            let qualities = (channel.minQuality.rawValue, channel.maxQuality.rawValue)
            self.take(TelegramBroadcastChannel, id: self.number(of: channel.endpointId), qualities: qualities)
        }
        self.take(TelegramBroadcastChannels)
    }

    private func number(of endpointId: String) -> UInt64 {
        if let index = self.endpoints.firstIndex(of: endpointId) { return UInt64(index) }
        self.take(TelegramBroadcastName, id: UInt64(self.endpoints.filter { $0 < endpointId }.count))
        self.endpoints.append(endpointId)
        return UInt64(self.endpoints.count - 1)
    }

    private func take(
        _ event: TelegramBroadcastEvent,
        id: UInt64 = 0,
        value: Int64 = 0,
        isOn: Bool = false,
        durationMs: Int = 0,
        time: Double = 0,
        qualities: (min: Int, max: Int) = (0, 0),
        part: (request: BroadcastPartRequest, part: Environment.Part)? = nil
    ) {
        guard let environment = self.environment else { return }
        var call = TelegramBroadcastCall(
            event: event,
            id: id,
            is_on: isOn ? 1 : 0,
            min: UInt64(qualities.min),
            max: UInt64(qualities.max),
            value: value,
            duration: Int64(durationMs),
            time: time,
            now: environment.now
        )
        var parts: [(endpoint: Int, request: BroadcastPartRequest)] = []
        var films: [BroadcastFilm] = []
        while true {
            var order = TelegramBroadcastOrder()
            let status = telegram_broadcast_step(self.id, &call, MemoryLayout<TelegramBroadcastCall>.size, &order, MemoryLayout<TelegramBroadcastOrder>.size)
            precondition(status == TELEGRAM_RUST_DONE)
            switch order.kind {
            case TelegramBroadcastAskEdge:
                self.ask(\.requests, order.id, {
                    environment.requestLiveEdge(completion: $0)
                }, then: { controller, outcome in
                    guard case let .edge(reportedMs) = outcome else { return controller.take(TelegramBroadcastEdge, id: order.id) }
                    controller.take(TelegramBroadcastEdge, id: order.id, value: reportedMs, isOn: true)
                })
            case TelegramBroadcastLoad:
                self.ask(\.requests, order.id, { answer in
                    environment.loadPart(order.request, completion: { answer(($0, $1)) })
                }, then: { controller, answer in
                    controller.answer(answer.0, part: answer.1, to: order)
                })
            case TelegramBroadcastWait:
                self.ask(\.timers, order.id, { fire in
                    environment.schedule(after: order.time, { fire(()) })
                }, then: { controller, _ in
                    controller.take(TelegramBroadcastTimer, id: order.id)
                })
            case TelegramBroadcastCancel:
                self.requests.removeValue(forKey: order.id)?.cancel()
                self.timers.removeValue(forKey: order.id)?.cancel()
            case TelegramBroadcastAddPart:
                parts.append((Int(order.value), order.request))
            case TelegramBroadcastKeep:
                if let part { self.held[part.request] = part.part }
            case TelegramBroadcastDeliver:
                if let audio = self.held[parts[0].request] { environment.addAudio(audio, at: parts[0].request.timestampMs) }
                for (endpoint, request) in parts.dropFirst() {
                    if let video = self.held[request] { environment.addVideo(video, of: self.endpoints[endpoint], at: request.timestampMs) }
                }
                fallthrough
            case TelegramBroadcastDiscard:
                parts.forEach { self.held.removeValue(forKey: $0.request) }
                parts.removeAll()
            case TelegramBroadcastRead:
                if let part = self.held.removeValue(forKey: parts.removeLast().request) { environment.read(part, id: order.id) }
            case TelegramBroadcastClear:
                self.held.removeAll()
                self.endpoints.removeAll()
                self.setRequestedVideoChannels(self.channels)
            case TelegramBroadcastPlaying:
                environment.setPlaying(order.id != 0)
            case TelegramBroadcastState:
                environment.setState(isConnected: order.id != 0, isTransitioningFromBroadcastToRtc: order.level != 0)
            case TelegramBroadcastFilm:
                films.append((order.id, Double(order.timestamp) / 1000, Double(order.value) / 1000, order.time))
            case TelegramBroadcastShow:
                environment.show(films)
                films.removeAll()
            case TelegramBroadcastFree:
                environment.free(order.id)
            case TelegramBroadcastPlay:
                environment.play(segmentTimestampMs: order.timestamp, at: order.time, offsetMs: Int(order.value))
            case TelegramBroadcastSeek:
                environment.seek(to: order.timestamp)
            case TelegramBroadcastRejoin:
                environment.requestRejoin()
            default:
                return
            }
            call = TelegramBroadcastCall()
            call.now = environment.now
        }
    }

    private func ask<Answer>(
        _ tasks: ReferenceWritableKeyPath<BroadcastPlaybackController, [UInt64: Task]>,
        _ id: UInt64,
        _ request: (@escaping (Answer) -> Void) -> BroadcastCancellable,
        then handle: @escaping (BroadcastPlaybackController, Answer) -> Void
    ) {
        var isAsking = true
        var early: Answer?
        let task = Task()
        task.work = request { [weak self] answer in
            guard let self, !task.isCancelled else { return }
            if isAsking {
                early = answer
            } else {
                self[keyPath: tasks][id] = nil
                handle(self, answer)
            }
        }
        isAsking = false
        self[keyPath: tasks][id] = early == nil ? task : nil
        guard let answer = early else { return }
        early = nil
        handle(self, answer)
    }

    private func answer(_ outcome: BroadcastPartOutcome, part: Environment.Part?, to order: TelegramBroadcastOrder) {
        switch outcome {
        case let .data(bytes, _, info):
            for (endpointId, channel) in info.videoChannels {
                self.take(TelegramBroadcastSpeaker, id: self.number(of: endpointId), value: Int64(channel))
            }
            let length = info.audioDurationMs
            self.take(TelegramBroadcastLoaded, id: order.id, value: bytes, isOn: length != nil, durationMs: length ?? 0, part: part.map { (order.request, $0) })
        case .notReady:
            self.take(TelegramBroadcastNotReady, id: order.id)
        case let .resyncNeeded(responseTimestamp):
            self.take(TelegramBroadcastResync, id: order.id, time: responseTimestamp)
        case .rejoinNeeded:
            self.take(TelegramBroadcastMissing, id: order.id)
        }
    }
}

private extension TelegramBroadcastOrder {
    var request: BroadcastPartRequest {
        let quality = BroadcastQuality(rawValue: (Int(self.level) + 2) % 3) ?? .full
        let kind: BroadcastPartKind
        switch self.level {
        case 0: kind = .audio
        case 1 ... 3: kind = .video(channelId: Int32(self.channel), quality: quality)
        default: kind = .unified(quality: quality)
        }
        return BroadcastPartRequest(timestampMs: self.timestamp, kind: kind)
    }
}
