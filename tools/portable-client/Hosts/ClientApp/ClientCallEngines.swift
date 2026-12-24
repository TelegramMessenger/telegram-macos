#if CLIENT_CALLS
import CallEngine
#endif
import Postbox
import TelegramCore
import TelegramEngineBackend

enum ClientCallEngines {
    #if CLIENT_CALLS
    static let versions = CallInstance.versions.map { CallSessionManagerImplementationVersion(version: $0, supportsVideo: false) }

    static func make(_ session: CallSession, for account: Account, proxy: ProxyServerSettings?, devices: LoomAppDataCallDevices.Chosen) -> ClientCallEngine? {
        guard case let .active(id, key, _, connections, _, version, parameters, allowsP2P, _) = session.state, versions.contains(where: { $0.version == version }) else { return nil }
        return OngoingCallContext(account: account, callSessionManager: account.callSessionManager, internalId: session.id, proxyServer: proxy, key: key, isOutgoing: session.isOutgoing, camera: nil,
                                  connections: connections, version: version, customParameters: parameters, opusDnnWeights: nil, allowP2P: allowsP2P, logName: "\(id.id)_\(id.accessHash)", audio: .system(input: devices.input, output: devices.output))
    }

    static func join(_ calls: ClientCalls, _ target: ClientRoomTarget, engine: TelegramEngine, configuration: AppConfiguration, devices: LoomAppDataCallDevices, manager: AccountManager<TelegramAccountManagerTypes>) throws -> ClientRoom? {
        try ClientGroupCall(calls, target, engine: engine, configuration: configuration, devices: devices, manager: manager)
    }

    static func prepareToQuit() { CallInstance.prepareToQuit() }
    #else
    static let versions: [CallSessionManagerImplementationVersion] = []

    static func make(_ session: CallSession, for account: Account, proxy: ProxyServerSettings?, devices: LoomAppDataCallDevices.Chosen) -> ClientCallEngine? { nil }
    static func join(_ calls: ClientCalls, _ target: ClientRoomTarget, engine: TelegramEngine, configuration: AppConfiguration, devices: LoomAppDataCallDevices, manager: AccountManager<TelegramAccountManagerTypes>) throws -> ClientRoom? { nil }
    static func prepareToQuit() {}
    #endif
}

#if CLIENT_CALLS
extension OngoingCallContext: ClientCallEngine {}
#endif
