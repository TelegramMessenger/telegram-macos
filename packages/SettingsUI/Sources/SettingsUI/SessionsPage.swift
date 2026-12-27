import ApiCredentials
import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegramAPI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramScreenBackend
import TelegramTheme

final class SessionsPage: LoomAppDataHost, LoomBoundLibrary {
    private static let renamed = ValuePromise<String?>(nil, ignoreRepeated: true)
    private let context: any AccountContextProtocol

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
    }

    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("sessions") { self } }

    func observe(_ request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        if case .webSessions = request.fields { return websites(call, update) }
        return combineLatest(queue: .mainQueue(), context.activeSessionsContext.state, appearanceSignal, Self.renamed.get()).start(next: { state, appearance, renamed in
            let custom = ApiEnvironment.customDeviceModel, limit = ApiEnvironment.deviceModelMaxLength, monochrome = appearance.presentation.colors.parent.isMonochrome
            guard case let .session(key) = request.fields else {
                let rows = state.sessions.map { s in
                    LoomAppData.sessionRow(id: String(s.hash), current: s.isCurrent, deviceModel: s.deviceModel, appName: s.appName, apiId: s.apiId, appVersion: s.appVersion,
                        platform: s.platform, systemVersion: s.systemVersion, ip: s.ip, country: s.country, activityDate: s.activityDate, passwordPending: s.flags.contains(.passwordPending), simBindPrimary: s.flags.contains(.simBindPrimary))
                }
                return update(LoomAppData.sessionList(loading: state.isLoadingMore, sessions: rows, deviceModel: renamed, ttlDays: state.ttlDays, monochrome: monochrome, customName: custom, limit: limit))
            }
            guard let s = state.sessions.first(where: { $0.hash == Int64(key) }) else { return }
            update(LoomAppData.sessionDetails(device: s.deviceModel, renamedDevice: s.isCurrent ? renamed : nil, customName: custom, limit: limit, monochrome: monochrome,
                app: s.appName, apiId: s.apiId, version: s.appVersion, platform: s.platform, system: s.systemVersion, official: s.flags.contains(.isOfficial),
                ip: s.ip, country: s.country, region: s.region, secret: s.flags.contains(.acceptsSecretChats), calls: s.flags.contains(.acceptsIncomingCalls),
                activityDate: s.activityDate, creationDate: s.creationDate, languageCode: appearance.language.languageCode, simBindPrimary: s.flags.contains(.simBindPrimary), canPreviewLocation: Platform.current.geocoder.isSupported))
        }).dispose
    }

    private func websites(_ call: LoomCall, _ update: @escaping (Value) -> Void) -> () -> Void {
        combineLatest(queue: .mainQueue(), context.webSessions.state, HiddenChatsContext.context(for: context.account).visibility).start(next: { [account = context.account] state, visibility in
            let sites = state.sessions.compactMap { site in visibility.isVisible(site.botId) ? state.peers[site.botId].map { (site, $0) } : nil }
            LoomPeerAvatars.source(call, account: account)?.update(sites.map { $1._asPeer() })
            update(["ready": true, "loading": .bool(state.isLoadingMore), "count": .int(state.sessions.count), "items": .list(sites.map { site, bot in
                .record(LoomPeerRecord.name(bot).merging(["id": .string(String(site.hash)), "avatar": .string(LoomPeerAvatars.name(bot.id)), "domain": .string(site.domain), "browser": .string(site.browser),
                    "platform": .string(site.platform), "ip": .string(site.ip), "region": .string(site.region), "dateActive": .integer(site.dateActive)]) { $1 })
            })])
        }).dispose
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        let sessions = context.activeSessionsContext
        guard case let .renameDevice(name) = request.fields else { return sessions.loadMore() }
        ApiEnvironment.customDeviceModel = name
        guard let saved = ApiEnvironment.deviceModel else { return }
        call.ownerScreen?.afterDisappear = {
            Self.renamed.set(saved)
            sessions.loadMore()
        }
    }

    func write(_ request: LoomWriteRequest, call: LoomCall) {
        let sessions = context.activeSessionsContext, websites = context.webSessions
        let refusal: (TerminateSessionError) -> String = { $0 == .freshReset ? "freshReset" : "error" }
        switch request.fields {
        case let .setSessionTTL(days):
            call.complete(sessions.updateAuthorizationTTL(days: Int32(clamping: days)), error: { _ in
                sessions.loadMore()
                return "error"
            })
        case .terminateOthers: call.complete(sessions.removeOther() |> mapError(refusal), error: Value.string)
        case let .terminateSession(key): change(key, call) { $0.isCurrent ? .fail("error") : sessions.remove(hash: $0.hash) |> mapError(refusal) }
        case let .setAcceptance(key, setting, accepts):
            change(key, call) { session in
                (setting == "secret" ? sessions.updateSessionAcceptsSecretChats(session, accepts: accepts) : sessions.updateSessionAcceptsIncomingCalls(session, accepts: accepts)) |> mapError { _ in "error" }
            }
        case let .removeWebSession(hash?): disconnected(websites.remove(hash: hash), call)
        case .removeAllWebSessions: disconnected(websites.removeAll(), call)
        default: call.fail("invalid")
        }
    }

    private func change(_ key: String, _ call: LoomCall, _ change: @escaping (RecentAccountSession) -> Signal<Never, String>) {
        call.complete(context.activeSessionsContext.state |> take(1) |> castError(String.self) |> mapToSignal { state in
            state.sessions.first { $0.hash == Int64(key) }.map(change) ?? .fail("error")
        }, error: Value.string)
    }

    private func disconnected(_ removal: Signal<Bool, NoError>, _ call: LoomCall) {
        call.complete(removal |> castError(Void.self) |> mapToSignal { $0 ? .single(true) : .fail(()) }, value: Value.bool)
    }
}
