import Foundation
import InputDataUI
import LoomCore
import TelegramContext
import TelegramCore
import TelegramUtils

public struct LoginWidgetData {
    public let domain: String
    public let bot: EnginePeer
    public let clientData: MessageActionUrlAuthResult.ClientData?
    public let flags: MessageActionUrlAuthResult.Flags
    public let subject: MessageActionUrlSubject
    public let matchCodes: [String]?
    public let userIdHint: EnginePeer.Id?

    public init(domain: String, bot: EnginePeer, clientData: MessageActionUrlAuthResult.ClientData?, flags: MessageActionUrlAuthResult.Flags, subject: MessageActionUrlSubject, matchCodes: [String]? = nil, userIdHint: EnginePeer.Id? = nil) {
        self.domain = domain
        self.bot = bot
        self.clientData = clientData
        self.flags = flags
        self.subject = subject
        self.matchCodes = matchCodes
        self.userIdHint = userIdHint
    }
}

public final class LoginWidgetBinding: LoomScreenLibrary {
    public let data: LoginWidgetData
    public init(data: LoginWidgetData) { self.data = data }

    static func state(_ context: any AccountContextProtocol, _ data: LoginWidgetData, reportsResult: Bool) -> [String: Value] {
        let isUrl: Bool = if case .url = data.subject { true } else { false }
        let bot = data.bot._asPeer()
        return [
            "prompt": .record([
                "domain": .string(data.domain),
                "bot": .string(bot.displayTitle),
                "avatar": .string("peer:\(bot.id.toInt64()):letters:24"),
                "client": data.clientData.map {
                    .record([
                        "isApp": .bool($0.isApp), "appName": $0.appName.map(Value.string) ?? .null,
                        "platform": .string($0.platform), "browser": .string($0.browser),
                        "ip": .string($0.ip), "region": .string($0.region),
                    ])
                } ?? .null,
                "write": .bool(data.flags.contains(.requestWriteAccess)),
                "phone": .bool(data.flags.contains(.requestPhoneNumber)),
                "codeFirst": .bool(data.flags.contains(.showMatchCodesFirst)),
                "codes": data.matchCodes.map { .list($0.map(Value.string)) } ?? .null,
            ]),
            "accountId": .string(String(context.account.id.int64)),
            "urlAuth": .bool(isUrl),
            "reportsResult": .bool(reportsResult),
        ]
    }

    static func report(_ value: Value, to completion: ((LoginWidgetResult) -> Void)?) {
        guard case let .record(result) = value else { return }
        switch result["status"]?.asString {
        case "accepted": completion?(.accepted(url: result["url"]?.asString))
        case "cancelled": completion?(.cancelled)
        case "failed": completion?(.failed)
        default: break
        }
    }
}

public enum LoginWidgetResult {
    case accepted(url: String?)
    case cancelled
    case failed
}

public extension AccountContextProtocol {
    func confirmLogin(_ data: LoginWidgetData, completion: ((LoginWidgetResult) -> Void)? = nil) {
        LoomScreens.present("auth.loginwidget", context: self, state: LoginWidgetBinding.state(self, data, reportsResult: completion != nil), native: ["login": LoginWidgetBinding(data: data)], onResult: {
            LoginWidgetBinding.report($0, to: completion)
        })
    }
}
