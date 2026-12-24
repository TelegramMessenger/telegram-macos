import CallEngine
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public typealias CallIncomingAudioHandler = (_ ssrc: UInt32, _ sampleRate: Int, _ samples: Data) -> Void

func callServers(_ connections: [CallSessionConnection]) -> [CallInstance.Server] {
    let reflectors = connections.compactMap { connection -> Int64? in
        guard case let .reflector(reflector) = connection else { return nil }
        return reflector.id
    }.sorted()
    var seen: [CallSessionConnection] = []
    return connections.flatMap { connection -> [CallInstance.Server] in
        guard !seen.contains(connection) else { return [] }
        seen.append(connection)
        switch connection {
        case let .reflector(value):
            let id = UInt8(truncatingIfNeeded: (reflectors.lastIndex(of: value.id) ?? 0) + 1)
            return [value.ip, value.ipv6].filter { !$0.isEmpty }.map {
                .turn(host: $0, port: UInt16(truncatingIfNeeded: value.port), login: "reflector", password: hexString(value.peerTag), reflector: id)
            }
        case let .webRtcReflector(value):
            let port = UInt16(truncatingIfNeeded: value.port)
            return [value.ip, value.ipv6].filter { !$0.isEmpty }.flatMap { host -> [CallInstance.Server] in
                (value.hasStun ? [.stun(host: host, port: port)] : []) + (value.hasTurn ? [.turn(host: host, port: port, login: value.username, password: value.password)] : [])
            }
        }
    }
}

private let callLogsLimit = 20

public func callLogsPath(account: Account) -> String {
    return account.basePath + "/calls"
}

private func cleanupCallLogs(account: Account) {
    let path = callLogsPath(account: account)
    let fileManager = FileManager.default
    if !fileManager.fileExists(atPath: path, isDirectory: nil) {
        try? fileManager.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: nil)
    }
    
    var files: [(URL, Date)] = []
    if let enumerator = FileManager.default.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants], errorHandler: nil) {
        for url in enumerator {
            if let url = url as? URL, let date = (try? url.resourceValues(forKeys: Set([.contentModificationDateKey])))?.contentModificationDate {
                files.append((url, date))
            }
        }
    }
    for url in callLogsToRemove(files, limit: callLogsLimit) {
        try? fileManager.removeItem(at: url)
    }
}

func callLogsToRemove(_ files: [(URL, Date)], limit: Int) -> [URL] {
    guard files.count > limit else {
        return []
    }
    return files.sorted(by: { $0.1 < $1.1 }).prefix(files.count - limit).map { $0.0 }
}

extension OngoingCallContextState {
    init(hasVideo: Bool) {
        self.init(state: .initializing, videoState: hasVideo ? .active : .inactive, remoteVideoState: .inactive, remoteAudioState: .active, remoteBatteryLevel: .normal, remoteAspectRatio: 0)
    }

    mutating func apply(_ event: CallInstance.Event) {
        switch event {
        case .connecting: state = .initializing
        case .connected: state = .connected
        case .reconnecting: state = .reconnecting
        case .failed: state = .failed
        case let .remoteMedia(isAudioActive, video):
            remoteAudioState = isAudioActive ? .active : .muted
            switch video {
            case .inactive: remoteVideoState = .inactive
            case .paused: remoteVideoState = .paused
            case .active: remoteVideoState = .active
            }
        case let .remoteBattery(isLow): remoteBatteryLevel = isLow ? .low : .normal
        case let .remoteAspect(aspect): remoteAspectRatio = aspect
        case .signalBars, .audioLevel, .signaling: break
        }
    }
}

private let setupLogs: Void = CallInstance.setLog { Logger.shared.log("TGVOIP", $0) }

public final class OngoingCallContext {
    public static let supportsOpusDred = true
    public static let maxLayer = CallInstance.maxLayer
    static let referenceImplementationVersions: Set<String> = ["10.0.0", "11.0.0", "14.0.0"]

    public static func ignoresInitialAudioDevices(version: String) -> Bool {
        referenceImplementationVersions.contains(version)
    }

    public static func versions(includeExperimental _: Bool, includeReference: Bool) -> [(version: String, supportsVideo: Bool)] {
        CallInstance.versions.map { (version: $0, supportsVideo: true) }
    }

    private final class Native {
        var instance: CallInstance?
        var status: OngoingCallContextState

        init(_ status: OngoingCallContextState) { self.status = status }
    }

    private let queue = Queue()
    private let account: Account
    private let logPath: String
    private let native: Native
    private let update: (CallSession.CallType) -> Void
    private let contextState = Promise<OngoingCallContextState?>(nil)
    private let receptionPromise = Promise<Int32?>(4)
    private let audioLevelPromise = ValuePromise<Float>(0.0, ignoreRepeated: true)
    private let tempLogFile = TempBox.shared.tempFile(fileName: "CallLog.txt")
    private let tempStatsLogFile = TempBox.shared.tempFile(fileName: "CallStats.json")
    private var didReportCallAsVideo = false
    private var signalingDataDisposable: Disposable?

    public var state: Signal<OngoingCallContextState?, NoError> { contextState.get() }
    public var reception: Signal<Int32?, NoError> { receptionPromise.get() }
    public var audioLevel: Signal<Float, NoError> { audioLevelPromise.get() }

    public init(account: Account, callSessionManager: CallSessionManager, internalId: CallSessionInternalId, proxyServer: ProxyServerSettings?, key: Data, isOutgoing: Bool, camera: CallCamera?, connections: CallSessionConnectionSet, version: String, customParameters: String?, opusDnnWeights: Data?, allowP2P: Bool, logName: String, audio: CallInstance.Audio) {
        setupLogs
        self.account = account
        logPath = logName.isEmpty ? "" : callLogsPath(account: account) + "/" + logName + ".log"
        native = Native(.init(hasVideo: camera != nil))
        update = { [weak callSessionManager] in callSessionManager?.updateCallType(internalId: internalId, type: $0) }
        cleanupCallLogs(account: account)

        var configuration = CallInstance.Configuration(version: version, key: key, isOutgoing: isOutgoing)
        if let proxyServer, case let .socks5(username, password) = proxyServer.connection {
            configuration.proxy = .init(host: proxyServer.host, port: UInt16(truncatingIfNeeded: proxyServer.port), login: username ?? "", password: password ?? "")
        }
        configuration.servers = callServers([connections.primary] + connections.alternatives)
        configuration.allowsP2P = allowP2P
        configuration.customParameters = customParameters
        configuration.opusWeights = opusDnnWeights
        configuration.logPath = tempLogFile.path
        configuration.statisticsPath = tempStatsLogFile.path
        configuration.audio = audio

        queue.sync {
            native.instance = CallInstance(configuration, camera: camera, queue: queue.queue) { [weak self, weak callSessionManager] event in
                switch event {
                case let .signaling(data): callSessionManager?.sendSignalingData(internalId: internalId, data: data)
                case let .signalBars(bars): self?.receptionPromise.set(.single(bars))
                case let .audioLevel(level): self?.audioLevelPromise.set(level)
                default: self?.change { $0.apply(event) }
                }
            }
        }
        if native.instance == nil { queue.async { self.change { $0.state = .failed } } }
        signalingDataDisposable = callSessionManager.beginReceivingCallSignalingData(internalId: internalId) { [weak self] list in
            self?.withInstance { instance in list.forEach(instance.receive(signaling:)) }
        }
    }

    deinit {
        let native = self.native
        queue.async { native.instance = nil }
        signalingDataDisposable?.dispose()
    }

    private func change(_ change: (inout OngoingCallContextState) -> Void) {
        let previous = native.status
        change(&native.status)
        guard native.status != previous else { return }
        if native.status.videoState == .active, !didReportCallAsVideo {
            didReportCallAsVideo = true
            update(.video)
        }
        contextState.set(.single(native.status))
    }

    private func withInstance(_ action: @escaping (CallInstance) -> Void) {
        queue.async { self.native.instance.map(action) }
    }

    func setCaptionAudioHandler(_ handler: CallIncomingAudioHandler?) {
        withInstance { $0.tapAudio(handler) }
    }

    public func stop(callId: CallId? = nil, debugLogValue: Promise<String?>) {
        withInstance { instance in
            self.native.instance = nil
            instance.stop { traffic in
                let delta = NetworkUsageStatsConnectionsEntry(
                    cellular: NetworkUsageStatsDirectionsEntry(incoming: traffic.receivedCellular, outgoing: traffic.sentCellular),
                    wifi: NetworkUsageStatsDirectionsEntry(incoming: traffic.receivedWifi, outgoing: traffic.sentWifi))
                updateAccountNetworkUsageStats(account: self.account, category: .call, delta: delta)
                guard !self.logPath.isEmpty else { return }
                let statsLogPath = self.logPath + ".json"
                try? FileManager.default.createDirectory(atPath: callLogsPath(account: self.account), withIntermediateDirectories: true)
                try? FileManager.default.moveItem(atPath: self.tempLogFile.path, toPath: self.logPath)
                try? FileManager.default.moveItem(atPath: self.tempStatsLogFile.path, toPath: statsLogPath)
                if callId != nil, let statistics = try? String(contentsOfFile: statsLogPath, encoding: .utf8) {
                    debugLogValue.set(.single(statistics))
                }
            }
        }
    }

    public func setIsMuted(_ value: Bool) { withInstance { $0.setMuted(value) } }
    public func switchAudioOutput(_ deviceId: String) { withInstance { $0.setAudioOutput(deviceId) } }
    public func switchAudioInput(_ deviceId: String) { withInstance { $0.setAudioInput(deviceId) } }

    public func requestVideo(_ camera: CallCamera) {
        withInstance { instance in
            guard self.native.status.videoState != .active else { return }
            instance.setCamera(camera)
            self.change { $0.videoState = .active }
        }
    }

    public func disableVideo() {
        withInstance { instance in
            instance.setCamera(nil)
            self.change { $0.videoState = .inactive }
        }
    }

    public var incomingVideo: Signal<CallPicture, NoError> {
        Signal { [weak self] subscriber in
            let disposable = MetaDisposable()
            self?.withInstance { instance in
                let video = instance.incomingVideo(subscriber.putNext)
                disposable.set(ActionDisposable { video?.close() })
            }
            return disposable
        }
    }
}

public extension CallCamera {
    var pictures: Signal<CallPicture, NoError> {
        Signal { [weak self] subscriber in
            let video = self?.video(subscriber.putNext)
            return ActionDisposable { video?.close() }
        }
    }
}
