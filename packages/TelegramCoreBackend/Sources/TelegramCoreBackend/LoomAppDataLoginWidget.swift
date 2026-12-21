import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore; import TelegramUtils

extension LoomAppDataAccountBackend {
    func startLoginWidget(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        guard let target = hooks.loginWidget(call) else {
            emit(requestRead.operation == .loginWidgetEmoji ? .record([:]) : .null)
            return {}
        }
        if case let .loginWidgetEmoji(items) = requestRead.fields {
            let codes = Set((items ?? []).filter { !$0.isEmpty })
            guard !codes.isEmpty else {
                emit(.record([:]))
                return {}
            }
            let disposable = (target.animatedEmojies(codes) |> deliverOnMainQueue).start(next: { [hooks] stickers in
                let files = stickers.values.map { $0.file._parse() }
                hooks.presentStickers(files, call)
                emit(.record(stickers.mapValues { .string(hooks.stickerName($0.file._parse()) + ":inline") }))
            })
            return { disposable.dispose() }
        }
        guard let discovery = hooks.discovery else {
            emit(.null)
            return {}
        }
        hooks.present([target.bot], call)
        let originKey = call.origin.map(ObjectIdentifier.init)
        let originalAccount = String(engine.account.id.int64)
        let disposable = (hooks.activeAccounts |> take(1) |> deliverOnMainQueue).start(next: { [weak self, hooks] activeAccounts in
            guard let self else { return }
            if let originKey { self.loginWidgetAccounts[originKey] = activeAccounts }
            discovery.avatars(activeAccounts, call)
            let preferred = target.userIdHint.flatMap { hint in activeAccounts.first { ($0.1 as? TelegramUser)?.id == hint } }
            emit(.record([
                "preferred": .string(preferred.map { String($0.0.id.int64) } ?? originalAccount),
                "items": .list(activeAccounts.map { account, peer, _ in
                    .record([
                        "id": .string(String(account.id.int64)),
                        "name": .string(peer.displayTitle),
                        "phone": .string((peer as? TelegramUser)?.phone ?? ""),
                        "avatar": .string(hooks.avatarName(peer.id) + ":letters:14"),
                    ])
                }),
            ]))
        })
        return { [weak self] in
            disposable.dispose()
            if let originKey { self?.loginWidgetAccounts[originKey] = nil }
        }
    }

    func performLoginWidget(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let target = hooks.loginWidget(call) else { return }
        switch requestAction.fields {
        case .loginWidgetChooseAccount(let inputEvent, let inputSelected):
            let accounts = loginWidgetAccounts(for: call)
            guard !accounts.isEmpty else { return }
            target.chooseAccount(accounts, inputEvent, inputSelected, call)
        case .loginWidgetDecline(let inputAccountId):
            guard case let .url(url, _) = target.subject else { return }
            let account = loginWidgetAccount(inputAccountId, for: call)
            _ = TelegramEngine(account: account).messages.declineUrlAuth(url: url).startStandalone()
        default:
            break
        }
    }

    func writeLoginWidget(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        guard let target = hooks.loginWidget(call) else { return call.fail("failed") }
        let account: Account
        switch requestWrite.fields {
        case .loginWidgetRefresh(let key), .loginWidgetVerify(let key, _), .loginWidgetAccept(let key, _, _, _): account = loginWidgetAccount(key, for: call)
        default: return call.fail("invalid")
        }
        let targetEngine = TelegramEngine(account: account)
        var settled = false
        func finish(_ body: () -> Void) {
            guard !settled else { return }
            settled = true
            body()
        }
        let disposable: Disposable
        switch requestWrite.fields {
        case .loginWidgetRefresh:
            disposable = (targetEngine.messages.requestMessageActionUrlAuth(subject: target.subject) |> deliverOnMainQueue).start(next: { [hooks] result in
                if case let .request(domain, bot, client, flags, codes, _) = result {
                    hooks.present([bot], call)
                    let title = bot.displayTitle
                    let avatar = hooks.avatarName(bot.id) + ":letters:24"
                    finish { call.reply(Self.loginWidgetPrompt(domain: domain, botTitle: title, avatar: avatar, client: client, flags: flags, codes: codes)) }
                } else {
                    finish { call.fail("failed") }
                }
            }, completed: {
                finish { call.fail("failed") }
            })
        case .loginWidgetVerify(_, let inputCode):
            guard case let .url(url, _) = target.subject else { return call.fail("failed") }
            disposable = (targetEngine.messages.checkUrlAuthMatchCode(url: url, matchCode: inputCode) |> deliverOnMainQueue).start(next: { verified in
                finish { call.reply(.bool(verified)) }
            }, completed: {
                finish { call.fail("failed") }
            })
        case .loginWidgetAccept(_, let inputWrite, let inputPhone, let code):
            let signal = targetEngine.messages.acceptMessageActionUrlAuth(subject: target.subject, allowWriteAccess: Value.bool(inputWrite) == .bool(true), sharePhoneNumber: Value.bool(inputPhone) == .bool(true), matchCode: code) |> deliverOnMainQueue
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

    private func loginWidgetAccounts(for call: LoomCall) -> [(Account, Peer, Bool)] {
        call.origin.flatMap { loginWidgetAccounts[ObjectIdentifier($0)] } ?? []
    }

    private func loginWidgetAccount(_ id: String, for call: LoomCall) -> Account {
        loginWidgetAccounts(for: call).first { String($0.0.id.int64) == id }?.0 ?? engine.account
    }

    static func loginWidgetPrompt(domain: String, botTitle: String, avatar: String, client: MessageActionUrlAuthResult.ClientData?, flags: MessageActionUrlAuthResult.Flags, codes: [String]?) -> Value {
        .record([
            "domain": .string(domain),
            "bot": .string(botTitle),
            "avatar": .string(avatar),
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
