import AppAnalytics
import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import Strings
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import Svg

public func installAttachMenuBot(context: any AccountContextProtocol, peer: Peer, analyticsContext: AnalyticsContext?, completion: @escaping (Bool) -> Void) {
    let origin = analyticsContext.map {
        Analytics.shared.captureContext(engine: context.engine, peerId: peer.id, inherited: $0)
    }
    let presentation = origin?.beginPresentation()
    defer { presentation?.end() }
    var signal = context.engine.messages.addBotToAttachMenu(botId: peer.id, allowWrite: true) |> take(1) |> deliverOnMainQueue
    if let origin { signal = origin.preservingPresentation(signal) }
    _ = signal.start(next: { value in
        if value { completion(value) }
    })
}

public func openWebBot(_ bot: AttachMenuBot, context: any AccountContextProtocol, analyticsContext: AnalyticsContext?) {
    let tab: BrowserTabData.Data = .simple(bot: bot.peer, url: nil, buttonText: "", source: .settings)
    let origin = BrowserAnalyticsOrigin(account: context, data: tab, inherited: analyticsContext)
    let open: () -> Void = {
        origin.perform {
            BrowserStateContext.get(context).open(tab: tab, analyticsContext: origin.context)
        }
    }
    if bot.flags.contains(.showInSettingsDisclaimer) || bot.flags.contains(.notActivated) {
        let options: [ModalAlertData.Option] = [.init(string: L.webBot.accountDisclaimerThird, isSelected: false, mandatory: true)]
        var description: ModalAlertData.Description?
        let installBot = !bot.flags.contains(.notActivated) && bot.peer._asPeer().botInfo?.flags.contains(.canBeAddedToAttachMenu) == true && !bot.flags.contains(.showInAttachMenu)
        if installBot {
            description = .init(string: L.webBot.accountDesclaimerDesc(bot.shortName), onlyWhenEnabled: false)
        }
        let data = ModalAlertData(title: L.webBot.accountDisclaimerTitle, info: L.webBot.accountDisclaimerText, description: description, ok: L.webBot.accountDisclaimerOK, options: options)
        let decision = BrowserDecision(origin: origin)
        showModalAlert(for: context.window, data: data, completion: { _ in
            decision.resolve {
                _ = origin.preserving(context.engine.messages.acceptAttachMenuBotDisclaimer(botId: bot.peer.id)).start()
                installAttachMenuBot(context: context, peer: bot.peer._asPeer(), analyticsContext: origin.context, completion: { _ in
                    if installBot {
                        LoomAppUI.toast(L.webApp.attachSuccess(bot.peer._asPeer().displayTitle), for: context.window)
                    }
                    open()
                })
            }
        }, cancel: {
            decision.resolve {}
        }, onDeinit: {
            decision.dismissed()
        })
    } else {
        open()
    }
}

public func openJoinChatBotWebView(context: any AccountContextProtocol, botId: PeerId, url: String?, queryId: Int64, joinedPeerId: PeerId?, analyticsContext: AnalyticsContext?) {
    BrowserStateContext.get(context).openJoinChatWebView(botId: botId, url: url, queryId: queryId, peerId: joinedPeerId, analyticsContext: analyticsContext)
}
