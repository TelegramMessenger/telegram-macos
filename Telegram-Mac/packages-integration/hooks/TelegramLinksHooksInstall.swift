import TelegramMedia
import TelegramUtils

func installTelegramLinksHooks() {
    LinkHooks.install(LinkHooks(callbackLink: inAppLink.callback, globalLinkExecutor: {
        return globalLinkExecutor
    }, openExternalLink: { link, confirm in
        execute(inapp: .external(link: link, confirm))
    }, markdownLink: { contents in
        return inApp(for: contents.nsstring, context: appDelegate?.currentContext, openInfo: { peerId, _, _, _ in
            if let context = appDelegate?.currentContext {
                openChatWithLockdown(context, peerId: peerId)
            }
        })
    }, externalLink: inAppLink.external, copiedLinkURL: { value in
        guard let link = value as? inAppLink else { return nil }
        switch link {
        case .code, .hashtag, .callback:
            return nil
        default:
            return link.link
        }
    }))
}
