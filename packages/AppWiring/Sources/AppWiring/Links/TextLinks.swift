import InputDataUI
import LoomCore
import LoomUI
import FeatureScreensUI
import InputTextView
import OnDeviceSpeech
import SwiftSignalKit
import TelegramMedia
import ChatInputText; import ChatModeTypes
import InputView
import Postbox
import PlatformServices
import TelegramCore
import TelegramTheme
import TelegramLinks
import TelegramUtils

func detectedLinkValues(in string: String, type: [MessageTextEntityType], onlyInApp: Bool = false, context: (any AppAccountContext)? = nil, openInfo: ((PeerId, Bool, MessageId?, ChatInitialAction?) -> Void)? = nil, hashtag: ((String) -> Void)? = nil, command: ((String) -> Void)? = nil, applyProxy: ((ProxyServerSettings) -> Void)? = nil, dotInMention: Bool = false) -> [(range: NSRange, value: Any)] {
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

    func loadImage(_ _: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        let signal: Signal<LoomPixelImage?, NoError>
        if let peer {
            signal = peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil), displayDimensions: CGSize(width: size.width * scale, height: size.height * scale), font: .avatar(13), genCap: true, synchronousLoad: false) |> map { $0.0 }
        } else {
            signal = .single(emptyAvatarImage(size, type: .peer(colors: (theme.colors.peerColors(0).top.cgColor, theme.colors.peerColors(0).bottom.cgColor), letter: title.prefix(2).map(String.init), font: .avatar(13), cornerRadius: nil), bubble: false))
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
    guard language != toLang, let context = AppLinks.shared.accounts().first(where: { $0.window === window }) else { return nil }
    return {
        LoomScreens.present("translate.modal", context: context, state: ["from": .string(language ?? ""), "toLang": .string(toLang), "text": .string(text)])
    }
}

private func showHoverMenu(name: String, peer: Peer?, link: inAppLink, context: (any AppAccountContext), event: PlatformInputEvent, view: LoomView) {
    guard !LoomMenuPresenter.isShown, let window = view.hostWindow, window.isKeyWindow, view.bounds.contains(view.point(window.pointerLocation, fromHost: nil)) else { return }
    let facts: [String: Value] = ["kind": .string("hover"), "name": .string(name), "address": peer?.addressName.map(Value.string) ?? .null, "image": .string(HoverLinkAvatar.name)]
    var options = LoomMenuHost.Options()
    options.images = HoverLinkAvatar(account: context.account, peer: peer, title: name)
    LoomMenuHost.show(TextViewFormattedDateData.menuDocument, bundle: LoomMenuHost.bundle, data: facts, event: event, for: view, account: context, options: options) { id in
        if id == "open" { execute(inapp: link) }
    }
}

public var globalLinkExecutor: TextViewInteractions {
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
        case .stickerPack(_, .emoji, _, _): return .emojiPack
        case .stickerPack(_, .stickers, _, _): return .stickerPack
        case .joinchat, .botInvite: return .inviteLink
        default: return .plain
        }
    }, longHoverOnLink: { link, view in
        guard let link = link as? inAppLink, let view = view as? LoomView,
              let context = AppLinks.shared.current,
              let event = Platform.current.input.currentEvent else { return nil }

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
    interactions.localizeLinkCopy = { localizedString("Text.Context.Copy." + $0.rawValue) }
    interactions.resolveLink = { ($0 as? inAppLink)?.link }
    interactions.copyAttributedString = { copyWithFormat($0, linkURL: LinkHooks.shared.copiedLinkURL) }
    interactions.translation = translationAction
    interactions.translate = { text, window in
        translationAction(text, window: window).flatMap { open in LoomMenuHost.textItems("translation", facts: [:]) { _ in open() }.first }
    }
    interactions.copyValue = { value, range in value.copy(range, trims: false, linkURL: LinkHooks.shared.copiedLinkURL)?.write() == true }
    return interactions
}

private func copyWithFormat(_ text: NSAttributedString, linkURL: (Any) -> String?) -> Bool {
    let (copy, rtf) = ChatAttributedTextValue.legacy(text, linkURL: linkURL)
    return copyToClipboard(copy.state, rtf: rtf)
}

public extension LoomUIContext {
    mutating func connectLinks() {
        func native(_ value: Any) -> Any {
            if let markdown = value as? LoomMarkdownLink { return inAppLink.callback(markdown.target, { _ in }) }
            guard let target = value as? String else { return value }
            if LoomText.isValidEmail(target) || URL(string: target)?.scheme?.isEmpty == false { return inAppLink.external(link: target, false) }
            return inAppLink.callback(target, { _ in })
        }
        textMenu = { view, menu in view.showTextMenu(menu, nativeLink: native) }
        copyText = { LoomView.copyTextToPasteboard($0) }
        copyAttributedText = { copyWithFormat($0) { LinkHooks.shared.copiedLinkURL(native($0)) } }
    }
}
