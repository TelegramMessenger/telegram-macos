import ChatHistoryModel
import ChatUI
import Cocoa
import LockdownMode
import TGUIKit
import Postbox
import TelegramCore
import WebAppUI
import TelegramTheme

func installBrowserUIHooks() {
    installBrowserHooks(BrowserHooks(makeSharePreviewMessageItem: { initialSize, context, message, heightDidChange in
        let interactions = ChatInteraction(chatLocation: .peer(context.peerId), context: context, isLogInteraction: true)
        let entry = ChatHistoryEntry.MessageEntry(message, .init(message), true, theme.bubbled ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        if LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never, message.media.first is TelegramMediaWidget {
            return ChatMessagePreview.makeWidgetPreviewRow(initialSize, entry: entry, interaction: interactions, presentation: theme, heightDidChange: heightDidChange)
        }
        return ChatMessagePreview.makeRow(initialSize, entry: entry, interaction: interactions, presentation: theme)
    }))
}
