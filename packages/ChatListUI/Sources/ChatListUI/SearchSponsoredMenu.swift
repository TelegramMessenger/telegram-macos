import Cocoa
import TGUIKit
import Postbox
import TelegramCore

import SwiftSignalKit
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import LocalAnimations
import ShortPeerRow
import FeatureNavigation
import InputDataUI

func searchSponsoredMenu(_ adPeer: AdPeer, context: any AccountContextProtocol, removeAd: @escaping (AdPeer, Bool) -> Void) -> ContextMenu {
    let menu = ContextMenu()

    menu.addItem(ContextMenuItem(L.chatMessage.sponsoredAbout, handler: {
        if let modal = AppActions.perform(.chatListMakeSearchAdAboutController, context, ()) ?? nil {
            showModal(with: modal, for: context.window)
        }
    }, itemImage: MenuAnimation.menu_show_info.value))


    menu.addItem(ContextMenuItem(L.chatMessage.sponsoredReport, handler: {

        _ = showModalProgress(signal: context.engine.messages.reportAdMessage(opaqueId: adPeer.opaqueId, option: nil), for: context.window).startStandalone(next: { result in
            switch result {
            case .reported:
                showModalText(for: context.window, text: L.chatMessage.sponsoredReportAready)
            case .adsHidden:
                break
            case let .options(title, options):
                AppActions.perform(.featureShowSponsoredReport, context, (context.window, title, L.chatMessage.sponsoredReportLearnMore, L.chatMessage.sponsoredReport, SponsoredReportPage(title: L.chatMessage.sponsoredReportOptionTitle, options: options.map { .init(text: $0.text, id: $0.option) }), { report in
                    return context.engine.messages.reportAdMessage(opaqueId: adPeer.opaqueId, option: report.id) |> `catch` { error in
                        return .single(.reported)
                    } |> deliverOnMainQueue |> map { result -> SponsoredReportPage? in
                        switch result {
                        case let .options(_, options):
                            return SponsoredReportPage(title: report.text, options: options.map { .init(text: $0.text, id: $0.option) })
                        case .reported:
                            showModalText(for: context.window, text: L.chatMessage.sponsoredReportSuccess)
                            removeAd(adPeer, false)
                            return nil
                        case .adsHidden:
                            return nil
                        }
                    }

                }))
            }
        }, error: { error in
            switch error {
            case .premiumRequired:
                AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .noAds, true, nil, nil))
            case .generic:
                break
            }
        })
    }, itemImage: MenuAnimation.menu_restrict.value))


    if !context.premiumIsBlocked {
        menu.addItem(ContextSeparatorItem())

        menu.addItem(ContextMenuItem(L.search.adRemoveAd, handler: {
            if context.isPremium {
                _ = context.engine.accountData.updateAdMessagesEnabled(enabled: false).startStandalone()
                removeAd(adPeer, true)
                showModalText(for: context.window, text: L.chat.disableAdTooltip)
            } else {
                AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .noAds, true, nil, nil))
            }
        }, itemImage: MenuAnimation.menu_clear_history.value))
    }

    return menu
}
