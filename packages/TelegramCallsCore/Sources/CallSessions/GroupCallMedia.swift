import BroadcastPlayback
import CallEngine
import CallParts
import CallRules
import Foundation
import HLSPlayback
import SwiftSignalKit
import TelegramCore

package func broadcastNetworkClass(_ type: NetworkType) -> HLSNetworkClass {
    if case .none = type { HLSNetworkClass("none") } else { HLSNetworkClass("wifi") }
}

package final class BroadcastToken: BroadcastCancellable {
    package private(set) var isCancelled = false
    private let disposable = MetaDisposable()

    package init() {}

    package func set(_ disposable: Disposable) { self.disposable.set(disposable) }

    package func cancel() {
        isCancelled = true
        disposable.dispose()
    }
}

package struct GroupCallBroadcastStream {
    let callId, accessHash: Int64
    let isExternal: Bool
}

package final class GroupCallBroadcastParts {
    private let calls: TelegramEngine.Calls
    private let queue: Queue
    private let stream: GroupCallBroadcastStream
    private var source: AudioBroadcastDataSource?

    package init(engine: TelegramEngine, queue: Queue, stream: GroupCallBroadcastStream) {
        (calls, self.queue, self.stream) = (engine.calls, queue, stream)
    }

    private func dataSource() -> Signal<AudioBroadcastDataSource?, NoError> {
        if let source { return .single(source) }
        return calls.getAudioBroadcastDataSource(callId: stream.callId, accessHash: stream.accessHash)
        |> deliverOn(queue)
        |> beforeNext { [weak self] in self?.source = $0 }
    }

    package func edge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> Disposable {
        let (calls, stream) = (calls, stream)
        let fallback = calls.serverTime() |> map { max(0, $0 - BroadcastLivePosition.partDurationMs) }
        let time = !stream.isExternal ? calls.serverTime() : dataSource() |> mapToSignal { source -> Signal<Int64, NoError> in
            guard let source else { return fallback }
            return calls.requestStreamState(dataSource: source, callId: stream.callId, accessHash: stream.accessHash) |> mapToSignal { state in
                state.map { .single($0.channels.first { $0.id == 1 }?.latestTimestamp ?? 0) } ?? fallback
            }
        }
        return (time |> deliverOn(queue)).start(next: { completion($0 > 0 ? .edge(reportedMs: $0) : .failed) })
    }

    package func load(_ request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome, Data?) -> Void) -> Disposable {
        let (calls, stream, queue) = (calls, stream, queue)
        let part = dataSource() |> mapToSignal { source -> Signal<GetAudioBroadcastPartResult?, NoError> in
            guard let source else { return .single(nil) |> delay(2, queue: queue) }
            let video: (channel: Int32, quality: BroadcastQuality)
            switch request.kind {
            case .audio:
                return calls.getAudioBroadcastPart(dataSource: source, callId: stream.callId, accessHash: stream.accessHash, timestampIdMilliseconds: request.timestampMs, durationMilliseconds: BroadcastLivePosition.partDurationMs) |> map(Optional.init)
            case let .video(channel, quality): video = (channel, quality)
            case let .unified(quality): video = (1, quality)
            }
            return calls.getVideoBroadcastPart(dataSource: source, callId: stream.callId, accessHash: stream.accessHash, timestampIdMilliseconds: request.timestampMs, durationMilliseconds: BroadcastLivePosition.partDurationMs, channelId: video.channel, quality: Int32(video.quality.rawValue)) |> map(Optional.init)
        }
        return (part |> deliverOn(queue)).start(next: { part in
            switch part?.status {
            case let .data(data):
                completion(.data(bytes: Int64(data.count), responseTimestamp: part?.responseTimestamp ?? 0, info: BroadcastPartInfo()), data)
            case .notReady, nil: completion(.notReady, nil)
            case .resyncNeeded: completion(.resyncNeeded(responseTimestamp: part?.responseTimestamp ?? 0), nil)
            case .rejoinNeeded: completion(.rejoinNeeded, nil)
            }
        })
    }
}

package final class GroupCallMedia {
    package struct NetworkState: Equatable {
        var isConnected: Bool
        var isTransitioningFromBroadcastToRtc: Bool

        package init(isConnected: Bool = false, isTransitioningFromBroadcastToRtc: Bool = false) {
            self.isConnected = isConnected
            self.isTransitioningFromBroadcastToRtc = isTransitioningFromBroadcastToRtc
        }
    }

    private final class Native: BroadcastListenerPlatform {
        let queue: Queue
        var instance: GroupCallInstance?
        var parts: GroupCallBroadcastParts?
        var session: BroadcastListenerSession<Native>?
        var isConnected = false
        var channels: [GroupCallInstance.Channel]?
        let network = MetaDisposable()
        let rejoin: () -> Void

        init(queue: Queue, rejoin: @escaping () -> Void) { (self.queue, self.rejoin) = (queue, rejoin) }

        func close() {
            network.dispose()
            session?.stop()
            session = nil
            parts = nil
            instance?.stop {}
            instance = nil
        }

        var now: Double { GroupCallInstance.broadcastTime }

        func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable {
            let token = BroadcastToken()
            queue.after(max(0, delay)) { [weak self] in
                if self?.instance != nil, !token.isCancelled { action() }
            }
            return token
        }

        private func request(_ start: (GroupCallBroadcastParts, @escaping (() -> Void) -> Void) -> Disposable) -> BroadcastCancellable? {
            guard let parts else { return nil }
            let token = BroadcastToken()
            token.set(start(parts) { [weak self] answer in
                if self?.instance != nil, !token.isCancelled { answer() }
            })
            return token
        }

        func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable {
            if let request = request({ parts, answer in parts.edge { outcome in answer { completion(outcome) } } }) { return request }
            completion(.failed)
            return BroadcastToken()
        }

        func loadPart(_ request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome, CallPart?) -> Void) -> BroadcastCancellable {
            if let request = self.request({ [queue] parts, answer in
                parts.load(request) { outcome, data in
                    guard case let .data(bytes, timestamp, _) = outcome, let data else { return answer { completion(outcome, nil) } }
                    CallPart.read(data, isSound: request.kind == .audio) { part in
                        queue.async { answer { completion(.data(bytes: bytes, responseTimestamp: timestamp, info: BroadcastPartInfo(part)), part) } }
                    }
                }
            }) { return request }
            completion(.notReady, nil)
            return BroadcastToken()
        }

        func setPlaying(_ isPlaying: Bool) { instance?.setBroadcastPlaying(isPlaying) }
        func addAudio(_ part: CallPart, at timestampMs: Int64) { if case let .sound(sound) = part { instance?.addBroadcast(sound, at: timestampMs) } }
        func addVideo(_ part: CallPart, of endpointId: String, at timestampMs: Int64) { if case let .film(film) = part { instance?.addBroadcast(film, of: endpointId, at: timestampMs) } }
        func play(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int) { instance?.playBroadcast(from: segmentTimestampMs, at: hostTime, offset: offsetMs) }
        func requestRejoin() { rejoin() }
    }

    let queue = Queue()
    private let native: Native
    private let offers = Promise<(String, UInt32)>()
    private let states = ValuePromise(NetworkState(), ignoreRepeated: true)
    var joinPayload: Signal<(String, UInt32), NoError> { offers.get() |> runOn(queue) }
    var networkState: Signal<NetworkState, NoError> { states.get() |> runOn(queue) }
    let voices = ValuePipe<[GroupCallInstance.Voice]>()

    init(_ configuration: GroupCallInstance.Configuration, camera: CallCamera?, identify: @escaping ([UInt32], @escaping ([UInt32: Int64]) -> Void) -> Void, rejoin: (() -> Void)?) {
        native = Native(queue: queue, rejoin: rejoin ?? {})
        let (native, queue, offers, states, voices) = (native, queue, offers, states, voices)
        queue.async {
            native.instance = GroupCallInstance(configuration, camera: camera, queue: queue.queue) { [weak native] event in
                switch event {
                case let .connected(isConnected):
                    if let session = native?.session { session.setRtcConnected(isConnected) } else { states.set(.init(isConnected: isConnected)) }
                case let .join(payload, source): offers.set(.single((payload, source)))
                case let .voices(levels): voices.putNext(levels)
                case let .unknown(sources, request):
                    identify(sources) { users in queue.async { native?.instance?.identify(users, request: request) } }
                }
            }
            native.instance?.requestJoin()
            guard rejoin != nil, !configuration.isConference else { return }
            native.session = BroadcastListenerSession(platform: native)
            native.session?.networkStateUpdated = { states.set(.init(isConnected: $0.isConnected, isTransitioningFromBroadcastToRtc: $0.isTransitioningFromBroadcastToRtc)) }
        }
    }

    deinit {
        let native = self.native
        queue.async { native.close() }
    }

    private func with(_ action: @escaping (Native, GroupCallInstance) -> Void) {
        queue.async { [native] in native.instance.map { action(native, $0) } }
    }

    func stop() { queue.async { [native] in native.close() } }
    func join(response: String) { with { $1.join(response: response) } }
    func setMuted(_ isMuted: Bool) { with { $1.setMuted(isMuted) } }
    func setNoiseSuppressed(_ isSuppressed: Bool) { with { $1.setNoiseSuppressed(isSuppressed) } }
    func setAudioInput(_ device: String) { with { $1.setAudioInput(device) } }
    func setAudioOutput(_ device: String) { with { $1.setAudioOutput(device) } }
    func setCamera(_ camera: CallCamera?) { with { $1.setCamera(camera) } }
    func setVolume(_ volume: Double, of source: UInt32) { with { $1.setVolume(volume, of: source) } }
    func remove(_ sources: [UInt32]) { with { $1.remove(sources) } }
    func tapAudio(_ handler: CallIncomingAudioHandler?) { with { $1.tapAudio(handler) } }

    func setStream(_ stream: GroupCallBroadcastStream, engine: TelegramEngine) {
        with { [queue] native, _ in
            native.parts = GroupCallBroadcastParts(engine: engine, queue: queue, stream: stream)
            native.network.set((engine.account.networkType |> deliverOn(queue)).start(next: { [weak native] in native?.session?.setNetworkClass(broadcastNetworkClass($0)) }))
        }
    }

    func setMode(_ mode: BroadcastHandoffCoordinator.Mode, keepsBroadcast: Bool = false) {
        with { [offers] native, instance in
            if mode != .broadcast || native.isConnected {
                native.isConnected = mode == .rtc
                instance.setConnected(native.isConnected)
            }
            native.session?.setMode(mode, keepBroadcastIfWasEnabled: keepsBroadcast)
            if mode == .none {
                offers.set(.never())
                instance.requestJoin()
            }
        }
    }

    func setRequestedVideo(_ channels: [GroupCallInstance.Channel]) {
        with { native, instance in
            guard native.channels ?? [] != channels else { return }
            native.channels = channels
            instance.request(channels)
            native.session?.setRequestedVideoChannels(channels.map { .init(endpointId: $0.endpointId, minQuality: $0.minQuality.broadcast, maxQuality: $0.maxQuality.broadcast) })
        }
    }

    package func video(endpointId: String) -> Signal<CallPicture, NoError> {
        Signal { [weak self] subscriber in
            let disposable = MetaDisposable()
            self?.with { _, instance in
                let video = instance.video(endpointId, show: subscriber.putNext)
                disposable.set(ActionDisposable { video?.close() })
            }
            return disposable
        }
    }
}

private extension BroadcastPartInfo {
    init(_ part: CallPart?) {
        self.init()
        if case let .sound(sound) = part { (videoChannels, audioDurationMs) = (sound.videoChannels, sound.milliseconds) }
    }
}

private extension GroupCallInstance.Channel.Quality {
    var broadcast: BroadcastQuality {
        switch self {
        case .thumbnail: .thumbnail
        case .medium: .medium
        case .full: .full
        }
    }
}
