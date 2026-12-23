import InputDataUI
import AppAnalytics
import Foundation
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import LoomCore; import LoomUI; import PlatformServices

private final class ChatBotConfirmation {
    private let context: AnalyticsContext
    private let presentation: AnalyticsPresentation
    private var resolved = false
    private var dismissalScheduled = false

    init(context: AnalyticsContext) {
        self.context = context
        self.presentation = context.beginPresentation()
    }

    func resolve(_ action: () -> Void) {
        guard !resolved else { return }
        resolved = true
        let delivery = context.beginPresentation()
        defer {
            delivery.end()
            presentation.end()
        }
        action()
    }

    func dismissed() {
        guard !dismissalScheduled else { return }
        dismissalScheduled = true
        DispatchQueue.main.async {
            self.resolved = true
            self.presentation.end()
        }
    }
}

private func chatAttachBotDisclaimer(_ bot: AttachMenuBot) -> (data: ModalAlertData, installBot: Bool) {
    let installBot = !bot.flags.contains(.notActivated) && bot.peer._asPeer().botInfo?.flags.contains(.canBeAddedToAttachMenu) == true
        && !bot.flags.contains(.showInAttachMenu)
    let spec = ChatPresentationDocument.actions.record("attachDisclaimer", ["install": .bool(installBot), "bot": .string(bot.shortName)])
    let options: [ModalAlertData.Option] = [.init(string: spec?["option"]?.asString ?? "", isSelected: false, mandatory: true)]
    let description = spec?["description"]?.asString.map { ModalAlertData.Description(string: $0, onlyWhenEnabled: false) }
    let data = ModalAlertData(title: spec?["title"]?.asString ?? "", info: spec?["info"]?.asString ?? "", description: description,
                              ok: spec?["ok"]?.asString ?? "", options: options)
    return (data, installBot)
}

func chatOpenAttachBot(context: any AccountContextProtocol, peerId: PeerId, threadId: Int64?, replyId: MessageId?, botname: String, payload: String?, analyticsContext: AnalyticsContext) {
    let progress = LoomSpinnerBinding.current
    var origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
    if let replyId { origin = origin.restricting(peerId: replyId.peerId) }
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    let installed: Signal<Peer?, NoError> = context.engine.messages.attachMenuBots() |> map { items in
        for item in items {
            if item.peer.addressName?.lowercased() == botname.lowercased() {
                return item.peer._asPeer()
            }
        }
        return nil
    } |> take(1) |> deliverOnMainQueue
    let resolved = installed |> mapToSignal { peer -> Signal<Peer?, NoError> in
        if let peer { return .single(peer) }
        return (AppActions.perform(.chatInterfaceResolveUsername, context, botname) ?? .single(nil)) |> take(1)
    }
    let lookup = resolved |> deliverOnMainQueue |> mapToSignal { peer -> Signal<(Peer?, AttachMenuBot?), NoError> in
        guard let peer, peer.isVerified || peer.botInfo != nil else { return .single((peer, nil)) }
        let botOrigin = origin.restricting(peerId: peer.id)
        let signal = context.engine.messages.getAttachMenuBot(botId: peer.id, cached: true) |> take(1)
            |> map { (Optional(peer), Optional($0)) }
            |> `catch` { _ -> Signal<(Peer?, AttachMenuBot?), NoError> in .single((peer, nil)) }
        return botOrigin.preservingPresentation(signal)
    }
    var opened = false
    let work = origin.preservingPresentation(withLoomSpinner(lookup, progress: progress, window: context.window)).start(next: { peer, attach in
        guard let peer else {
            LoomAppUI.info(ChatPresentationDocument.actions.text("attachMissing", ["bot": .string(botname)]), for: context.window)
            return
        }
        let botOrigin = origin.restricting(peerId: peer.id)
        let delivery = botOrigin.beginPresentation()
        defer { delivery.end() }
        let open: () -> Void = {
            guard !opened else { return }
            opened = true
            let tab: ChatBrowserTab = .webapp(bot: .init(peer), peerId: peerId, buttonText: "", url: nil, payload: payload, threadId: threadId, replyTo: replyId, fromMenu: false)
            ChatNavigationHooks.shared.openBrowserTabObserved(context, tab, analyticsContext: botOrigin)
        }
        guard peer.isVerified || peer.botInfo != nil else { return }
        guard let attach else { open(); return }
        if attach.flags.contains(.showInSettingsDisclaimer) || attach.flags.contains(.notActivated) {
            let data = chatAttachBotDisclaimer(attach).data
            let confirmation = ChatBotConfirmation(context: botOrigin)
            showModalAlert(for: context.window, data: data, completion: { _ in
                confirmation.resolve {
                    _ = botOrigin.preservingPresentation(context.engine.messages.acceptAttachMenuBotDisclaimer(botId: peer.id)).start()
                    ChatNavigationHooks.shared.installAttachMenuBotObserved(context, peer, analyticsContext: botOrigin, completion: { value in
                        guard value else { return }
                        open()
                        LoomAppUI.toast(ChatPresentationDocument.actions.text("attachAdded", ["bot": .string(peer.displayTitle)]), for: context.window)
                    })
                }
            }, cancel: {
                confirmation.resolve {}
            }, onDeinit: {
                confirmation.dismissed()
            })
        } else if attach.peer._asPeer().botInfo?.flags.contains(.canBeAddedToAttachMenu) == true {
            ChatNavigationHooks.shared.installAttachMenuBotObserved(context, peer, analyticsContext: botOrigin, completion: { value in
                if value { open() }
            })
        } else {
            open()
        }
    })
    progress?.bind(work)
}

public func chatOpenAttachMenuBot(_ bot: AttachMenuBot, context: any AccountContextProtocol, peerId: PeerId, threadId: Int64?, replyId: MessageId?, analyticsContext: AnalyticsContext) {
    var origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext).restricting(peerId: bot.peer.id)
    if let replyId { origin = origin.restricting(peerId: replyId.peerId) }
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    var opened = false
    let open: () -> Void = {
        guard !opened else { return }
        opened = true
        ChatNavigationHooks.shared.openBrowserTabObserved(context, .webapp(bot: bot.peer, peerId: peerId, buttonText: "", url: nil, payload: nil, threadId: threadId, replyTo: replyId, fromMenu: false), analyticsContext: origin)
    }
    if bot.flags.contains(.showInSettingsDisclaimer) || bot.flags.contains(.notActivated) {
        let (data, installBot) = chatAttachBotDisclaimer(bot)
        let confirmation = ChatBotConfirmation(context: origin)
        showModalAlert(for: context.window, data: data, completion: { _ in
            confirmation.resolve {
                _ = origin.preservingPresentation(context.engine.messages.acceptAttachMenuBotDisclaimer(botId: bot.peer.id)).start()
                ChatNavigationHooks.shared.installAttachMenuBotObserved(context, bot.peer._asPeer(), analyticsContext: origin, completion: { value in
                    guard value else { return }
                    if installBot {
                        LoomAppUI.toast(ChatPresentationDocument.actions.text("attachAdded", ["bot": .string(bot.peer._asPeer().displayTitle)]), for: context.window)
                    }
                    open()
                })
            }
        }, cancel: {
            confirmation.resolve {}
        }, onDeinit: {
            confirmation.dismissed()
        })
    } else {
        open()
    }
}
