import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramUtils
import TelegramMediaUtils
import AlertsUI
import Localization
import InputDataUI
import LoomCore
import LoomTelegram

struct TermsLoomContent {
    let id: String
    let text: String
    let entities: [MessageTextEntity]
    let ageConfirmation: Int32?

    init(id: String, text: String, entities: [MessageTextEntity], ageConfirmation: Int32?) {
        self.id = id
        self.text = text
        self.entities = entities
        self.ageConfirmation = ageConfirmation
    }

    init(_ terms: TermsOfServiceUpdate) {
        self.init(id: terms.id, text: terms.text, entities: terms.entities, ageConfirmation: terms.ageConfirmation)
    }
}

enum TermsLoomLibrary {
    static func make(context: any AccountContextProtocol, content: TermsLoomContent, active: Signal<Bool, NoError>? = nil) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        let active = active ?? (context.account.stateManager.termsOfServiceUpdate |> map { $0 != nil } |> distinctUntilChanged)
        let window = { (call: LoomCall) -> Window in
            (call.origin as? NSView)?.window as? Window ?? context.window
        }
        libraries.implementSource("terms.state") { _, _, update in
            let spans = TermsLoomLibrary.spans(content.text, content.entities)
            let age = content.ageConfirmation.map { Value.int(Int($0)) } ?? .null
            let disposable = (active |> deliverOnMainQueue).start(next: { active in
                update(.record(["spans": spans, "age": age, "active": .bool(active)]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("terms.openLink") { args, _ in
            LinkHooks.shared.openExternalLink(args[0].text, false)
        }
        libraries.implementAction("terms.accept") { args, call in
            let event = args[0].text
            let bot = args.count > 1 ? args[1].text : ""
            _ = showModalProgress(signal: context.engine.accountData.acceptTermsOfService(id: content.id) |> deliverOnMainQueue, for: window(call)).start(next: {
                call.send(event, [])
            })
            if !bot.isEmpty {
                _ = (context.engine.peers.resolvePeerByName(name: bot, referrer: nil) |> deliverOnMainQueue).start(next: { result in
                    guard case let .result(peer) = result, let peer else { return }
                    confirmLockdownChatNavigation(context: context, peerId: peer.id) {
                        if let controller = AppActions.perform(.authMakeChatController, context, .peer(peer.id)) {
                            context.bindings.rootNavigation().push(controller)
                        }
                    }
                })
            }
        }
        libraries.implementAction("terms.deleteAccount") { _, call in
            let window = window(call)
            _ = showModalProgress(signal: context.engine.auth.deleteAccount(reason: "GDPR", password: nil), for: window).start(error: { _ in
                showModalText(for: window, text: L.unscoped.unknownError)
            }, completed: {
                _ = logoutFromAccount(id: context.account.id, accountManager: context.sharedContext.accountManager, alreadyLoggedOutRemotely: true).start()
            })
        }
        return libraries
    }

    static func makeModal(_ screen: LoomScreenController, size: NSSize) -> LoomModalController {
        let interactions = ModalInteractions(acceptTitle: screen.localize("TermsOfService.Accept"), accept: { [weak screen] in
            _ = screen?.handle("primary")
        }, cancelTitle: screen.localize("TermsOfService.Disagree"), cancel: { [weak screen] in
            _ = screen?.handle("cancel")
        }, drawBorder: true, height: 50, alignCancelLeft: true)
        let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
        modal.measureContentHeight = { availableHeight, scrollContentHeight in
            min(max(0, availableHeight - 70), scrollContentHeight)
        }
        modal.onAppear = { controller in
            controller.modal?.interactions?.updateCancel { control in
                control.set(color: theme.colors.redUI, for: .Normal)
            }
        }
        return modal
    }

    static func spans(_ text: String, _ entities: [MessageTextEntity]) -> Value {
        let string = text as NSString
        var cuts: Set<Int> = [0, string.length]
        var marks: [(range: Range<Int>, key: String, value: Value)] = []
        for entity in entities {
            let start = max(0, entity.range.lowerBound)
            let end = min(string.length, entity.range.upperBound)
            guard start < end else { continue }
            let range = start ..< end
            switch entity.type {
            case .Bold:
                marks.append((range, "weight", .string("bold")))
            case .Italic:
                marks.append((range, "italic", .bool(true)))
            case let .TextUrl(url):
                marks.append((range, "link", .string(url)))
            case .Mention:
                marks.append((range, "link", .string(string.substring(with: NSRange(location: start, length: end - start)))))
            default:
                continue
            }
            cuts.insert(range.lowerBound)
            cuts.insert(range.upperBound)
        }
        let points = cuts.sorted()
        var out: [Value] = []
        for (from, to) in zip(points, points.dropFirst()) where to > from {
            var span: [String: Value] = ["text": .string(string.substring(with: NSRange(location: from, length: to - from)))]
            for mark in marks where mark.range.lowerBound <= from && to <= mark.range.upperBound {
                span[mark.key] = mark.value
            }
            out.append(.record(span))
        }
        return .list(Array(out.prefix(LoomSpans.maxSpans)))
    }
}
