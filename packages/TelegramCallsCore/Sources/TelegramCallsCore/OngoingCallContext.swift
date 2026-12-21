import Foundation
import SwiftSignalKit
import TelegramCore
import InAppSettings
import Postbox
import TgVoipWebrtc
import TelegramVoip
import TelegramUtils

func callConnectionDescriptionsWebrtc(_ connection: CallSessionConnection, idMapping: [Int64: UInt8]) -> [OngoingCallConnectionDescriptionWebrtc] {
    let addresses: [String]
    let credentials: (id: UInt8, stun: Bool, turn: Bool, port: Int32, user: String, password: String)
    switch connection {
    case let .reflector(reflector):
        guard let id = idMapping[reflector.id] else { return [] }
        addresses = [reflector.ip, reflector.ipv6]
        credentials = (id, false, true, reflector.port, "reflector", hexString(reflector.peerTag))
    case let .webRtcReflector(reflector):
        addresses = [reflector.ip, reflector.ipv6]
        credentials = (0, reflector.hasStun, reflector.hasTurn, reflector.port, reflector.username, reflector.password)
    }
    return addresses.filter { !$0.isEmpty }.map { address in
        OngoingCallConnectionDescriptionWebrtc(
            reflectorId: credentials.id, hasStun: credentials.stun, hasTurn: credentials.turn, hasTcp: false,
            ip: address, port: credentials.port, username: credentials.user, password: credentials.password
        )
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

private let setupLogs: Bool = {
    OngoingCallThreadLocalContextWebrtc.setupLoggingFunction({ value in
        if let value = value {
            Logger.shared.log("TGVOIP", value)
        }
    })
    return true
}()

public struct OngoingCallContextState: Equatable {
    public enum State {
        case initializing
        case connected
        case reconnecting
        case failed
    }
    
    public enum VideoState: Equatable {
        case notAvailable
        case inactive
        case active
        case paused
    }
    
    public enum RemoteVideoState: Equatable {
        case inactive
        case active
        case paused
    }
    
    public enum RemoteAudioState: Equatable {
        case active
        case muted
    }
    
    public enum RemoteBatteryLevel: Equatable {
        case normal
        case low
    }
    
    public let state: State
    public let videoState: VideoState
    public let remoteVideoState: RemoteVideoState
    public let remoteAudioState: RemoteAudioState
    public let remoteBatteryLevel: RemoteBatteryLevel
    public let remoteAspectRatio: Float
    public init(state: State, videoState: VideoState, remoteVideoState: RemoteVideoState, remoteAudioState: RemoteAudioState, remoteBatteryLevel: RemoteBatteryLevel, remoteAspectRatio: Float) {
        self.state = state
        self.videoState = videoState
        self.remoteVideoState = remoteVideoState
        self.remoteAudioState = remoteAudioState
        self.remoteBatteryLevel = remoteBatteryLevel
        self.remoteAspectRatio = remoteAspectRatio
    }
}

final class OngoingCallThreadLocalContextQueueImpl: NSObject, OngoingCallThreadLocalContextQueueWebrtc {
    
    
    private let queue: Queue
    
    init(queue: Queue) {
        self.queue = queue
        
        super.init()
    }
    
    func dispatch(_ f: @escaping () -> Void) {
        self.queue.async(f)
    }
    
    func isCurrent() -> Bool {
        return self.queue.isCurrent()
    }
    
    func scheduleBlock(_ f: @escaping () -> Void, after timeout: Double) -> GroupCallDisposable {
        let timer = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: f, queue: self.queue)
        timer.start()
        return GroupCallDisposable(block: timer.invalidate)
    }
}

private func ongoingNetworkTypeForTypeWebrtc(_ type: NetworkType) -> OngoingCallNetworkTypeWebrtc {
    switch type {
    case .none:
        return .wifi
    case .wifi:
        return .wifi
    }
}

private func ongoingDataSavingForTypeWebrtc(_ type: VoiceCallDataSaving) -> OngoingCallDataSavingWebrtc {
    switch type {
    case .never:
        return .never
    case .cellular:
        return .cellular
    case .always:
        return .always
    }
}

private final class NativeCallContext {
    var value: OngoingCallThreadLocalContextWebrtc?
}

private extension OngoingCallContextState.State {
    init(_ state: OngoingCallStateWebrtc) {
        switch state {
        case .initializing:
            self = .initializing
        case .connected:
            self = .connected
        case .failed:
            self = .failed
        case .reconnecting:
            self = .reconnecting
        default:
            self = .failed
        }
    }
}

public final class OngoingCallContext {
    public static let supportsOpusDred = true

    private let queue = Queue()
    private let account: Account
    private let logPath: String
    
    private let nativeContext = NativeCallContext()
    
    private let contextState = Promise<OngoingCallContextState?>(nil)
    public var state: Signal<OngoingCallContextState?, NoError> {
        return self.contextState.get()
    }
    
    private var didReportCallAsVideo: Bool = false
    
    
    private var signalingDataDisposable: Disposable?
    
    private let receptionPromise = Promise<Int32?>(nil)
    public var reception: Signal<Int32?, NoError> {
        return self.receptionPromise.get()
    }
    
    private let audioLevelPromise = ValuePromise<Float>(0.0, ignoreRepeated: true)
       public var audioLevel: Signal<Float, NoError> {
           return self.audioLevelPromise.get()
       }

    
    private var networkTypeDisposable: Disposable?
    
    private let tempLogFile: TempBoxFile
    private let tempStatsLogFile: TempBoxFile
    
    
    public static var maxLayer: Int32 {
        return OngoingCallThreadLocalContextWebrtc.maxLayer()
    }
    
    static let referenceImplementationVersions: Set<String> = ["10.0.0", "11.0.0", "14.0.0"]
    
    public static func ignoresInitialAudioDevices(version: String) -> Bool {
        return referenceImplementationVersions.contains(version)
    }
    
    public static func versions(includeExperimental _: Bool, includeReference: Bool) -> [(version: String, supportsVideo: Bool)] {
        OngoingCallThreadLocalContextWebrtc.versions(withIncludeReference: includeReference).map { (version: $0, supportsVideo: true) }
    }

    
    public init(account: Account, callSessionManager: CallSessionManager, internalId: CallSessionInternalId, proxyServer: ProxyServerSettings?, initialNetworkType: NetworkType, updatedNetworkType: Signal<NetworkType, NoError>, serializedData: String?, dataSaving: VoiceCallDataSaving, derivedState: VoipDerivedState, key: Data, isOutgoing: Bool, video: OngoingCallVideoCapturer?, connections: CallSessionConnectionSet, maxLayer: Int32, version: String, customParameters: String?, opusDnnWeights: Data?, allowP2P: Bool, enableTCP: Bool, enableStunMarking: Bool, logName: String, preferredVideoCodec: String?, inputDeviceId: String?, outputDeviceId: String?) {
        let _ = setupLogs
        OngoingCallThreadLocalContextWebrtc.applyServerConfig(serializedData)
        
        self.account = account
        self.logPath = logName.isEmpty ? "" : callLogsPath(account: self.account) + "/" + logName + ".log"
        _ = self.logPath
        self.tempLogFile = TempBox.shared.tempFile(fileName: "CallLog.txt")
        let tempLogPath = self.tempLogFile.path
        
        
        self.tempStatsLogFile = TempBox.shared.tempFile(fileName: "CallStats.json")
        let tempStatsLogPath = self.tempStatsLogFile.path

        let queue = self.queue
        
        cleanupCallLogs(account: account)
        queue.sync {
            
            var voipProxyServer: VoipProxyServerWebrtc?
            if let proxyServer = proxyServer {
                switch proxyServer.connection {
                case let .socks5(username, password):
                    voipProxyServer = VoipProxyServerWebrtc(host: proxyServer.host, port: proxyServer.port, username: username, password: password)
                case .mtp, .web:
                    break
                }
            }
            
            let unfilteredConnections = [connections.primary] + connections.alternatives
            
            var reflectorIdList: [Int64] = []
            for connection in unfilteredConnections {
                switch connection {
                case let .reflector(reflector):
                    reflectorIdList.append(reflector.id)
                case .webRtcReflector:
                    break
                }
            }
            
            reflectorIdList.sort()
            
            var reflectorIdMapping: [Int64: UInt8] = [:]
            for i in 0 ..< reflectorIdList.count {
                reflectorIdMapping[reflectorIdList[i]] = UInt8(i + 1)
            }
            
            var processedConnections: [CallSessionConnection] = []
            var filteredConnections: [OngoingCallConnectionDescriptionWebrtc] = []
            for connection in unfilteredConnections {
                if processedConnections.contains(connection) {
                    continue
                }
                processedConnections.append(connection)
                filteredConnections.append(contentsOf: callConnectionDescriptionsWebrtc(connection, idMapping: reflectorIdMapping))
            }
            
            for connection in filteredConnections {
                if connection.username == "reflector" {
                    _ = dataWithHexString(connection.password)
                    break
                }
            }

            let context = OngoingCallThreadLocalContextWebrtc(version: version, queue: OngoingCallThreadLocalContextQueueImpl(queue: queue), proxy: voipProxyServer, networkType: ongoingNetworkTypeForTypeWebrtc(initialNetworkType), dataSaving: ongoingDataSavingForTypeWebrtc(dataSaving), derivedState: derivedState.data, key: key, isOutgoing: isOutgoing, connections: filteredConnections, maxLayer: maxLayer, allowP2P: allowP2P, allowTCP: enableTCP, enableStunMarking: enableStunMarking, logPath: tempLogPath, statsLogPath: tempStatsLogPath, sendSignalingData: { [weak callSessionManager] data in
                callSessionManager?.sendSignalingData(internalId: internalId, data: data)
            }, videoCapturer: video?.impl, preferredVideoCodec: preferredVideoCodec, inputDeviceId: inputDeviceId ?? "", outputDeviceId: outputDeviceId ?? "", customParameters: customParameters, opusDnnWeights: opusDnnWeights)
            
            
            self.nativeContext.value = context
            context.stateChanged = { [weak self, weak callSessionManager] state, videoState, remoteVideoState, remoteAudioState, remoteBatteryLevel, remotePreferredAspectRatio in
                queue.async {
                    guard let self else { return }
                    
                    let mappedState = OngoingCallContextState.State(state)
                    let mappedVideoState: OngoingCallContextState.VideoState = switch videoState {
                    case .inactive: .inactive
                    case .active: .active
                    case .paused: .paused
                    @unknown default: .notAvailable
                    }
                    let mappedRemoteVideoState: OngoingCallContextState.RemoteVideoState = switch remoteVideoState {
                    case .inactive: .inactive
                    case .active: .active
                    case .paused: .paused
                    @unknown default: .inactive
                    }
                    let mappedRemoteAudioState: OngoingCallContextState.RemoteAudioState = switch remoteAudioState {
                    case .active: .active
                    case .muted: .muted
                    @unknown default: .active
                    }
                    let mappedRemoteBatteryLevel: OngoingCallContextState.RemoteBatteryLevel = switch remoteBatteryLevel {
                    case .normal: .normal
                    case .low: .low
                    @unknown default: .normal
                    }
                    if case .active = mappedVideoState, !self.didReportCallAsVideo {
                        self.didReportCallAsVideo = true
                        callSessionManager?.updateCallType(internalId: internalId, type: .video)
                    }
                    self.contextState.set(.single(OngoingCallContextState(state: mappedState, videoState: mappedVideoState, remoteVideoState: mappedRemoteVideoState, remoteAudioState: mappedRemoteAudioState, remoteBatteryLevel: mappedRemoteBatteryLevel, remoteAspectRatio: remotePreferredAspectRatio)))

                }
            }
            self.receptionPromise.set(.single(4))
            context.signalBarsChanged = { [weak self] signalBars in
                self?.receptionPromise.set(.single(signalBars))
            }
            context.audioLevelUpdated = { [weak self] level in
                self?.audioLevelPromise.set(level)
            }

            
            self.networkTypeDisposable = (updatedNetworkType
                |> deliverOn(queue)).start(next: { [weak self] networkType in
                    self?.withContext { context in
                        context.setNetworkType(ongoingNetworkTypeForTypeWebrtc(networkType))
                    }
                })
        }
        
        
        
        self.signalingDataDisposable = callSessionManager.beginReceivingCallSignalingData(internalId: internalId, { [weak self] dataList in
            queue.async {
                self?.withContext { context in
                    dataList.forEach(context.addSignaling)
                }
            }
        })
    }
    
    deinit {
        let nativeContext = self.nativeContext
        self.queue.async {
            nativeContext.value = nil
        }
        self.signalingDataDisposable?.dispose()
        self.networkTypeDisposable?.dispose()
    }

    private func withContext(releasing: Bool = false, _ f: @escaping (OngoingCallThreadLocalContextWebrtc) -> Void) {
        self.queue.async {
            guard let context = self.nativeContext.value else { return }
            f(context)
            if releasing {
                self.nativeContext.value = nil
            }
        }
    }

    func setCaptionAudioHandler(_ handler: CallIncomingAudioHandler?) {
        let nativeHandler = makeNativeIncomingAudioHandler(handler)
        self.withContext { context in
            context.setIncomingAudioHandler(nativeHandler)
        }
    }

    public func stop(callId: CallId? = nil, debugLogValue: Promise<String?>) {
        let account = self.account
        let logPath = self.logPath
        let statsLogPath = logPath.isEmpty ? "" : logPath + ".json"
        let tempLogPath = self.tempLogFile.path
        let tempStatsLogPath = self.tempStatsLogFile.path
        
        self.withContext(releasing: true) { context in
            context.stop { debugLog, bytesSentWifi, bytesReceivedWifi, bytesSentMobile, bytesReceivedMobile in
                let delta = NetworkUsageStatsConnectionsEntry(
                    cellular: NetworkUsageStatsDirectionsEntry(
                        incoming: bytesReceivedMobile,
                        outgoing: bytesSentMobile),
                    wifi: NetworkUsageStatsDirectionsEntry(
                        incoming: bytesReceivedWifi,
                        outgoing: bytesSentWifi))
                updateAccountNetworkUsageStats(account: self.account, category: .call, delta: delta)
                
                if !logPath.isEmpty {
                    for (source, destination) in [(tempLogPath, logPath), (tempStatsLogPath, statsLogPath)] {
                        let logsPath = callLogsPath(account: account)
                        try? FileManager.default.createDirectory(atPath: logsPath, withIntermediateDirectories: true)
                        try? FileManager.default.moveItem(atPath: source, toPath: destination)
                    }
                }

                if callId != nil, !statsLogPath.isEmpty, let data = try? Data(contentsOf: URL(fileURLWithPath: statsLogPath)), let dataString = String(data: data, encoding: .utf8) {
                    debugLogValue.set(.single(dataString))
                }
            }
            let derivedState = context.getDerivedState()
            let _ = updateVoipDerivedStateInteractively(postbox: self.account.postbox, { _ in
                return VoipDerivedState(data: derivedState)
            }).start()
        }

    }
    
    public func setIsMuted(_ value: Bool) {
        self.withContext { context in
            context.setIsMuted(value)
        }
    }
    
    public func requestVideo(_ capturer: OngoingCallVideoCapturer) {
        self.withContext { context in
            context.requestVideo(capturer.impl)
        }
    }
    
    public func disableVideo() {
        self.withContext { context in
            context.disableVideo()
        }
    }
    
    public func switchAudioOutput(_ deviceId: String) {
        self.withContext { context in
            context.switchAudioOutput(deviceId)
        }
    }
    public func switchAudioInput(_ deviceId: String) {
        self.withContext { context in
            context.switchAudioInput(deviceId)
        }
    }
    public func video(isIncoming: Bool) -> Signal<OngoingGroupCallContext.VideoFrameData, NoError> {
        let queue = self.queue
        return Signal { [weak self] subscriber in
            let disposable = MetaDisposable()

            queue.async {
                guard let self else { return }
                self.withContext { context in
                    let innerDisposable = context.addVideoOutput(withIsIncoming: isIncoming, sink: { videoFrameData in
                        subscriber.putNext(OngoingGroupCallContext.VideoFrameData(frameData: videoFrameData))
                    })
                    disposable.set(ActionDisposable { innerDisposable.dispose() })
                }
            }

            return disposable
        }
    }
        

    
    public func makeIncomingVideoView(completion: @escaping (OngoingCallContextPresentationCallVideoView?) -> Void) {
        self.withContext { context in
            context.makeIncomingVideoView { view in
                guard let view else {
                    completion(nil)
                    return
                }
                completion(OngoingCallContextPresentationCallVideoView(
                    view: view,
                    setOnFirstFrameReceived: { [weak view] in view?.setOnFirstFrameReceived($0) },
                    getOrientation: { [weak view] in view.map { OngoingCallVideoOrientation($0.orientation) } ?? .rotation0 },
                    getAspect: { [weak view] in view?.aspect ?? 0 },
                    setOnOrientationUpdated: { [weak view] handler in
                        view?.setOnOrientationUpdated { handler?(OngoingCallVideoOrientation($0), $1) }
                    },
                    setVideoContentMode: { [weak view] in view?.setVideoContentMode($0) },
                    setOnIsMirroredUpdated: { [weak view] handler in
                        view?.setOnIsMirroredUpdated { handler?($0) }
                    },
                    setIsPaused: { [weak view] in view?.setIsPaused($0) },
                    renderToSize: { [weak view] in view?.render(to: $0, animated: $1) }
                ))
            }
        }
    }

}
