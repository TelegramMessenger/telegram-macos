import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import PlatformServices
import SwiftSignalKit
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

final class LoginWidgetPage: LoomScreenLibrary, LoomAppDataHost {
    private let context: any AccountContextProtocol, data: LoginWidgetData
    private var avatars: (any LoomPeerAvatarSource)?
    private var accounts: [AccountWithInfo] = []

    init(_ context: any AccountContextProtocol, _ data: LoginWidgetData) { (self.context, self.data) = (context, data) }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let account = context as? LoomUIContextProviding, avatars = LoomPeerAvatars.make(account: context.account, fallback: screen.images ?? account?.loomImages)
        (self.avatars, screen.images, screen.media) = (avatars, avatars, screen.media ?? account?.loomMedia)
        avatars.update([data.bot._asPeer()])
    }

    func observe(_ request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        if case let .loginWidgetEmoji(codes) = request.fields {
            let codes = Set((codes ?? []).filter { !$0.isEmpty })
            guard !codes.isEmpty, let stickers = AppActions.perform(.featureAnimatedEmojies, context, codes) else {
                update(.record([:]))
                return {}
            }
            return (stickers |> deliverOnMainQueue).start(next: { stickers in
                let known = call.ownerScreen?.stickerFiles
                update(.record(LoomRecord(stickers.compactMapValues { sticker in (known?.register(sticker.file._parse())).map { .string($0 + ":inline") } })))
            }).dispose
        }
        let disposable = (context.sharedContext.activeAccountsWithInfo |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _, accounts in
            guard let self else { return }
            self.accounts = accounts
            for account in accounts { avatars?.updateAccount(account.account, peer: account.peer) }
            let preferred = data.userIdHint.flatMap { hint in accounts.first { $0.peer.id == hint } }?.account ?? context.account
            update(.record([
                "preferred": .string(String(preferred.id.int64)),
                "items": .list(accounts.map {
                    .record([
                        "id": .string(String($0.account.id.int64)),
                        "name": .string($0.peer.displayTitle),
                        "phone": .string(($0.peer as? TelegramUser)?.phone ?? ""),
                        "avatar": .string(LoomPeerAvatars.name($0.peer.id) + ":letters:14"),
                    ])
                }),
            ]))
        })
        return { [weak self] in
            disposable.dispose()
            self?.accounts = []
        }
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case let .loginWidgetChooseAccount(event, selected):
            guard !accounts.isEmpty, let view = call.origin as? LoomView else { return }
            let items = accounts.map { account -> ContextMenuItem in
                let id = String(account.account.id.int64), item = Self.menuItem(account)
                (item.handler, item.state) = ({ call.send(event, [.string(id)]) }, id == selected ? .on : .off)
                return item
            }
            view.showMenu(items, event: Platform.current.input.currentEvent.flatMap { $0.hostWindow === view.hostWindow && $0.kind == .mouseUp ? $0 : nil })
        case let .loginWidgetDecline(id):
            guard case let .url(url, _) = data.subject else { return }
            _ = engine(id).messages.declineUrlAuth(url: url).startStandalone()
        default: break
        }
    }

    func write(_ request: LoomWriteRequest, call: LoomCall) {
        var settled = false
        func finish(_ body: () -> Void) {
            guard !settled else { return }
            settled = true
            body()
        }
        let disposable: Disposable
        switch request.fields {
        case let .loginWidgetRefresh(id):
            disposable = (engine(id).messages.requestMessageActionUrlAuth(subject: data.subject) |> deliverOnMainQueue).start(next: { [weak self, subject = data.subject] result in
                if case let .request(domain, bot, client, flags, codes, _) = result {
                    self?.avatars?.update([bot])
                    finish { call.reply(Self.prompt(.init(domain: domain, bot: EnginePeer(bot), clientData: client, flags: flags, subject: subject, matchCodes: codes))) }
                } else {
                    finish { call.fail("failed") }
                }
            }, completed: {
                finish { call.fail("failed") }
            })
        case let .loginWidgetVerify(id, code):
            guard case let .url(url, _) = data.subject else { return call.fail("failed") }
            disposable = (engine(id).messages.checkUrlAuthMatchCode(url: url, matchCode: code) |> deliverOnMainQueue).start(next: { verified in
                finish { call.reply(.bool(verified)) }
            }, completed: {
                finish { call.fail("failed") }
            })
        case let .loginWidgetAccept(id, write, phone, code):
            let signal = engine(id).messages.acceptMessageActionUrlAuth(subject: data.subject, allowWriteAccess: write, sharePhoneNumber: phone, matchCode: code) |> deliverOnMainQueue
            disposable = signal.start(next: { result in
                switch result {
                case let .accepted(url):
                    finish { call.reply(.record(["status": .string("accepted"), "url": url.map(Value.string) ?? .null])) }
                case .default:
                    finish { call.reply(.record(["status": .string("failed"), "url": .null])) }
                default:
                    finish { call.reply(.record(["status": .string("ignored"), "url": .null])) }
                }
            }, error: { _ in
                finish { call.reply(.record(["status": .string("failed"), "url": .null])) }
            }, completed: {
                finish { call.reply(.record(["status": .string("ignored"), "url": .null])) }
            })
        default:
            return call.fail("unsupported")
        }
        call.onCancel {
            settled = true
            disposable.dispose()
        }
    }

    private func engine(_ id: String) -> TelegramEngine {
        TelegramEngine(account: accounts.first { String($0.account.id.int64) == id }?.account ?? context.account)
    }

    private static func menuItem(_ account: AccountWithInfo) -> ContextMenuItem {
        let size = NSMakeSize(18, 18)
        let item = ContextMenuItem(account.peer.displayTitle.prefixWithDots(20), image: LoomImage(size: size))
        let photo = PeerPhoto.peer(account.peer, account.peer.smallProfileImage, account.peer.namePeerColor, peerDisplayLetters(account.peer), nil, nil)
        let avatar = peerAvatarImage(account: account.account, photo: photo, displayDimensions: NSMakeSize(size.width * System.backingScale, size.height * System.backingScale), font: .avatar(13), genCap: true, synchronousLoad: false)
        item.contextObject = (avatar |> deliverOnMainQueue).start(next: { [weak item] image, _ in
            if let image { item?.image = LoomImage(image, size: size) }
        })
        return item
    }

    static func prompt(_ data: LoginWidgetData) -> Value {
        let bot = data.bot._asPeer()
        return .record([
            "domain": .string(data.domain),
            "bot": .string(bot.displayTitle),
            "avatar": .string(LoomPeerAvatars.name(bot.id) + ":letters:24"),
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
        ])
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

public extension AppAction where Input == Set<String>, Output == Signal<[String: StickerPackItem], NoError> {
    static var featureAnimatedEmojies: Self { AppAction("feature.animatedEmojies") }
}

public enum LoginWidgetResult {
    case accepted(url: String?)
    case cancelled
    case failed
}

public extension AccountContextProtocol {
    func confirmLogin(_ data: LoginWidgetData, completion: ((LoginWidgetResult) -> Void)? = nil) {
        let isUrl: Bool = if case .url = data.subject { true } else { false }
        LoomScreens.present("auth.loginwidget", context: self, state: [
            "prompt": LoginWidgetPage.prompt(data), "accountId": .string(String(account.id.int64)), "urlAuth": .bool(isUrl), "reportsResult": .bool(completion != nil),
        ], native: ["login": LoginWidgetPage(self, data)], onResult: {
            LoginWidgetPage.report($0, to: completion)
        })
    }
}
