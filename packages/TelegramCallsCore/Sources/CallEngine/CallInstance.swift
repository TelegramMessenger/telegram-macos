import CCallEngine
import Foundation

public final class CallInstance: EngineSession {
    public struct Server: Equatable {
        public let host: String
        public let port: UInt16
        public let login: String
        public let password: String
        public let reflector: UInt8
        public let isTurn: Bool

        public static func stun(host: String, port: UInt16) -> Server {
            Server(host: host, port: port, login: "", password: "", reflector: 0, isTurn: false)
        }

        public static func turn(host: String, port: UInt16, login: String, password: String, reflector: UInt8 = 0) -> Server {
            Server(host: host, port: port, login: login, password: password, reflector: reflector, isTurn: true)
        }
    }

    public struct Proxy: Equatable {
        public let host: String
        public let port: UInt16
        public let login: String
        public let password: String

        public init(host: String, port: UInt16, login: String, password: String) {
            (self.host, self.port, self.login, self.password) = (host, port, login, password)
        }
    }

    public struct Configuration {
        public var version: String
        public var key: Data
        public var isOutgoing: Bool
        public var servers: [Server] = []
        public var proxy: Proxy?
        public var allowsP2P = false
        public var customParameters: String?
        public var opusWeights: Data?
        public var logPath = ""
        public var statisticsPath = ""
        public var audio = Audio.system(input: "", output: "")

        public init(version: String, key: Data, isOutgoing: Bool) {
            (self.version, self.key, self.isOutgoing) = (version, key, isOutgoing)
        }
    }

    public struct Traffic: Equatable {
        public let sentWifi, receivedWifi, sentCellular, receivedCellular: Int64
    }

    public enum VideoActivity { case inactive, paused, active }

    public enum Event: Equatable {
        case connecting, connected, reconnecting, failed
        case signalBars(Int32)
        case audioLevel(Float)
        case remoteMedia(isAudioActive: Bool, video: VideoActivity)
        case remoteBattery(isLow: Bool)
        case remoteAspect(Float)
        case signaling(Data)
    }

    public static let maxLayer: Int32 = 92
    public static let versions: [String] = (0 ..< call_engine_version_count()).map { String(cString: call_engine_version($0)) }

    public static func prepareToQuit() { call_engine_prepare_to_quit() }
    public static func setLog(_ handler: @escaping (String) -> Void) { CallWakes.shared.setLog(handler) }

    private let report: (Event) -> Void
    private var stopped: ((Traffic) -> Void)?

    public init?(_ configuration: Configuration, camera: CallCamera?, queue: DispatchQueue, handle: @escaping (Event) -> Void) {
        var options = CallEngineOptions()
        options.maxLayer = Self.maxLayer
        options.isOutgoing = configuration.isOutgoing
        options.allowsP2P = configuration.allowsP2P
        if case let .external(isProcessed) = configuration.audio { (options.audio, options.isAudioProcessed) = (.external, isProcessed) }
        report = handle
        super.init(call_engine_call(options), queue: queue)
        for server in configuration.servers {
            call_engine_add_server(id, .init(reflector: server.reflector, port: server.port, isTurn: server.isTurn), server.host, server.login, server.password)
        }
        if let proxy = configuration.proxy { call_engine_set_proxy(id, proxy.host, proxy.port, proxy.login, proxy.password) }
        var texts: [(CallEngineText, String)] = [(.version, configuration.version), (.logPath, configuration.logPath), (.statisticsPath, configuration.statisticsPath)]
        configuration.customParameters.map { texts.append((.customParameters, $0)) }
        guard call_engine_set_key(id, [UInt8](configuration.key), configuration.key.count),
              start(texts: texts, audio: configuration.audio, opusWeights: configuration.opusWeights, camera: camera) else { return nil }
    }

    public func stop(_ completion: @escaping (Traffic) -> Void) {
        guard !isStopped else { return }
        stopped = completion
        stop()
    }

    public func receive(signaling data: Data) { call_engine_receive_signaling(id, [UInt8](data), data.count) }
    public func incomingVideo(_ show: @escaping (CallPicture) -> Void) -> CallVideo? { CallVideo(source: id, show: show) }

    override func handle(_ event: CallEngineEvent) {
        switch event.kind {
        case .connecting: report(.connecting)
        case .connected: report(.connected)
        case .reconnecting: report(.reconnecting)
        case .failed: report(.failed)
        case .signalBars: report(.signalBars(event.bars))
        case .audioLevel: report(.audioLevel(event.value))
        case .remoteMedia: report(.remoteMedia(isAudioActive: event.flag, video: .init(event.video)))
        case .remoteBattery: report(.remoteBattery(isLow: event.flag))
        case .remoteAspect: report(.remoteAspect(event.value))
        case .signaling: report(.signaling(bytes(of: event)))
        case .stopped:
            stopped?(.init(sentWifi: event.sentWifi, receivedWifi: event.receivedWifi, sentCellular: event.sentCellular, receivedCellular: event.receivedCellular))
            stopped = nil
        default: break
        }
    }
}

private extension CallInstance.VideoActivity {
    init(_ activity: CallEngineVideoActivity) {
        switch activity {
        case .inactive: self = .inactive
        case .paused: self = .paused
        case .active: self = .active
        }
    }
}
