import Cocoa
import InputTextView
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

final class ChatBotAdLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.botad" }
    override class var childControlIds: Set<String> { ["what", "dismiss", "media"] }

    private lazy var textView = InteractiveTextView()
    private var mediaView: ChatInteractiveContentView?
    private let menuDisposable = MetaDisposable()
    private let drawnContent = ChatBotAdContent()
    private var hostedText = false
    private var hostedMedia = false

    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        ChatPinnedImages(fallback: (chatInteraction.interactionContext as? LoomUIContextProviding)?.loomImages, context: chatInteraction.interactionContext)
    }

    private var adImages: ChatPinnedImages? {
        images as? ChatPinnedImages
    }

    deinit {
        menuDisposable.dispose()
    }

    override func prepare(_ state: ChatHeaderState) {
        guard let botAd = state.botAd else { return }
        drawnContent.stateChanged = { [weak self] in
            guard let self else { return }
            self.push(self.currentRecord())
        }
        drawnContent.update(message: botAd.message, images: adImages?.content, account: chatInteraction.interactionContext.account)
        if hostedText {
            textView.userInteractionEnabled = false
            textView.set(text: botAd.text, context: chatInteraction.interactionContext)
        }
        if drawnContent.photo == nil || hostedMedia {
            updateMediaView(botAd)
        } else {
            mediaView = nil
        }
        if let adAttribute = botAd.message.adAttribute {
            chatInteraction.markAdAsSeen(adAttribute.opaqueId)
        }
    }

    private func updateMediaView(_ botAd: ChatHeaderState.BotAdMessage) {
        guard let media = botAd.message.media.first else {
            mediaView = nil
            return
        }
        let current: ChatInteractiveContentView
        if let view = mediaView {
            current = view
        } else {
            current = ChatInteractiveContentView(frame: NSMakeRect(0, 0, 40, 40))
            mediaView = current
        }
        current.layer?.cornerRadius = 4
        current.update(with: media, size: current.frame.size, context: chatInteraction.interactionContext, parent: botAd.message, animated: false)
        current.fetch(userInitiated: true)
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        .record(["height": .double(0), "drawn": .bool(false)])
    }

    private func currentRecord() -> Value {
        guard let botAd = headerState.botAd else { return ChatBotAdLoomView.record(headerState, chatInteraction: chatInteraction) }
        let icon = theme.icons.chat_header_story_close
        let iconName = adImages?.named.names([ChatHeaderClusterButton(id: "dismiss", image: icon, label: "", value: "")]).first ?? ""
        var fields: [String: Value] = [
            "ad": .string(botAd.adHeader.attributedString.string),
            "adWidth": .double(Double(botAd.adHeader.layoutSize.width)),
            "adHeight": .double(Double(botAd.adHeader.layoutSize.height)),
            "what": .string(botAd.dismissLayout.attributedString.string),
            "whatWidth": .double(Double(botAd.dismissLayout.layoutSize.width)),
            "whatHeight": .double(Double(botAd.dismissLayout.layoutSize.height)),
            "header": .string(botAd.header.attributedString.string),
            "headerWidth": .double(Double(botAd.header.layoutSize.width)),
            "headerHeight": .double(Double(botAd.header.layoutSize.height)),
            "textWidth": .double(Double(botAd.text.layoutSize.width)),
            "textHeight": .double(Double(botAd.text.layoutSize.height)),
            "textY": .double(Double(10 + botAd.adHeader.layoutSize.height + 4 + botAd.header.layoutSize.height + 4)),
            "height": .double(Double(botAd.height)),
            "media": .bool(botAd.message.media.first != nil),
            "dismiss": .string(iconName),
            "dismissWidth": .double(Double(icon.backingSize.width)),
            "dismissHeight": .double(Double(icon.backingSize.height)),
            "drawn": .bool(false),
            "photo": .string(""),
        ]
        fields.merge(drawnContent.fields(botAd), uniquingKeysWith: { _, new in new })
        if let images = adImages?.content {
            images.register(emojis: drawnContent.textEmojis)
            images.retain(emojis: Set(drawnContent.textEmojis.keys))
        }
        return .record(LoomRecord(fields))
    }

    override func update(with state: ChatHeaderState, animated: Bool) {
        super.update(with: state, animated: animated)
        push(currentRecord())
    }

    override func measure(_ width: CGFloat) {
        headerState.botAd?.measure(width)
        prepare(headerState)
        push(currentRecord())
    }

    override func sizeRecord(_ size: NSSize) -> Value? {
        currentRecord()
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        if headerState.botAd != nil {
            push(currentRecord())
        }
    }

    override func media(_ element: Element) -> LoomNativeControl? {
        switch element.style.image {
        case "ad:text":
            if !hostedText, let botAd = headerState.botAd {
                hostedText = true
                textView.userInteractionEnabled = false
                textView.set(text: botAd.text, context: chatInteraction.interactionContext)
            }
            return ChatPinnedNativeView(textView)
        case "ad:media":
            if mediaView == nil, let botAd = headerState.botAd {
                hostedMedia = true
                updateMediaView(botAd)
            }
            return mediaView.map { ChatPinnedNativeView($0) }
        default:
            return nil
        }
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        guard let message = headerState.botAd?.message else { return }
        let chatInteraction = self.chatInteraction
        let context = chatInteraction.interactionContext
        switch ChatBotAdTap.route(action, hasLink: message.adAttribute != nil, isPremium: context.isPremium, hasOpaqueId: message.adAttribute?.opaqueId != nil) {
        case .open:
            if let adAttribute = message.adAttribute {
                ChatUIHooks.shared.executeInAppLink(adAttribute.url.nsstring, context, chatInteraction.openInfo)
                chatInteraction.markAdAction(adAttribute.opaqueId, adAttribute.hasContentMedia)
            }
        case .menu:
            guard let event = menuEvent() else { return }
            menuDisposable.set((chatMenuItems(for: message, entry: nil, textLayout: nil, chatInteraction: chatInteraction) |> deliverOnMainQueue).startStandalone(next: { [weak self] items in
                guard let self else { return }
                let menu = ContextMenu()
                menu.items = items
                AppMenu.show(menu: menu, event: event, for: menuAnchor)
            }))
        case .disableAds:
            if let opaqueId = message.adAttribute?.opaqueId {
                _ = context.engine.accountData.updateAdMessagesEnabled(enabled: false).startStandalone()
                chatInteraction.removeAd(opaqueId)
                showModalText(for: context.window, text: L.chat.disableAdTooltip)
            }
        case .premium:
            AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .noAds, true, nil, nil))
        case .media:
            drawnContent.fetch(message: message, account: context.account)
        case nil:
            break
        }
    }
}

enum ChatBotAdTap: Equatable {
    case open
    case menu
    case disableAds
    case premium
    case media

    static func route(_ action: LoomChatHeaderAction, hasLink: Bool, isPremium: Bool, hasOpaqueId: Bool) -> ChatBotAdTap? {
        switch action {
        case .openBotAd:
            return hasLink ? .open : nil
        case .botAdMenu:
            return .menu
        case .dismissBotAd:
            return isPremium && hasOpaqueId ? .disableAds : .premium
        case .openBotAdMedia:
            return .media
        default:
            return nil
        }
    }
}
