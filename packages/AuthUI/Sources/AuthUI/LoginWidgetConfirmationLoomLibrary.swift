import BasicAlerts
import AppAnalytics
import Cocoa
import InlineStickerLayer
import PeerAvatarHooks
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import PhoneNumberUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

enum LoginWidgetConfirmationLoomLibrary {
    static func make(context: any AccountContextProtocol, sharedContext: any SharedAccountContextProtocol, data: LoginWidgetData, reportsResult: Bool) -> (state: [String: Value], libraries: LoomLibraries, images: any FeaturePeerAvatarSource, layers: LoomHostedLayerFactory) {
        let libraries = LoomLibraries([LoomTelegramLibraries.loginWidget, LoomTelegramLibraries.auth])
        let accountAvatars = LoginWidgetAccountAvatars()
        let images = FeaturePeerAvatars.make(account: context.account, fallback: accountAvatars) { _ in
            .avatar(24)
        }
        let originalAccount = String(context.account.id.int64)
        let url: String?
        if case let .url(value, _) = data.subject {
            url = value
        } else {
            url = nil
        }
        let initialPrompt = prompt(domain: data.domain, bot: data.bot._asPeer(), client: data.clientData, flags: data.flags, codes: data.matchCodes, images: images)
        let permissionBotMarker = UUID().uuidString
        var accounts: [AccountWithInfo] = []
        var emojiFiles: [String: TelegramMediaFile] = [:]

        func accountInfo(_ id: String) -> AccountWithInfo? {
            accounts.first { String($0.account.id.int64) == id }
        }

        libraries.implementSource("loginWidget.accounts") { _, _, update in
            let disposable = (sharedContext.activeAccountsWithInfo |> take(1) |> deliverOnMainQueue).start(next: { _, activeAccounts in
                accounts = activeAccounts
                let preferred = data.userIdHint.flatMap { hint in activeAccounts.first { ($0.peer as? TelegramUser)?.id == hint } }
                update(.record([
                    "preferred": .string(preferred.map { String($0.account.id.int64) } ?? originalAccount),
                    "items": .list(activeAccounts.map { account in
                        .record([
                            "id": .string(String(account.account.id.int64)),
                            "name": .string(account.peer.displayTitle),
                            "avatar": .string(accountAvatars.add(account)),
                        ])
                    }),
                ]))
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("loginWidget.emoji") { args, _, update in
            let codes = Set(args[0].asList?.map(\.text) ?? [])
            guard !codes.isEmpty else {
                update(.record([:]))
                emojiFiles.removeAll()
                return {}
            }
            let disposable = ((AppActions.perform(.authAnimatedEmojies, context, codes) ?? .single([:])) |> deliverOnMainQueue).start(next: { stickers in
                let marker = NSAttributedString.initialize(string: clown)
                let layout = TextSystem.shapeAttributedText(marker, maxWidth: .greatestFiniteMagnitude, alignment: .center, lineLimit: 1)
                let rect = layout?.embeddedRect(for: NSRange(location: 0, length: marker.length))
                var files: [String: TelegramMediaFile] = [:]
                let emoji = stickers.mapValues { sticker -> Value in
                    guard let layout, let rect, rect.width > 10 else { return .null }
                    let file = sticker.file._parse()
                    let name = "loginWidgetEmoji:\(file.fileId.id)"
                    files[name] = file
                    return .record([
                        "image": .string(name),
                        "width": .double(rect.width), "height": .double(rect.height),
                        "x": .double(rect.minX), "y": .double(rect.minY),
                        "layoutWidth": .double(layout.size.width), "layoutHeight": .double(layout.size.height),
                    ])
                }
                emojiFiles = files
                update(.record(emoji))
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("loginWidget.chooseAccount") { args, call in
            guard let view = call.origin as? LoomView else { return }
            let response = args[0].text
            let items = accounts.map { account -> ContextMenuItem in
                let id = String(account.account.id.int64)
                let item = AppActions.perform(.authMakeAccountMenuItem, context, (account, false, { call.send(response, [.string(id)]) })) ?? ContextMenuItem("", handler: { call.send(response, [.string(id)]) })
                if id == args[1].text {
                    item.state = .on
                }
                return item
            }
            let event = NSApp.currentEvent.flatMap { $0.window === view.window && $0.type == .leftMouseUp ? $0 : nil }
            view.showMenu(items, event: event)
        }

        libraries.implementAction("auth.openExternal") { args, _ in
            LinkHooks.shared.openExternalLink(args[0].text, false)
        }

        libraries.implementAction("loginWidget.phoneConsent") { args, call in
            let phone = (accountInfo(args[1].text)?.peer as? TelegramUser)?.phone
            let phoneNumber = phone.map(formatPhoneNumber) ?? ""
            let values = MarkdownTemplateValues()
            let info = L.loginWidget.phoneAccessInfo(values.insert(args[2].text), values.insert(phoneNumber))
            let color = theme.colors.darkGrayText
            let attributedInfo = values.render(info, attributes: MarkdownAttributes(
                body: MarkdownAttributeSet(font: .normal(.text), textColor: color),
                bold: MarkdownAttributeSet(font: .bold(.text), textColor: color),
                link: MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.link),
                linkAttribute: { _ in nil }
            ), transform: { $0.detectBold(with: .medium(.text)) })
            let event = args[0].text
            var replied = false
            func reply(_ choice: Value) {
                guard !replied else { return }
                replied = true
                call.send(event, [choice])
            }
            verifyAlert_button(for: context.window, header: L.loginWidget.phoneNumber, information: nil, ok: L.loginWidget.allow, cancel: L.loginWidget.deny, successHandler: { _ in
                reply(.bool(true))
            }, cancelHandler: {
                reply(.bool(false))
            }, onDeinit: {
                reply(.null)
            }, attributedInfo: attributedInfo)
        }

        libraries.implement("loginWidget.permissionSpans") { args in
            let values = MarkdownTemplateValues()
            let info = args[1].text.replacingOccurrences(of: permissionBotMarker, with: values.insert(args[0].text))
            let weight = NSFont.bold(11.5)
            let attributed = values.render(info, attributes: MarkdownAttributes(
                body: MarkdownAttributeSet(font: .normal(11.5), textColor: theme.colors.listGrayText),
                bold: MarkdownAttributeSet(font: weight, textColor: theme.colors.listGrayText),
                link: MarkdownAttributeSet(font: .normal(11.5), textColor: theme.colors.link),
                linkAttribute: { _ in nil }
            ), transform: { $0.detectBold(with: weight) })
            var spans: [Value] = []
            attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attributes, range, _ in
                spans.append(.record([
                    "text": .string((attributed.string as NSString).substring(with: range)),
                    "weight": .string((attributes[.font] as? NSFont) == weight ? "bold" : "regular"),
                    "color": .string((attributes[.foregroundColor] as? NSColor) == theme.colors.link ? "link" : "listGray"),
                ]))
            }
            return .list(spans)
        }

        libraries.implementSource("loginWidget.operation") { args, call, _ in
            guard case let .record(request) = args[1], let id = request["id"], let accountId = request["account"]?.asString else { return {} }
            let engine = TelegramEngine(account: accountInfo(accountId)?.account ?? context.account)
            let event = args[0].text
            var settled = false
            func reply(_ status: String, _ payload: Value = .null) {
                guard !settled else { return }
                settled = true
                call.send(event, [id, .string(status), payload])
            }
            let disposable: Disposable
            switch request["kind"]?.asString {
            case "refresh":
                disposable = (engine.messages.requestMessageActionUrlAuth(subject: data.subject) |> deliverOnMainQueue).start(next: { result in
                    if case let .request(domain, bot, client, flags, codes, _) = result {
                        reply("ready", prompt(domain: domain, bot: bot, client: client, flags: flags, codes: codes, images: images))
                    } else {
                        reply("failed")
                    }
                }, completed: { reply("failed") })
            case "verify":
                guard let url, let code = request["code"]?.asString else {
                    reply("failed")
                    return {}
                }
                disposable = (engine.messages.checkUrlAuthMatchCode(url: url, matchCode: code) |> deliverOnMainQueue).start(next: { verified in
                    reply(verified ? "verified" : "failed")
                }, completed: { reply("failed") })
            case "accept":
                let signal = engine.messages.acceptMessageActionUrlAuth(subject: data.subject, allowWriteAccess: request["write"] == .bool(true), sharePhoneNumber: request["phone"] == .bool(true), matchCode: request["code"]?.asString)
                    |> deliverOnMainQueue
                    |> afterDisposed { DispatchQueue.main.async { reply("cancelled") } }
                disposable = showModalProgress(signal: signal, for: context.window).start(next: { result in
                    switch result {
                    case let .accepted(url):
                        reply("accepted", url.map(Value.string) ?? .null)
                    case .default:
                        reply("failed")
                    default:
                        reply("ignored")
                    }
                }, error: { _ in reply("failed") }, completed: { reply("ignored") })
            default:
                return {}
            }
            return {
                settled = true
                disposable.dispose()
            }
        }

        libraries.implementAction("loginWidget.decline") { args, _ in
            guard let url else { return }
            let account = accountInfo(args[0].text)?.account ?? context.account
            _ = TelegramEngine(account: account).messages.declineUrlAuth(url: url).startStandalone()
        }

        libraries.implementAction("loginWidget.track") { args, call in
            guard let view = call.origin as? LoomView, let screen = LoomScreenController.owner(of: view) else { return }
            let name: AnalyticsScreen = args[0].isTruthy ? .authWebsiteLoginMatchCode : .authWebsiteLogin
            guard screen.analyticsScreen != name else { return }
            screen.analyticsScreen = name
            if screen.window != nil {
                Analytics.shared.screens.show(ObjectIdentifier(screen), screen: name)
            }
        }

        return ([
            "prompt": initialPrompt,
            "permissionBotMarker": .string(permissionBotMarker),
            "accountId": .string(originalAccount),
            "urlAuth": .bool(url != nil),
            "reportsResult": .bool(reportsResult),
        ], libraries, images, { element in
            guard let file = emojiFiles[element.style.image], element.frame.width > 0, element.frame.height > 0 else { return nil }
            return LoginWidgetEmojiLayer(context: context, file: file, size: element.frame.size)
        })
    }

    static func report(_ value: Value, to completion: ((LoginWidgetResult) -> Void)?) {
        guard case let .record(result) = value else { return }
        switch result["status"]?.asString {
        case "accepted":
            completion?(.accepted(url: result["url"]?.asString))
        case "cancelled":
            completion?(.cancelled)
        case "failed":
            completion?(.failed)
        default:
            break
        }
    }

    private static func prompt(domain: String, bot: Peer, client: MessageActionUrlAuthResult.ClientData?, flags: MessageActionUrlAuthResult.Flags, codes: [String]?, images: any FeaturePeerAvatarSource) -> Value {
        images.update([bot])
        return .record([
            "domain": .string(domain),
            "bot": .string(bot.displayTitle),
            "avatar": .string(FeaturePeerAvatars.name(bot.id)),
            "client": client.map {
                .record([
                    "isApp": .bool($0.isApp), "appName": $0.appName.map(Value.string) ?? .null,
                    "platform": .string($0.platform), "browser": .string($0.browser),
                    "ip": .string($0.ip), "region": .string($0.region),
                ])
            } ?? .null,
            "write": .bool(flags.contains(.requestWriteAccess)),
            "phone": .bool(flags.contains(.requestPhoneNumber)),
            "codeFirst": .bool(flags.contains(.showMatchCodesFirst)),
            "codes": codes.map { .list($0.map(Value.string)) } ?? .null,
        ])
    }
}

private final class LoginWidgetAccountAvatars: LoomImageSource {
    private var avatars: [String: (source: any FeaturePeerAvatarSource, image: String)] = [:]

    func add(_ account: AccountWithInfo) -> String {
        let name = "loginWidgetAccount:\(account.account.id.int64)"
        let source = FeaturePeerAvatars.make(account: account.account, fallback: nil) { _ in .avatar(14) }
        source.update([account.peer])
        avatars[name] = (source, FeaturePeerAvatars.name(account.peer.id))
        return name
    }

    func handles(_ name: String) -> Bool {
        avatars[name] != nil
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let avatar = avatars[name] else { return nil }
        return avatar.source.loadImage(avatar.image, size: size, scale: scale, update: update)
    }
}

private final class LoginWidgetEmojiLayer: LoomHostedLayer {
    private let sticker: InlineStickerItemLayer
    private let playable: Bool
    private var size: CGSize
    var layer: CALayer { sticker }

    init(context: any AccountContextProtocol, file: TelegramMediaFile, size: CGSize) {
        self.size = size
        self.playable = !context.isLite(.emoji)
        sticker = InlineStickerItemLayer(account: context.account, file: file, size: size, textColor: theme.colors.text)
    }

    func hosted(in view: NSView?) {
        sticker.superview = view
        sticker.isPlayable = view != nil && playable
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size != self.size else { return }
        self.size = size
        sticker.updateSize(size: size, sync: false)
    }
}
