import Foundation
import ChatPermissions
import SwiftSignalKit
import TGUIKit
import TelegramCore
import TelegramMediaUtils
import Postbox
import LockdownMode
import InstantPageRendering
import MessageTextUtils
import MessageUtils
import TGCurrencyFormatter

func installMessagePermissionsHooks() {
    LockdownChatNavigationHooks.isOpen = { context, peerId in
        var isOpen = false
        context.bindings.rootNavigation().enumerateControllers { controller, _ in
            if let controller = controller as? ChatController, controller.chatLocation.peerId == peerId {
                isOpen = true
            }
            return isOpen
        }
        return isOpen
    }
    installMessagePermissionHooks(.init(canSendMessage: { peer, isThreadMode, threadData in
        return peer.canSendMessage(isThreadMode, threadData: threadData)
    }))
}

func installMessageTextUtilsHooks() {
    installMessageTextHooks(.init(currentContext: {
        return appDelegate?.currentContext
    }, formatAmount: { amount, currency in
        return TGCurrencyFormatter.shared().formatAmount(amount, currency: currency)
    }))
}

func installInstantPageUIHooks() {
    installInstantPageHooks(.init(highlightCode: { code, language, isDark, textColor, textFont, italicFont, mediumFont, themeKeys in
        let theme = SyntaxterTheme(dark: isDark, textColor: textColor, textFont: textFont, italicFont: italicFont, mediumFont: mediumFont, themeKeys: themeKeys)
        return CodeSyntax.cachedSyntax(code: code, language: language, theme: theme)
    }, audioPlayer: {
        return appDelegate?.sharedApplicationContextValue?.sharedContext.getAudioPlayer()
    }))
}
