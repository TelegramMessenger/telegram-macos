import AppAnalytics
import PlatformServices
import TelegramCore
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import ChatModeTypes

func openWebBot(_ bot: AttachMenuBot, context: any AccountContextProtocol, analyticsContext: AnalyticsContext?) {
    let tab: BrowserTabData.Data = .simple(bot: bot.peer, url: nil, buttonText: "", source: .settings)
    let origin = BrowserAnalyticsOrigin(account: context, data: tab, inherited: analyticsContext)
    let open: () -> Void = {
        origin.perform {
            BrowserStateContext.get(context).open(tab: tab, analyticsContext: origin.context)
        }
    }
    guard bot.flags.contains(.showInSettingsDisclaimer) || bot.flags.contains(.notActivated) else { return open() }
    let joins = !bot.flags.contains(.notActivated) && bot.peer._asPeer().botInfo?.flags.contains(.canBeAddedToAttachMenu) == true && !bot.flags.contains(.showInAttachMenu)
    confirmWebBot(bot, joins: joins, context: context, analyticsContext: origin.context, onEnd: origin.end) { request in
        context.sayIfRefused(request, answered: {
            guard $0 else { return }
            if joins { LoomAppUI.toast(L.webApp.attachSuccess(bot.peer._asPeer().displayTitle), for: context.hostWindow) }
            open()
        })
    }
}

func confirmWebBot(_ bot: AttachMenuBot, joins: Bool, context: any AccountContextProtocol, window: PlatformWindow? = nil, analyticsContext: AnalyticsContext, onEnd: (() -> Void)? = nil, agreed: @escaping (Signal<Bool, AddBotToAttachMenuError>) -> Void) {
    let spec: Value = ["title": .string(L.webBot.accountDisclaimerTitle), "text": .string(L.webBot.accountDisclaimerText + "\n\n" + L.webBot.accountDisclaimerWrite),
                       "description": joins ? .string(L.webBot.accountDesclaimerDesc(bot.shortName)) : .null, "ok": .string(L.webBot.accountDisclaimerOK),
                       "option": .string(L.webBot.accountDisclaimerThird), "mandatory": true, "single": true]
    let decision = AnalyticsDecision(context: analyticsContext, onEnd: onEnd)
    LoomAppUI.ask(spec: spec, for: window ?? context.hostWindow, closed: { decision.dismissed() }) { answer in
        guard !answer.dismissed else { return }
        decision.resolve {
            guard answer.ok else { return }
            let accepted = context.engine.messages.acceptAttachMenuBotDisclaimer(botId: bot.peer.id) |> map { _ -> Bool in } |> castError(AddBotToAttachMenuError.self)
            agreed(installAttachMenuBot(context: context, peer: bot.peer._asPeer(), analyticsContext: analyticsContext) |> then(accepted))
        }
    }
}

public func openJoinChatBotWebView(context: any AccountContextProtocol, botId: EnginePeer.Id, url: String?, queryId: Int64, joinedPeerId: EnginePeer.Id?, analyticsContext: AnalyticsContext?) {
    BrowserStateContext.get(context).openJoinChatWebView(botId: botId, url: url, queryId: queryId, peerId: joinedPeerId, analyticsContext: analyticsContext)
}
