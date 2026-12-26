import LoomCore
import LoomTelegramAPI
import PlatformServices
import TelegramCore

public struct LoomSessionEnvironment {
    let renamed: String?, custom: String?, limit: Int, monochrome: Bool, language: String
    public init(renamed: String?, custom: String?, limit: Int, monochrome: Bool, language: String) {
        (self.renamed, self.custom, self.limit) = (renamed, custom, limit)
        (self.monochrome, self.language) = (monochrome, language)
    }
    package func list(_ state: ActiveSessionsContextState) -> Value {
        let rows = state.sessions.map { s in
            LoomAppData.sessionRow(id: String(s.hash), current: s.isCurrent, deviceModel: s.deviceModel, appName: s.appName, apiId: s.apiId, appVersion: s.appVersion,
                platform: s.platform, systemVersion: s.systemVersion, ip: s.ip, country: s.country, activityDate: s.activityDate, passwordPending: s.flags.contains(.passwordPending), simBindPrimary: s.flags.contains(.simBindPrimary))
        }
        return LoomAppData.sessionList(loading: state.isLoadingMore, sessions: rows, deviceModel: renamed, ttlDays: state.ttlDays, monochrome: monochrome, customName: custom, limit: limit)
    }
    package func details(_ s: RecentAccountSession) -> Value {
        LoomAppData.sessionDetails(device: s.deviceModel, renamedDevice: s.isCurrent ? renamed : nil, customName: custom, limit: limit, monochrome: monochrome,
            app: s.appName, apiId: s.apiId, version: s.appVersion, platform: s.platform, system: s.systemVersion, official: s.flags.contains(.isOfficial),
            ip: s.ip, country: s.country, region: s.region, secret: s.flags.contains(.acceptsSecretChats), calls: s.flags.contains(.acceptsIncomingCalls),
            activityDate: s.activityDate, creationDate: s.creationDate, languageCode: language, simBindPrimary: s.flags.contains(.simBindPrimary), canPreviewLocation: Platform.current.geocoder.isSupported)
    }
}
