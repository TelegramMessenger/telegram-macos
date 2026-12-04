import Foundation
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore

public extension AppAction where Input == Void, Output == Void {
    static var composeOpenPremiumLimits: Self { .init("compose.openPremiumLimits") }
}

enum CreateBotLoomLibrary {
    private final class Requests {
        var managerId: PeerId?
        let creation = MetaDisposable()

        deinit {
            creation.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, managerUsername: String, viaDeeplink: Bool, fallback: LoomImageSource?) -> (LoomLibraries, LoomPeerAvatars) {
        let libraries = LoomLibraries([LoomTelegramLibraries.createBot])
        let images = LoomPeerAvatars(account: context.account, fallback: fallback, placeholderFont: { _ in .avatar(20) })
        let endings = CreateBotUsernameEndings(appConfiguration: context.appConfiguration)
        let requests = Requests()

        libraries.implementSource("createBot.managerAvatar") { _, _, update in
            let disposable = (context.engine.peers.resolvePeerByName(name: managerUsername, referrer: nil)
                |> deliverOnMainQueue).start(next: { result in
                    guard let peer = result.result?._asPeer() else { return }
                    requests.managerId = peer.id
                    images.update([peer])
                    update(.string(LoomPeerAvatars.name(peer.id)))
                })
            return { disposable.dispose() }
        }

        libraries.implementSource("createBot.username") { args, _, update in
            let username = CreateBotUsername(typedText: args[0].text, endings: endings)
            let premium = args[1].isTruthy
            if let status = CreateBotUsernameStatus.decidedLocally(for: username, isPremium: premium) {
                update(usernameRecord(username, premium: premium, status: status, endings: endings))
                return {}
            }

            update(usernameRecord(username, premium: premium, status: .checking, endings: endings))
            let disposable = (context.engine.peers.checkBotUsername(username.username.lowercased())
                |> delay(0.3, queue: .concurrentDefaultQueue())
                |> deliverOnMainQueue).start(next: { result in
                    update(usernameRecord(username, premium: premium, status: CreateBotUsernameStatus(result), endings: endings))
                })
            return { disposable.dispose() }
        }

        libraries.implementAction("createBot.create") { args, call in
            let name = args[0].text
            let username = CreateBotUsername(typedText: args[1].text, endings: endings)
            guard let managerId = requests.managerId, !name.isEmpty, username.validationError == nil else {
                call.send("created", [.null, .record(["kind": .string("failed")])])
                return
            }

            var reported = false
            let signal = context.engine.peers.createBot(name: name, username: username.username, managerPeerId: managerId, viaDeeplink: viaDeeplink)
                |> deliverOnMainQueue
                |> afterDisposed {
                    DispatchQueue.main.async {
                        if !reported {
                            reported = true
                            call.send("created", [.null, .record(["kind": .string("cancelled")])])
                        }
                    }
                }
            requests.creation.set(showModalProgress(signal: signal, for: context.window).start(next: { peer in
                guard !reported else { return }
                reported = true
                call.send("created", [.string(String(peer.id.toInt64())), .null])
            }, error: { error in
                guard !reported else { return }
                reported = true
                call.send("created", [.null, creationError(error, username: username, endings: endings, context: context)])
            }))
        }

        libraries.implement("createBot.suffix") { args in
            .string(CreateBotUsername(typedText: args[0].text, endings: endings).appendedSuffix ?? "")
        }

        libraries.implementAction("createBot.successNotice") { args, _ in
            showModalText(for: context.window, text: args[1].text, title: args[0].text)
        }

        libraries.implementAction("createBot.openPremiumLimits") { _, _ in
            AppActions.perform(.composeOpenPremiumLimits, context)
        }

        return (libraries, images)
    }

    static func usernameRecord(_ username: CreateBotUsername, premium: Bool, status: CreateBotUsernameStatus?, endings: CreateBotUsernameEndings) -> Value {
        let footer = CreateBotUsernameFooter(username: username, status: status)
        return .record([
            "text": .string(username.typedText),
            "premium": .bool(premium),
            "available": .bool(status == .valid && username.validationError == nil),
            "issue": usernameIssue(footer, endings: endings),
            "error": .bool(footer != .hint),
        ])
    }

    private static func usernameIssue(_ footer: CreateBotUsernameFooter, endings: CreateBotUsernameEndings) -> Value {
        switch footer {
        case .hint, .hintError:
            guard !endings.premium.isEmpty else { return .record(["kind": .string("hint")]) }
            return .record([
                "kind": .string("premiumHint"),
                "freeEnding": .string(CreateBotUsernameEndings.freeEnding),
                "endings": .list(endings.premium.map(Value.string)),
            ])
        case .validationError(.tooShort):
            return .record(["kind": .string("tooShort")])
        case .validationError(.tooLong):
            return .record(["kind": .string("tooLong"), "limit": .int(CreateBotUsername.maxLength)])
        case .validationError(.startsWithNumber):
            return .record(["kind": .string("startsWithNumber")])
        case .validationError(.unsupportedCharacters), .invalid:
            return .record(["kind": .string("invalid")])
        case .taken:
            return .record(["kind": .string("taken")])
        case let .premiumRequired(ending):
            return .record(["kind": .string("premiumRequired"), "ending": .string(ending)])
        case let .suffixLimitExceeded(limit):
            return .record([
                "kind": .string("suffixLimit"),
                "limit": .int(Int(limit ?? CreateBotUsername.defaultSuffixLimit)),
                "endings": .list(endings.premium.map(Value.string)),
            ])
        }
    }

    private static func creationError(_ error: CreateBotError, username: CreateBotUsername, endings: CreateBotUsernameEndings, context: any AccountContextProtocol) -> Value {
        let footer: CreateBotUsernameFooter
        switch error {
        case .limitExceeded:
            return .record([
                "kind": .string("limitExceeded"),
                "premium": .bool(context.isPremium),
                "standardLimit": .int(Int(context.appConfiguration.getGeneralValue("bots_create_limit_default", orElse: 20))),
                "premiumLimit": .int(Int(context.appConfiguration.getGeneralValue("bots_create_limit_premium", orElse: 40))),
            ])
        case .occupied:
            footer = .taken
        case .suffixNotAllowed:
            footer = .hintError
        case .premiumRequired:
            footer = .premiumRequired(ending: username.ending)
        case let .suffixLimitExceeded(limit):
            footer = .suffixLimitExceeded(limit: limit)
        case .generic:
            return .record(["kind": .string("failed")])
        }
        return .record(["kind": .string("failed"), "issue": usernameIssue(footer, endings: endings)])
    }
}
