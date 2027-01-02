import CallRules
import TelegramRust

public final class BroadcastPlaybackController {
    private let environment: BroadcastPlaybackEnvironment
    private let player: BroadcastClock
    private var requests: [UInt64: BroadcastCancellable] = [:]
    private var timers: [UInt64: BroadcastCancellable] = [:]
    private var endpoints: [String] = []

    public init(format: BroadcastFormat, environment: BroadcastPlaybackEnvironment) {
        self.environment = environment
        self.player = BroadcastClock(format == .listener ? TelegramBroadcastListener : TelegramBroadcastStream)
    }

    public func start() { self.take(TelegramBroadcastStart) }

    public func stop() { self.take(TelegramBroadcastStop) }

    public func rejoined() { self.take(TelegramBroadcastRejoined) }

    public func setNetworkClass(_ networkClass: String) {
        var none: UInt8 = 0
        let name = Array(networkClass.utf8)
        let status = telegram_broadcast_network(self.player.id, name, name.count, &none, 0)
        precondition(status == TELEGRAM_RUST_DONE)
    }

    public func updatePlayback(positionMs: Int64, isPlaying: Bool) {
        self.take(TelegramBroadcastPlayback, value: positionMs, isOn: isPlaying)
    }

    public func setRequestedVideoChannels(_ channels: [BroadcastVideoChannelRequest]) {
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
        qualities: (min: Int, max: Int) = (0, 0)
    ) {
        var call = TelegramBroadcastCall(
            event: event,
            id: id,
            is_on: isOn ? 1 : 0,
            min: UInt64(qualities.min),
            max: UInt64(qualities.max),
            value: value,
            duration: Int64(durationMs),
            time: time,
            now: self.environment.now
        )
        var parts: [(endpoint: Int, request: BroadcastPartRequest)] = []
        while true {
            let order = BroadcastClock.fill(TelegramBroadcastOrder()) {
                telegram_broadcast_step(self.player.id, &call, MemoryLayout<TelegramBroadcastCall>.size, &$0, $1)
            }
            switch order.kind {
            case TelegramBroadcastAskEdge:
                self.ask(\.requests, order.id, {
                    self.environment.requestLiveEdge(completion: $0)
                }, then: { controller, outcome in
                    guard case let .edge(reportedMs) = outcome else { return controller.take(TelegramBroadcastEdge) }
                    controller.take(TelegramBroadcastEdge, value: reportedMs, isOn: true)
                })
            case TelegramBroadcastLoad:
                self.ask(\.requests, order.id, {
                    self.environment.loadPart(order.request, completion: $0)
                }, then: { controller, outcome in
                    controller.answer(outcome, id: order.id)
                })
            case TelegramBroadcastWait:
                self.ask(\.timers, order.id, { fire in
                    self.environment.schedule(after: order.time, { fire(()) })
                }, then: { controller, _ in
                    controller.take(TelegramBroadcastTimer, id: order.id)
                })
            case TelegramBroadcastCancel:
                self.requests.removeValue(forKey: order.id)?.cancel()
                self.timers.removeValue(forKey: order.id)?.cancel()
            case TelegramBroadcastAddPart:
                parts.append((Int(order.id), order.request))
            case TelegramBroadcastDeliver:
                let pairs = parts.dropFirst().map { (self.endpoints[$0.endpoint], $0.request) }
                let video = Dictionary(uniqueKeysWithValues: pairs)
                self.environment.deliver(BroadcastSegment(primary: parts[0].request, video: video))
                parts.removeAll()
            case TelegramBroadcastDiscard:
                self.environment.discard(parts.map(\.request))
                parts.removeAll()
            case TelegramBroadcastPlay:
                self.environment.play(segmentTimestampMs: order.timestamp, at: order.time, offsetMs: Int(order.value))
            case TelegramBroadcastSeek:
                self.environment.setUnifiedPosition(order.timestamp)
            case TelegramBroadcastRejoin:
                self.environment.requestRejoin()
            default:
                return
            }
            call = TelegramBroadcastCall()
            call.now = self.environment.now
        }
    }

    private func ask<Answer>(
        _ tasks: ReferenceWritableKeyPath<BroadcastPlaybackController, [UInt64: BroadcastCancellable]>,
        _ id: UInt64,
        _ request: (@escaping (Answer) -> Void) -> BroadcastCancellable,
        then handle: @escaping (BroadcastPlaybackController, Answer) -> Void
    ) {
        var isAsking = true
        var early: Answer?
        let task = request { [weak self] answer in
            guard let self else { return }
            if isAsking {
                early = answer
            } else {
                self[keyPath: tasks][id] = nil
                handle(self, answer)
            }
        }
        isAsking = false
        self[keyPath: tasks][id] = early == nil ? task : nil
        if let early { handle(self, early) }
    }

    private func answer(_ outcome: BroadcastPartOutcome, id: UInt64) {
        switch outcome {
        case let .data(bytes, _, info):
            for (endpointId, channel) in info.videoChannels {
                self.take(TelegramBroadcastSpeaker, id: self.number(of: endpointId), value: Int64(channel))
            }
            let length = info.audioDurationMs
            self.take(TelegramBroadcastLoaded, id: id, value: bytes, isOn: length != nil, durationMs: length ?? 0)
        case .notReady:
            self.take(TelegramBroadcastNotReady, id: id)
        case let .resyncNeeded(responseTimestamp):
            self.take(TelegramBroadcastResync, id: id, time: responseTimestamp)
        case .rejoinNeeded:
            self.take(TelegramBroadcastMissing, id: id)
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
