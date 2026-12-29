import ChatModeTypes
import InputDataUI
import AppAnalytics
import Foundation
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramLinks
import TelegramUtils
import LoomCore; import LoomUI; import PlatformServices

private func confirmAttachBot(_ bot: AttachMenuBot, peer: EnginePeer, context: any AccountContextProtocol, origin: AnalyticsContext,
                              fromMenu: Bool, open: @escaping () -> Void) {
    let installBot = !bot.flags.contains(.notActivated) && bot.peer._asPeer().botInfo?.flags.contains(.canBeAddedToAttachMenu) == true
        && !bot.flags.contains(.showInAttachMenu)
    let spec = ChatPresentationDocument.actions.record("attachDisclaimer", ["install": .bool(installBot), "bot": .string(bot.shortName)])
    let options: [ModalAlertData.Option] = [.init(string: spec?["option"]?.asString ?? "", isSelected: false, mandatory: true)]
    let description = spec?["description"]?.asString.map { ModalAlertData.Description(string: $0, onlyWhenEnabled: false) }
    let data = ModalAlertData(title: spec?["title"]?.asString ?? "", info: spec?["info"]?.asString ?? "", description: description,
                              ok: spec?["ok"]?.asString ?? "", options: options)
    let confirmation = AnalyticsDecision(context: origin)
    showModalAlert(for: context.window, data: data, completion: { _ in
        confirmation.resolve {
            let target = peer._asPeer()
            _ = origin.preservingPresentation(context.engine.messages.acceptAttachMenuBotDisclaimer(botId: peer.id)).start()
            context.sayIfRefused(installAttachMenuBot(context: context, peer: target, analyticsContext: origin), answered: {
                guard $0 else { return }
                if !fromMenu { open() }
                if !fromMenu || installBot {
                    LoomAppUI.toast(ChatPresentationDocument.actions.text("attachAdded", ["bot": .string(target.displayTitle)]), for: context.window)
                }
                if fromMenu { open() }
            })
        }
    }, cancel: {
        confirmation.resolve {}
    }, onDeinit: {
        confirmation.dismissed()
    })
}

func chatOpenAttachBot(context: any AccountContextProtocol, peerId: EnginePeer.Id, threadId: Int64?, replyId: EngineMessage.Id?, botname: String, payload: String?, analyticsContext: AnalyticsContext) {
    let progress = LoomSpinnerBinding.current
    var origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
    if let replyId { origin = origin.restricting(peerId: replyId.peerId) }
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    let username = botname.lowercased()
    let installed = context.engine.messages.attachMenuBots() |> map { items in
        items.first { $0.peer.addressName?.lowercased() == username }?.peer
    } |> take(1) |> deliverOnMainQueue
    let resolved = installed |> mapToSignal { peer -> Signal<EnginePeer?, NoError> in
        if let peer { return .single(peer) }
        if botname.hasPrefix(privateTelegramPeerPrefix) {
            return resolveUsername(username: botname, context: context) |> take(1) |> map { $0.map(EnginePeer.init) }
        }
        return namedPeer(botname, context: context) |> deliverOnMainQueue |> take(1)
    }
    func canOpen(_ peer: EnginePeer) -> Bool {
        if case let .user(user) = peer, user.botInfo != nil { return true }
        return peer.isVerified
    }
    let lookup = resolved |> deliverOnMainQueue |> mapToSignal { peer -> Signal<(EnginePeer?, AttachMenuBot?), NoError> in
        guard let peer, canOpen(peer) else { return .single((peer, nil)) }
        let botOrigin = origin.restricting(peerId: peer.id)
        let signal = context.engine.messages.getAttachMenuBot(botId: peer.id, cached: true) |> take(1)
            |> map { (Optional(peer), Optional($0)) }
            |> `catch` { _ -> Signal<(EnginePeer?, AttachMenuBot?), NoError> in .single((peer, nil)) }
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
            let tab: ChatBrowserTab = .webapp(bot: peer, peerId: peerId, buttonText: "", url: nil, payload: payload, threadId: threadId, replyTo: replyId, fromMenu: false)
            ChatNavigationHooks.openBrowserTabObserved(context, tab, analyticsContext: botOrigin)
        }
        guard canOpen(peer) else { return }
        guard let attach else { open(); return }
        if attach.flags.contains(.showInSettingsDisclaimer) || attach.flags.contains(.notActivated) {
            confirmAttachBot(attach, peer: peer, context: context, origin: botOrigin, fromMenu: false, open: open)
        } else if attach.peer._asPeer().botInfo?.flags.contains(.canBeAddedToAttachMenu) == true {
            context.sayIfRefused(installAttachMenuBot(context: context, peer: peer._asPeer(), analyticsContext: botOrigin)) { if $0 { open() } }
        } else {
            open()
        }
    })
    progress?.bind(work)
}

public func chatOpenAttachMenuBot(_ bot: AttachMenuBot, context: any AccountContextProtocol, peerId: EnginePeer.Id, threadId: Int64?, replyId: EngineMessage.Id?, analyticsContext: AnalyticsContext) {
    var origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext).restricting(peerId: bot.peer.id)
    if let replyId { origin = origin.restricting(peerId: replyId.peerId) }
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    var opened = false
    let open: () -> Void = {
        guard !opened else { return }
        opened = true
        ChatNavigationHooks.openBrowserTabObserved(context, .webapp(bot: bot.peer, peerId: peerId, buttonText: "", url: nil, payload: nil, threadId: threadId, replyTo: replyId, fromMenu: false), analyticsContext: origin)
    }
    if bot.flags.contains(.showInSettingsDisclaimer) || bot.flags.contains(.notActivated) {
        confirmAttachBot(bot, peer: bot.peer, context: context, origin: origin, fromMenu: true, open: open)
    } else {
        open()
    }
}
