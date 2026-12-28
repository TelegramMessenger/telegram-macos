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
import ChatModeTypes

func openWebBot(_ bot: AttachMenuBot, context: any AccountContextProtocol, analyticsContext: AnalyticsContext?) {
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
        let decision = AnalyticsDecision(context: origin.context, onEnd: origin.end)
        showModalAlert(for: context.hostWindow, data: data, completion: { _ in
            decision.resolve {
                _ = origin.preserving(context.engine.messages.acceptAttachMenuBotDisclaimer(botId: bot.peer.id)).start()
                context.sayIfRefused(installAttachMenuBot(context: context, peer: bot.peer._asPeer(), analyticsContext: origin.context), answered: {
                    guard $0 else { return }
                    if installBot {
                        LoomAppUI.toast(L.webApp.attachSuccess(bot.peer._asPeer().displayTitle), for: context.hostWindow)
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
