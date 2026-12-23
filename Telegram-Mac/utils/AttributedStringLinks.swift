import InputDataUI
import LoomCore
import LoomUI
import FeatureScreensUI
import InputTextView
import OnDeviceSpeech
import SwiftSignalKit
import TelegramMedia
import ChatModeTypes
import Cocoa
import InputView
import Postbox
import LoomAppKit; import FoundationUtils
import TelegramCore
import TelegramTheme
import TelegramLinks
import TelegramUtils

func detectedLinkValues(in string: String, type: [MessageTextEntityType], onlyInApp: Bool = false, context: AccountContext? = nil, openInfo: ((PeerId, Bool, MessageId?, ChatInitialAction?) -> Void)? = nil, hashtag: ((String) -> Void)? = nil, command: ((String) -> Void)? = nil, applyProxy: ((ProxyServerSettings) -> Void)? = nil, dotInMention: Bool = false) -> [(range: NSRange, value: Any)] {
    let allowed = ["telegram.org", "telegram.dog", "telegram.me", "telegra.ph", "telesco.pe"]
    return detectedTextLinks(in: string, mentions: type.contains(.Mention), hashtags: type.contains(.Hashtag), commands: type.contains(.BotCommand), dotInMention: dotInMention).compactMap { detected -> (range: NSRange, value: Any)? in
        let (range, sublink) = (detected.range, detected.text)
        guard let context else {
            return onlyInApp ? nil : (range, inAppLink.external(link: sublink, false))
        }
        let link = inApp(for: sublink as NSString, context: context, openInfo: openInfo, hashtag: hashtag, command: command, applyProxy: applyProxy)
        guard onlyInApp, case let .external(external, _) = link else { return (range, link) }
        guard let url = URL(string: external) else { return nil }
        if let host = url.host, allowed.contains(host) { return (range, inAppLink.external(link: sublink, false)) }
        return allowed.contains(external) ? (range, inAppLink.external(link: sublink, false)) : nil
    }
}

private final class HoverLinkAvatar: LoomImageSource {
    static let name = "hoverLink:avatar"
    private let account: Account
    private let peer: Peer?
    private let title: String

    init(account: Account, peer: Peer?, title: String) {
        self.account = account
        self.peer = peer
        self.title = title
    }

    func handles(_ name: String) -> Bool {
        name == HoverLinkAvatar.name
    }

    func loadImage(_ _: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let signal: Signal<CGImage?, NoError>
        if let peer {
            signal = peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil), displayDimensions: NSMakeSize(size.width * scale, size.height * scale), font: .avatar(13), genCap: true, synchronousLoad: false) |> map { $0.0 }
        } else {
            signal = .single(renderEmptyPhoto(size, type: .peer(colors: (theme.colors.peerColors(0).top.cgColor, theme.colors.peerColors(0).bottom.cgColor), letter: title.prefix(2).map(String.init), font: .avatar(13), cornerRadius: nil), bubble: false))
        }
        let disposable = (signal |> deliverOnMainQueue).start(next: { image in
            if let image { update(image, false) }
        })
        return LoomImageRequest { disposable.dispose() }
    }
}

private func translationAction(_ text: String, window: PlatformWindow) -> (() -> Void)? {
    let language = Translate.detectLanguage(for: text)
    let toLang = appAppearance.languageCode
    var current: AccountContext?
    appDelegate?.enumerateAccountContexts { context in
        if context.window === window {
            current = context
        }
    }
    guard language != toLang, let context = current else { return nil }
    return {
        LoomScreens.present("translate.modal", context: context, state: ["from": .string(language ?? ""), "toLang": .string(toLang), "text": .string(text)])
    }
}

private func showHoverMenu(name: String, peer: Peer?, link: inAppLink, context: AccountContext, event: NSEvent, view: NSView) {
    let mouseLocation = view.window?.mouseLocationOutsideOfEventStream ?? .zero
    let localPoint = view.convert(mouseLocation, from: nil)
    guard !LoomMenuPresenter.isShown, view.window?.isKeyWindow == true, view.bounds.contains(localPoint) else { return }
    let facts: [String: Value] = ["kind": .string("hover"), "name": .string(name), "address": peer?.addressName.map(Value.string) ?? .null, "image": .string(HoverLinkAvatar.name)]
    var options = LoomMenuHost.Options()
    options.images = HoverLinkAvatar(account: context.account, peer: peer, title: name)
    LoomMenuHost.show(TextViewFormattedDateData.menuDocument, bundle: LoomMenuHost.bundle, data: facts, event: event, for: view, account: context, options: options) { id in
        if id == "open" { execute(inapp: link) }
    }
}

var globalLinkExecutor: TextViewInteractions {
    let interactions = TextViewInteractions(processURL: { link in
        if let link = link as? inAppLink {
            execute(inapp: link, progress: LoomSpinnerBinding.current)
        }
    }, isDomainLink: { value, origin in
        guard let value = value as? inAppLink else { return false }
        if case .code = value { return false }
        if case .external = value { return true }
        if let origin, origin != value.link, !origin.isEmpty && origin != "‌" { return true }
        return false
    }, makeLinkType: { link, url in
        guard let link = link as? inAppLink else { return .plain }
        switch link {
        case .botCommand: return .command
        case .hashtag: return .hashtag
        case .code: return .code
        case .followResolvedName: return url.hasPrefix("@") ? .username : .plain
        case let .external(link, _):
            if LoomText.isValidEmail(link) { return .email }
            return telegram_me.contains(where: { link.contains($0 + "joinchat/") }) ? .inviteLink : .plain
        case let .stickerPack(_, source, _, _):
            switch source {
            case .emoji: return .emojiPack
            case .stickers: return .stickerPack
            }
        case .joinchat, .botInvite: return .inviteLink
        default: return .plain
        }
    }, localizeLinkCopy: { type in
        copyContextText(from: type)
    }, resolveLink: { link in
        (link as? inAppLink)?.link
    }, copyAttributedString: { string in
        let legacy = ChatAttributedTextValue.legacy(string, linkURL: LinkHooks.shared.copiedLinkURL)
        return copyToClipboard(legacy.copy.state, rtf: legacy.rtf)
    }, translate: { text, window in
        translationAction(text, window: window).flatMap { open in
            LoomMenuHost.textItems("translation", facts: [:]) { _ in open() }.first
        }
    }, translation: { text, window in
        translationAction(text, window: window)
    }, longHoverOnLink: { link, view in
        guard let link = link as? inAppLink,
              let context = appDelegate?.activeContext(for: nil),
              let event = Platform.current.input.nativeEvent else { return nil }

        switch link {
        case let .followResolvedName(_, username, _, _, _, _, _):
            return (namedPeer(username, context: context) |> deliverOnMainQueue).start(next: { peer in
                guard let peer else { return }
                view.removeAllToolTips()
                showHoverMenu(name: peer._asPeer().displayTitle, peer: peer._asPeer(), link: link, context: context, event: event, view: view)
            })
        case let .joinchat(_, hash, _, _):
            return (context.engine.peers.joinLinkInformation(hash) |> deliverOnMainQueue).start(next: { result in
                view.removeAllToolTips()
                switch result {
                case let .alreadyJoined(peer), let .peek(peer, _):
                    showHoverMenu(name: peer._asPeer().displayTitle, peer: peer._asPeer(), link: link, context: context, event: event, view: view)
                case let .invite(invite):
                    showHoverMenu(name: invite.title, peer: nil, link: link, context: context, event: event, view: view)
                case .invalidHash:
                    return
                }
            })
        default:
            return nil
        }
    })
    interactions.copyValue = { value, range in value.copy(range, trims: false, linkURL: LinkHooks.shared.copiedLinkURL)?.write() == true }
    return interactions
}

func copyContextText(from type: LinkType) -> String {
    switch type {
    case .username: return L.text.contextCopyUsername
    case .command: return L.text.contextCopyCommand
    case .hashtag: return L.text.contextCopyHashtag
    case .email: return L.text.contextCopyEmail
    case .plain: return L.text.contextCopyLink
    case .inviteLink: return L.text.contextCopyInviteLink
    case .stickerPack: return L.text.contextCopyStickerPack
    case .emojiPack: return L.text.contextCopyEmojiPack
    case .code: return L.text.contextCopyCode
    }
}
