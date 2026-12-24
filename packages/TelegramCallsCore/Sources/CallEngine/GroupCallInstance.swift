import CCallEngine
import Foundation

public final class GroupCallInstance: EngineSession {
    public enum Video { case none, camera, screen }

    public struct Configuration {
        public var video = Video.none
        public var audio = Audio.system(input: "", output: "")
        public var isListener = false
        public var isConference = false
        public var isEncrypted = false
        public var conference: CallConference?
        public var usesReferenceEngine = false
        public var prefersVP8 = false
        public var dredLossPercent: Int32 = 0
        public var receivesDred = false
        public var opusWeights: Data?
        public var logPath = ""
        public var statisticsPath = ""

        public init() {}
    }

    public struct Voice: Equatable {
        public let source: UInt32
        public let level: Float
        public let isSpeaking: Bool

        public init(source: UInt32, level: Float, isSpeaking: Bool) { (self.source, self.level, self.isSpeaking) = (source, level, isSpeaking) }
    }

    public struct Channel: Equatable {
        public enum Quality { case thumbnail, medium, full }

        public struct Sources: Equatable {
            public let semantics: String
            public let ssrcs: [UInt32]

            public init(semantics: String, ssrcs: [UInt32]) { (self.semantics, self.ssrcs) = (semantics, ssrcs) }
        }

        public let audioSsrc: UInt32
        public let peerId: Int64
        public let endpointId: String
        public let ssrcGroups: [Sources]
        public let minQuality, maxQuality: Quality

        public init(audioSsrc: UInt32, peerId: Int64, endpointId: String, ssrcGroups: [Sources], minQuality: Quality, maxQuality: Quality) {
            (self.audioSsrc, self.peerId, self.endpointId, self.ssrcGroups, self.minQuality, self.maxQuality) = (audioSsrc, peerId, endpointId, ssrcGroups, minQuality, maxQuality)
        }
    }

    public enum Event: Equatable {
        case connected(Bool)
        case join(payload: String, source: UInt32)
        case voices([Voice])
        case unknown(sources: [UInt32], request: Int64)
    }

    private let report: (Event) -> Void
    private let conference: CallConference?
    private var stopped: (() -> Void)?

    public init(_ configuration: Configuration, camera: CallCamera?, queue: DispatchQueue, report: @escaping (Event) -> Void) {
        var options = CallEngineGroupOptions()
        options.conference = configuration.conference?.id ?? 0
        options.video = .init(configuration.video)
        if case let .external(isProcessed) = configuration.audio { (options.audio, options.isAudioProcessed) = (.external, isProcessed) }
        options.dredLossPercent = configuration.dredLossPercent
        options.isConference = configuration.isConference
        options.isEncrypted = configuration.isEncrypted
        options.isListener = configuration.isListener
        options.receivesDred = configuration.receivesDred
        options.usesReferenceEngine = configuration.usesReferenceEngine
        options.prefersVP8 = configuration.prefersVP8
        self.report = report
        conference = configuration.conference
        super.init(call_engine_group(options), queue: queue)
        _ = start(texts: [(.logPath, configuration.logPath), (.statisticsPath, configuration.statisticsPath)], audio: configuration.audio, opusWeights: configuration.opusWeights, camera: camera)
    }

    public func stop(_ completion: @escaping () -> Void) {
        guard !isStopped else { return }
        stopped = completion
        stop()
    }

    public func requestJoin() { call_engine_group_request_join(id) }
    public func join(response: String) { call_engine_group_join(id, response) }
    public func setConnected(_ isConnected: Bool) { call_engine_group_set_connected(id, isConnected) }
    public func setNoiseSuppressed(_ isSuppressed: Bool) { call_engine_group_set_noise_suppression(id, isSuppressed) }
    public func setVolume(_ volume: Double, of source: UInt32) { call_engine_group_set_volume(id, source, volume) }
    public func remove(_ sources: [UInt32]) { call_engine_group_remove(id, sources, sources.count) }

    public func video(_ endpointId: String, show: @escaping (CallPicture) -> Void) -> CallVideo? { CallVideo(source: id, endpoint: endpointId, show: show) }

    public func request(_ channels: [Channel]) {
        for channel in channels {
            call_engine_group_add_channel(id, .init(user: channel.peerId, source: channel.audioSsrc, smallest: .init(channel.minQuality), largest: .init(channel.maxQuality)), channel.endpointId)
            for group in channel.ssrcGroups { call_engine_group_add_channel_sources(id, group.semantics, group.ssrcs, group.ssrcs.count) }
        }
        call_engine_group_request_channels(id)
    }

    public func identify(_ users: [UInt32: Int64], request: Int64) {
        call_engine_group_identify(id, request, users.map { CallEngineMember(user: $0.value, key: 0, source: $0.key) }, users.count)
    }

    override func handle(_ event: CallEngineEvent) {
        switch event.kind {
        case .connected: report(.connected(true))
        case .connecting: report(.connected(false))
        case .joinPayload: report(.join(payload: String(decoding: bytes(of: event), as: UTF8.self), source: event.source))
        case .voices: report(.voices(voices(of: event)))
        case .unknownVoices: report(.unknown(sources: voices(of: event).map(\.source), request: event.request))
        case .stopped:
            stopped?()
            stopped = nil
        default: break
        }
    }

    private func voices(of event: CallEngineEvent) -> [Voice] {
        var voices = [CallEngineVoice](repeating: .init(), count: event.voiceCount)
        let count = call_engine_event_voices(id, &voices, event.voiceCount)
        return voices.prefix(count).map { Voice(source: $0.source, level: $0.level, isSpeaking: $0.isSpeaking) }
    }
}

private extension CallEngineQuality {
    init(_ quality: GroupCallInstance.Channel.Quality) {
        switch quality {
        case .thumbnail: self = .thumbnail
        case .medium: self = .medium
        case .full: self = .full
        }
    }
}

private extension CallEngineGroupVideo {
    init(_ video: GroupCallInstance.Video) {
        switch video {
        case .none: self = .none
        case .camera: self = .camera
        case .screen: self = .screen
        }
    }
}
