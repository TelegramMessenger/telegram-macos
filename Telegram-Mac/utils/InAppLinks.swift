import Localization
import Cocoa
import Foundation
import TGUIKit
import TelegramCore
import TGModernGrowingTextView
import Postbox
import SwiftSignalKit
import MtProtoKit
import ThemeSettings
import Translate
import InputView
import TelegramMedia
import InAppSettings
import TelegramMediaUtils
import WalletContext
import AppAnalytics
import LockdownMode
import SettingsUI
import InputDataUI
import LoomCore
import PasscodeUI
import DataUsageUI
import ChatModeTypes
import TelegramTheme
import TelegramLinks
import AffiliateUI
import AlertsUI
import AuthUI
import BoostUI
import CallsUI
import ChannelAdminUI
import ChatHistoryModel
import ChatListUI
import ComposeUI
import EntertainmentUI
import InlineStickerLayer
import InviteLinksUI
import LocalAnimations
import MonetizationUI
import PassportUI
import PaymentsUI
import PremiumUI
import SelectPeersUI
import ShareUI
import StarsUI
import TelegramContext
import TelegramUtils
import TranslateUI
import WallpaperUI
import WebAppUI
import GroupCallScreenUI













private let inapp:String = "chat://"



private struct UrlHandlingConfiguration {
    static var defaultValue: UrlHandlingConfiguration {
        return UrlHandlingConfiguration(token: nil, domains: [], urlAuthDomains: [])
    }
    
    public let token: String?
    public let domains: [String]
    public let urlAuthDomains: [String]
    
    fileprivate init(token: String?, domains: [String], urlAuthDomains: [String]) {
        self.token = token
        self.domains = domains
        self.urlAuthDomains = urlAuthDomains
    }
    
    static func with(appConfiguration: AppConfiguration) -> UrlHandlingConfiguration {
        if let data = appConfiguration.data {
            let urlAuthDomains = data["url_auth_domains"] as? [String] ?? []
            if let token = data["autologin_token"] as? String, let domains = data["autologin_domains"] as? [String] {
                return UrlHandlingConfiguration(token: token, domains: domains, urlAuthDomains: urlAuthDomains)
            }
        }
        return .defaultValue
    }
}

private let cachedUrlHandlingPair = Atomic<(config: AppConfiguration, result: UrlHandlingConfiguration)?>(value: nil)

@inline(__always)
private func urlHandlingConfiguration(for appConfiguration: AppConfiguration) -> UrlHandlingConfiguration {
    if let cached = cachedUrlHandlingPair.with({ $0 }), cached.config == appConfiguration {
        return cached.result
    }
    let result = UrlHandlingConfiguration.with(appConfiguration: appConfiguration)
    _ = cachedUrlHandlingPair.swap((appConfiguration, result))
    return result
}




func resolveUsername(username: String, context: AccountContext) -> Signal<Peer?, NoError> {
    if username.hasPrefix(privateTelegramPeerPrefix), let range = username.range(of: privateTelegramPeerPrefix) {
        if let channelId = Int64(username[range.upperBound...]), let id = PeerId._optionalInternalFromInt64Value(channelId) {
            let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: id)
            
            let peerSignal: Signal<Peer?, NoError> = context.account.postbox.transaction { transaction -> Peer? in
                return transaction.getPeer(peerId)
                } |> mapToSignal { peer in
                    if let peer = peer {
                        return .single(peer)
                    } else {
                        return context.engine.peers.findChannelById(channelId: peerId.id._internalGetInt64Value()) |> map { $0?._asPeer() }
                    }
            }
            
            return peerSignal |> deliverOnMainQueue |> map { peer in
                if let peer = peer {
                    if let peer = peer as? TelegramChannel {
                        if peer.participationStatus != .member {
                            return nil
                        }
                    }
                }
                return peer
            }
        } else {
            return .single(nil)
        }
    } else {
        return context.engine.peers.resolvePeerByName(name: username, referrer: nil) |> filter { $0 != .progress } |> mapToSignal { result -> Signal<Peer?, NoError> in
            return .single(result.result?._asPeer())
        } |> deliverOnMainQueue
    }
    
}




var globalLinkExecutor:TextViewInteractions {
    get {
        return TextViewInteractions(processURL:{(link) in
            if let link = link as? inAppLink {
                switch link {
                case .requestSecureId:
                    break // never execute from inapp
                default:
                    execute(inapp:link)
                }
            }
        }, isDomainLink: { value, origin in
            if let value = value as? inAppLink {
                switch value {
                case .external:
                    return true
                default:
                    if let origin = origin {
                        if origin != value.link, !origin.isEmpty && origin != "‌" {
                            return true
                        }
                    }
                    return false
                }
            }
            return false
        }, makeLinkType: { link, url in
            if let link = link as? inAppLink {
                switch link {
                case .botCommand:
                    return .command
                case .hashtag:
                    return .hashtag
                case .code:
                    return .code
                case .followResolvedName:
                    if url.hasPrefix("@") {
                        return .username
                    } else {
                        return .plain
                    }
                case let .external(link, _):
                    if isValidEmail(link) {
                        return .email
                    } else if telegram_me.first(where: {link.contains($0 + "joinchat/")}) != nil {
                        return .inviteLink
                    } else {
                        return .plain
                    }
                case let .stickerPack(_, source, _, _):
                    switch source {
                    case .emoji:
                        return .emojiPack
                    case .stickers:
                        return .stickerPack
                    }
                case .joinchat, .botInvite:
                    return .inviteLink
                default:
                    return .plain
                }
            }
            return .plain
        }, localizeLinkCopy: { type in
            return copyContextText(from: type)
        }, resolveLink: { link in
            return (link as? inAppLink)?.link
        }, copyAttributedString: { string in
            let pb = NSPasteboard.general

 
            let modified = NSMutableAttributedString(attributedString: chatTextInputCopyText(string))
            
            var replaceRanges:[(NSRange, String)] = []
            
            string.enumerateAttributes(in: string.range, options: [.reverse], using: { attr, range, _ in
                if let appLink = attr[NSAttributedString.Key.link] as? inAppLink {
                    switch appLink {
                    case .code, .hashtag, .callback:
                        break
                    default:
                        if appLink.link != modified.string.nsstring.substring(with: range) {
                            modified.addAttribute(TextInputAttributes.textUrl, value: TextInputTextUrlAttribute(url: appLink.link), range: range)
                        }
                    }
                }
                if let sticker = attr[TextInputAttributes.embedded] as? InlineStickerItem {
                    if case let .attribute(emoji) = sticker.source {
                        modified.addAttribute(TextInputAttributes.customEmoji, value: TextInputTextCustomEmojiAttribute(fileId: emoji.fileId, file: emoji.file, emoji: emoji.emoji), range: range)
                        replaceRanges.append((range, emoji.emoji))
                    }
                }
            })
            
            for range in replaceRanges.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
                modified.replaceCharacters(in: range.0, with: range.1)
            }
            

            let input = ChatTextInputState(attributedText: modified, selectionRange: 0 ..< modified.length)
            
            if !modified.string.isEmpty {
                pb.clearContents()
                let rtf = try? modified.data(from: modified.range, documentAttributes: [NSAttributedString.DocumentAttributeKey.documentType : NSAttributedString.DocumentType.rtf])
                
                
                pb.declareTypes([.rtf, .kInApp], owner: nil)

                let encoder = AdaptedPostboxEncoder()
                let encoded = try? encoder.encode(input)
                
                if let data = encoded {
                    pb.setData(data, forType: .kInApp)
                }
                if let rtf = rtf {
                    pb.setData(rtf, forType: .rtf)
                    pb.setString(modified.string, forType: .string)
                    return true
                }
            }
            
            return false
        }, translate: { text, window in
            let language = Translate.detectLanguage(for: text)
            let toLang = appAppearance.languageCode
            var current: AccountContext?
            appDelegate?.enumerateAccountContexts({ context in
                if context.window === window {
                    current = context
                }
            })
            
            if language != toLang, let context = current {
                return ContextMenuItem(L.chat.contextTranslate, handler: {
                    if let modal = TranslateModalController(context: context, from: language, toLang: toLang, text: text) {
                        showModal(with: modal, for: context.window)
                    }
                }, itemImage: MenuAnimation.menu_translate.value)
            } else {
                return nil
            }
        }, longHoverOnLink: { link, view in
            guard let link = link as? inAppLink else { return nil }
            guard let context = appDelegate?.activeContext(for: nil) else { return nil }
            guard let event = Control.currentInteractionEvent else { return nil }

            switch link {
            case let .followResolvedName(_, username, _, _, _, _, _):
                return (context.engine.peers.resolvePeerByName(name: username, referrer: nil) |> deliverOnMainQueue).start(next: { result in
                    switch result {
                    case let .result(peer):
                        guard let peer = peer else { return }
                        let p = peer._asPeer()
                        let menu = ContextMenu()

                        var title: String = p.displayTitle
                        if let address = p.addressName, !address.isEmpty {
                            title += " (@\(address))"
                        }

                        view.removeAllToolTips()

                        let nameItem = ContextMenuItem(title, handler: {
                            execute(inapp: link)
                        }, image: NSImage(resource: .menuAtsign), removeTail: false)
                        ContextMenuItem.makeItemAvatar(nameItem, account: context.account, peer: p, source: .peer(p, p.smallProfileImage, p.namePeerColor, p.displayLetters, nil, nil))
                        menu.addItem(nameItem)

                        let mouseLocation = view.window?.mouseLocationOutsideOfEventStream ?? .zero
                        let localPoint = view.convert(mouseLocation, from: nil)
                        if !contextMenuOnScreen(), view.window?.isKeyWindow == true, view.bounds.contains(localPoint) {
                            let appMenu = AppMenu(menu: menu)
                            appMenu.show(event: event, view: view)
                        }
                    case .progress:
                        break
                    }
                })
            case let .joinchat(_, hash, _, _):
                return (context.engine.peers.joinLinkInformation(hash) |> deliverOnMainQueue).start(next: { result in
                    let menu = ContextMenu()
                    view.removeAllToolTips()

                    switch result {
                    case let .alreadyJoined(peer):
                        let p = peer._asPeer()
                        var title: String = p.displayTitle
                        if let address = p.addressName, !address.isEmpty {
                            title += " (@\(address))"
                        }
                        let nameItem = ContextMenuItem(title, handler: {
                            execute(inapp: link)
                        }, image: NSImage(resource: .menuAtsign), removeTail: false)
                        ContextMenuItem.makeItemAvatar(nameItem, account: context.account, peer: p, source: .peer(p, p.smallProfileImage, p.namePeerColor, p.displayLetters, nil, nil))
                        menu.addItem(nameItem)
                    case let .invite(invite):
                        let nameItem = ContextMenuItem(invite.title, handler: {
                            execute(inapp: link)
                        }, image: NSImage(resource: .menuAtsign), removeTail: false)
                        let letters = invite.title.prefix(2).map { String($0) }
                        let colors = theme.colors.peerColors(0)
                        let signal = generateEmptyPhoto(NSMakeSize(18, 18), type: .peer(colors: colors, letter: letters, font: .avatar(13), cornerRadius: nil), bubble: false) |> deliverOnMainQueue
                        nameItem.contextObject = signal.start(next: { [weak nameItem] image in
                            if let image = image {
                                nameItem?.image = NSImage(cgImage: image, size: NSMakeSize(18, 18))
                            }
                        })
                        menu.addItem(nameItem)
                    case let .peek(peer, _):
                        let p = peer._asPeer()
                        var title: String = p.displayTitle
                        if let address = p.addressName, !address.isEmpty {
                            title += " (@\(address))"
                        }
                        let nameItem = ContextMenuItem(title, handler: {
                            execute(inapp: link)
                        }, image: NSImage(resource: .menuAtsign), removeTail: false)
                        ContextMenuItem.makeItemAvatar(nameItem, account: context.account, peer: p, source: .peer(p, p.smallProfileImage, p.namePeerColor, p.displayLetters, nil, nil))
                        menu.addItem(nameItem)
                    case .invalidHash:
                        return
                    }
                    let mouseLocation = view.window?.mouseLocationOutsideOfEventStream ?? .zero
                    let localPoint = view.convert(mouseLocation, from: nil)
                    if !contextMenuOnScreen(), view.window?.isKeyWindow == true, view.bounds.contains(localPoint) {
                        let appMenu = AppMenu(menu: menu)
                        appMenu.show(event: event, view: view)
                    }
                })
            default:
                return nil
            }
        })
    }
}

func copyContextText(from type: LinkType) -> String {
    switch type {
    case .username:
        return L.text.contextCopyUsername
    case .command:
        return L.text.contextCopyCommand
    case .hashtag:
        return L.text.contextCopyHashtag
    case .email:
        return L.text.contextCopyEmail
    case .plain:
        return L.text.contextCopyLink
    case .inviteLink:
        return L.text.contextCopyInviteLink
    case .stickerPack:
        return L.text.contextCopyStickerPack
    case .emojiPack:
        return L.text.contextCopyEmojiPack
    case .code:
        return L.text.contextCopyCode
    }
}

private func pushSelectivePrivacySettings(context: AccountContext, kind: SelectivePrivacySettingsKind, navigation: MajorNavigationController) {
    let privacySignal = context.engine.privacy.requestAccountPrivacySettings()
    let callsSignal: Signal<(VoiceCallSettings, VoipConfiguration)?, NoError>
    if case .voiceCalls = kind {
        callsSignal = combineLatest(context.sharedContext.accountManager.sharedData(keys: [ApplicationSharedPreferencesKeys.voiceCallSettings]), context.account.postbox.preferencesView(keys: [PreferencesKeys.voipConfiguration]))
            |> take(1)
            |> map { sharedData, view -> (VoiceCallSettings, VoipConfiguration)? in
                let voiceCallSettings: VoiceCallSettings = sharedData.entries[ApplicationSharedPreferencesKeys.voiceCallSettings]?.get(VoiceCallSettings.self) ?? .defaultSettings
                let voipConfiguration = view.values[PreferencesKeys.voipConfiguration]?.get(VoipConfiguration.self) ?? .defaultValue
                return (voiceCallSettings, voipConfiguration)
            }
    } else {
        callsSignal = .single(nil)
    }

    _ = (combineLatest(privacySignal, callsSignal)
        |> deliverOnMainQueue).start(next: { info, callSettings in
            let current: SelectivePrivacySettings
            switch kind {
            case .presence:
                current = info.presence
            case .groupInvitations:
                current = info.groupInvitations
            case .voiceCalls:
                current = info.voiceCalls
            case .profilePhoto:
                current = info.profilePhoto
            case .forwards:
                current = info.forwards
            case .phoneNumber:
                current = info.phoneNumber
            case .voiceMessages:
                current = info.voiceMessages
            case .bio:
                current = info.bio
            case .birthday:
                current = info.birthday
            case .gifts:
                current = info.giftsAutoSave
            case .savedMusic:
                current = info.savedMusic
            }

            if let controller = selectivePrivacySettingsController(context, kind: kind, current: current, callSettings: kind == .voiceCalls ? info.voiceCallsP2P : nil, phoneDiscoveryEnabled: nil, updated: { updated, updatedCallSettings, _, _ in }) {
                navigation.push(controller)
            }
        })
}

private func detectIDNHomograph(_ host: String) -> (isHomograph: Bool, asciiHost: String?) {

    let asciiHost = (host as NSString).addingPercentEncoding(withAllowedCharacters: .urlHostAllowed)
        .flatMap { URL(string: "http://\($0)")?.host }

    if let asciiHost = asciiHost, asciiHost.lowercased().hasPrefix("xn--") || asciiHost.contains("xn--") {
        return (true, asciiHost)
    }

    return (false, asciiHost ?? host)
}

private func analyticsLinkKind(_ inapp: inAppLink) -> AnalyticsEvents.LinkOpenLinkKind? {
    if inapp.link.isEmpty {
        return nil
    }
    switch inapp {
    case let .followResolvedName(_, _, postId, _, _, action, _):
        switch action {
        case .some(.makeWebview), .some(.openWebview):
            return .miniApp
        default:
            return postId != nil ? .message : .peer
        }
    case .peerInfo, .inviteBotToGroup:
        return .peer
    case .comments, .topic:
        return .message
    case .joinchat, .botInvite:
        return .invite
    case .stickerPack:
        return .stickers
    case .theme:
        return .theme
    case .socks:
        return .proxy
    case .external:
        return .external
    case .botCommand, .callback, .code, .hashtag, .logout, .nothing, .urlAuth, .oauth:
        return nil
    default:
        return .other
    }
}

private func openNoPaidMessagesPeer(_ peer: EnginePeer, token: String, context: AccountContext, window: Window, callback: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) {
    guard case let .user(user) = peer, user.botInfo == nil, peer.id != context.peerId else {
        let raw = peer._asPeer()
        callback(peer.id, raw.isChannel || raw.isSupergroup || raw.isBot, nil, nil)
        return
    }
    let importSignal = context.engine.peers.importNoPaidMessagesToken(peerId: peer.id, token: token)
    |> map(Optional.init)
    |> `catch` { error -> Signal<EnginePeer?, ImportNoPaidMessagesTokenError> in
        if case .invalidToken = error {
            return .single(nil)
        }
        return .fail(error)
    }
    let _ = showModalProgress(signal: importSignal |> deliverOnMainQueue, for: window).start(next: { updatedPeer in
        callback(peer.id, true, nil, nil)
        if updatedPeer == nil {
            showModalText(for: window, text: L.inAppLinks.freeMessageLinkInvalid)
        }
    }, error: { _ in
        callback(peer.id, true, nil, nil)
        alert(for: window, info: L.unscoped.unknownError)
    })
}

private final class InAppLinkOrigin {
    let context: AnalyticsContext?
    private let presentation: AnalyticsPresentation?

    init(_ context: AnalyticsContext?) {
        self.context = context
        self.presentation = context?.beginPresentation()
    }

    func restricting(context: AccountContext, peerId: PeerId) -> InAppLinkOrigin {
        return InAppLinkOrigin(self.context.map {
            Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: $0)
        })
    }

    func perform<T>(_ action: () -> T) -> T {
        let delivery = context?.beginPresentation()
        defer { delivery?.end() }
        return action()
    }

    func preserving<Value, Failure>(_ signal: Signal<Value, Failure>) -> Signal<Value, Failure> {
        return context?.preservingPresentation(signal) ?? signal
    }
}

private func openResolvedLinkPeer(_ peer: Peer, messageId: MessageId?, action: ChatInitialAction?, forceProfile: Bool, context: AccountContext, window: Window, origin inheritedOrigin: InAppLinkOrigin, callback: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) {
    let origin = inheritedOrigin.restricting(context: context, peerId: peer.id)
    origin.perform {
        var joinVoiceChatAction: ChatInitialAction?
        if case .joinVoiceChat = action {
            joinVoiceChatAction = action
        }
        let current = context.bindings.rootNavigation().controller as? ChatController
        if peer.isForum, messageId == nil, let joinVoiceChatAction, let current, current.chatLocation.peerId == peer.id, current.mode == .history || current.mode.isTopicMode {
            closeAllModals(window: window)
            context.window.makeKeyAndOrderFront(nil)
            current.chatInteraction.invokeInitialAction(action: joinVoiceChatAction)
            return
        }
        if peer.isForum {
            closeAllModals(window: window)
            if let messageId {
                let signal = context.engine.messages.getMessagesLoadIfNecessary([messageId])
                |> filter { result in
                    if case .result = result { return true }
                    return false
                }
                |> take(1)
                |> deliverOnMainQueue
                _ = origin.preserving(signal).start(next: { result in
                    if case let .result(messages) = result, let threadId = messages.first?.threadId {
                        let focusMessageId = threadId == Int64(messageId.id) ? nil : messageId
                        let ready = ForumUI.openTopic(threadId, peerId: peer.id, context: context, messageId: focusMessageId, animated: true, addition: true, analyticsContext: origin.context)
                        _ = origin.preserving(ready |> take(1)).start(next: { opened in
                            if !opened {
                                ForumUI.open(peer.id, addition: true, context: context, analyticsContext: origin.context)
                            }
                        })
                    }
                })
            } else {
                let reusesCurrentView = current?.chatLocation == ChatLocation.peer(peer.id)
                ForumUI.open(peer.id, addition: true, context: context, initialAction: reusesCurrentView ? nil : joinVoiceChatAction, analyticsContext: origin.context)
            }
        } else {
            let openChat: Bool
            if case .inputText = action {
                openChat = true
            } else {
                openChat = false
            }
            var peerId = peer.id
            if case .direct = action, let linkedMonoforumId = (peer as? TelegramChannel)?.linkedMonoforumId {
                peerId = linkedMonoforumId
            }
            let destination = origin.restricting(context: context, peerId: peerId)
            destination.perform {
                callback(peerId, (peer.isChannel || peer.isSupergroup || peer.isBot || openChat) && !forceProfile, messageId, forceProfile ? nil : action)
            }
        }
    }
}

private func openResolvedCommentLink(_ result: ThreadInfo, peer: Peer, threadId: Int32, commentId: Int32?, context: AccountContext, origin inheritedOrigin: InAppLinkOrigin) {
    let origin = inheritedOrigin.restricting(context: context, peerId: peer.id).restricting(context: context, peerId: result.message.peerId)
    origin.perform {
        let threadMessageId = MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: threadId)
        let navigation = context.bindings.rootNavigation()
        let current = navigation.controller as? ChatController
        var commentMessageId: MessageId?
        if let commentId {
            commentMessageId = MessageId(peerId: result.message.peerId, namespace: Namespaces.Message.Cloud, id: commentId)
        }
        if let current, current.chatLocation.peerId == result.message.peerId, current.chatLocation.threadId == result.message.threadId {
            if let analyticsContext = origin.context { current.inheritAnalyticsContext(analyticsContext) }
            if let commentMessageId {
                current.chatInteraction.focusMessageId(nil, .init(messageId: commentMessageId, string: nil), .CenterEmpty)
            }
        } else {
            let mode: ReplyThreadMode
            if peer.isChannel {
                mode = .comments(origin: threadMessageId)
            } else if peer.isForum {
                mode = .topic(origin: threadMessageId)
            } else {
                mode = .replies(origin: threadMessageId)
            }
            let controller = ChatAdditionController(context: context, chatLocation: .thread(result.message), mode: .thread(mode: mode), focusTarget: .init(messageId: commentMessageId), initialAction: nil, chatLocationContextHolder: result.contextHolder)
            if let analyticsContext = origin.context { controller.inheritAnalyticsContext(analyticsContext) }
            navigation.push(controller)
        }
    }
}

private func openResolvedTopicLink(_ peer: Peer, threadId: Int32, commentId: Int32?, context: AccountContext, origin inheritedOrigin: InAppLinkOrigin) {
    let origin = inheritedOrigin.restricting(context: context, peerId: peer.id)
    origin.perform {
        var messageId: MessageId?
        if let commentId {
            messageId = MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: commentId)
        }
        let ready = ForumUI.openTopic(Int64(threadId), peerId: peer.id, context: context, messageId: messageId, animated: true, addition: true, analyticsContext: origin.context)
        _ = origin.preserving(ready |> take(1)).start()
    }
}

private func executeAttachBotLink(_ bot: Peer, botname: String, choose: [String]?, action: ChatInitialAction, messageId: MessageId?, context: AccountContext, window: Window, origin inheritedOrigin: InAppLinkOrigin, callback: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) {
    let origin = inheritedOrigin.restricting(context: context, peerId: bot.id)
    let openTarget: (Peer) -> Void = { peer in
        let target = origin.restricting(context: context, peerId: peer.id)
        target.perform {
            callback(peer.id, true, messageId?.peerId == peer.id ? messageId : nil, action)
        }
    }
    let categories = ["users", "groups", "channels", "bots"]
    if let choose, choose.count == 1, !categories.contains(choose[0]) {
        let signal = context.engine.peers.resolvePeerByName(name: choose[0], referrer: nil)
        |> filter { $0 != .progress }
        |> take(1)
        |> deliverOnMainQueue
        _ = origin.preserving(signal).start(next: { peer in
            if let peer = peer.result { openTarget(peer._asPeer()) }
        })
    } else if let choose, !choose.isEmpty {
        var settings: SelectPeerSettings = .init()
        if choose.contains("users") {
            settings.insert(.contacts)
            settings.insert(.remote)
        }
        if choose.contains("bots") { settings.insert(.bots) }
        if choose.contains("groups") { settings.insert(.groups) }
        if choose.contains("channels") { settings.insert(.channels) }
        let selection = origin.perform {
            selectModalPeers(window: window, context: context, title: L.selectPeers.titleSelectChat, limit: 1, behavior: SelectChatsBehavior(settings: settings, excludePeerIds: [], limit: 1))
        }
        _ = origin.preserving(selection |> take(1)).start(next: { peerIds in
            guard let peerId = peerIds.first else { return }
            let target = origin.restricting(context: context, peerId: peerId)
            target.perform {
                let signal = context.account.postbox.loadedPeerWithId(peerId) |> take(1) |> deliverOnMainQueue
                _ = target.preserving(signal).start(next: { peer in
                    guard peer.id == peerId else { return }
                    openTarget(peer)
                })
            }
        })
    } else {
        let navigation = context.bindings.rootNavigation()
        let initialController = navigation.controller
        let hadController = initialController != nil
        let initialChat = initialController as? ChatController
        let location = initialChat?.chatLocation
        let target = origin.restricting(context: context, peerId: location?.peerId ?? bot.id)
        let deliver: (Bool) -> Void = { [weak initialController] forceBotChat in
            if hadController {
                guard let initialController, navigation.controller === initialController else { return }
            } else {
                guard navigation.controller == nil else { return }
            }
            target.perform {
                if let chat = initialController as? ChatController, !forceBotChat {
                    guard chat.chatLocation == location else { return }
                    if let analyticsContext = target.context { chat.inheritAnalyticsContext(analyticsContext) }
                    chat.chatInteraction.invokeInitialAction(action: action)
                } else {
                    openTarget(bot)
                }
            }
        }
        target.perform {
            let signal = context.engine.messages.getAttachMenuBot(botId: bot.id) |> take(1)
            _ = target.preserving(showModalProgress(signal: signal, for: window)).start(next: { _ in
                deliver(false)
            }, error: { _ in
                deliver(bot.username != botname)
            })
        }
    }
}

private func executeWebAppLink(_ bot: Peer, appname: String, command: String?, messageId: MessageId?, context: AccountContext, window: Window, origin inheritedOrigin: InAppLinkOrigin, callback: @escaping (Peer, MessageId?, ChatInitialAction?) -> Void) {
    let botOrigin = InAppLinkOrigin(inheritedOrigin.context ?? Analytics.shared.unresolvedContext()).restricting(context: context, peerId: bot.id)
    if appname.isEmpty {
        botOrigin.perform {
            BrowserStateContext.get(context).open(tab: .mainapp(bot: .init(bot), source: .inline(startParam: command ?? "")), analyticsContext: botOrigin.context)
        }
        return
    }

    let navigation = context.bindings.rootNavigation()
    let initialChat = navigation.first { $0 is ChatController } as? ChatController
    let location = initialChat?.chatLocation
    let hadChat = initialChat != nil
    let peerId = location?.peerId ?? bot.id
    let origin = botOrigin.restricting(context: context, peerId: peerId)
    let isCurrent: () -> Bool = { [weak initialChat] in
        let current = navigation.first { $0 is ChatController } as? ChatController
        if hadChat {
            guard let initialChat, current === initialChat else { return false }
            return initialChat.chatLocation == location
        }
        return current == nil
    }
    var finished = false
    let fallback: (MessageId?) -> Void = { messageId in
        guard !finished else { return }
        finished = true
        guard isCurrent() else { return }
        origin.perform { callback(bot, messageId, nil) }
    }
    let open: (BotApp, RequestWebViewResult) -> Void = { [weak initialChat] botApp, result in
        guard !finished else { return }
        finished = true
        guard isCurrent() else { return }
        origin.perform {
            if let initialChat {
                if let analyticsContext = origin.context { initialChat.inheritAnalyticsContext(analyticsContext) }
                initialChat.chatInteraction.invokeInitialAction(action: .openWebview(botPeer: .init(bot), botApp: botApp, result: result))
            } else {
                BrowserStateContext.get(context).open(tab: .straight(bot: .init(bot), peerId: peerId, title: botApp.title, result: result), analyticsContext: origin.context)
            }
        }
    }
    let request: (BotApp, Bool) -> Void = { botApp, allowWrite in
        guard !finished, isCurrent() else { return }
        origin.perform {
            let signal = context.engine.messages.requestAppWebView(peerId: peerId, appReference: .id(id: botApp.id, accessHash: botApp.accessHash), payload: command, themeParams: generateWebAppThemeParams(theme), compact: false, fullscreen: false, allowWrite: allowWrite) |> take(1) |> deliverOnMainQueue
            _ = origin.preserving(showModalProgress(signal: signal, for: window)).start(next: { result in
                open(botApp, result)
            }, error: { _ in
                fallback(messageId)
            })
        }
    }
    origin.perform {
        let signal = context.engine.messages.getBotApp(botId: bot.id, shortName: appname) |> take(1) |> deliverOnMainQueue
        _ = origin.preserving(showModalProgress(signal: signal, for: window)).start(next: { botApp in
            guard !finished, isCurrent() else { return }
            if !botApp.flags.contains(.notActivated) {
                request(botApp, false)
                return
            }
            let decision = InAppLinkDecision(origin: origin)
            var options: [ModalAlertData.Option] = []
            if botApp.flags.contains(.requiresWriteAccess) {
                options.append(.init(string: L.bot.allowSendMessages(bot.displayTitle), isSelected: true, mandatory: true))
            }
            let data = ModalAlertData(title: nil, info: L.webApp.firstOpenTerms(L.botInfo.launchInfoPrivacyUrl), description: nil, ok: L.bot.launchApp, options: options, mode: .confirm(text: L.modal.cancel, isThird: false), header: WebAppTermsHeaderLoomLibrary.header(context: context, peer: .init(bot), onInfo: {
                decision.resolve {
                    guard !finished, isCurrent() else { return }
                    fallback(nil)
                    closeAllModals(window: window)
                }
            }))
            showModalAlert(for: window, data: data, completion: { result in
                decision.resolve {
                    guard !finished, isCurrent() else { return }
                    FastSettings.markWebAppAsConfirmed(bot.id)
                    request(botApp, result.selected[0] ?? false)
                }
            }, cancel: {
                decision.resolve { finished = true }
            }, onDeinit: {
                decision.dismissed()
            })
        }, error: { _ in
            fallback(messageId)
        })
    }
}

private final class InAppLinkDecision {
    private var origin: InAppLinkOrigin?
    private var resolved = false
    private var dismissalScheduled = false

    init(origin: InAppLinkOrigin) {
        self.origin = origin
    }

    func resolve(_ action: () -> Void) {
        guard !resolved, let origin else { return }
        resolved = true
        defer { self.origin = nil }
        origin.perform(action)
    }

    func dismissed() {
        guard !dismissalScheduled else { return }
        dismissalScheduled = true
        DispatchQueue.main.async {
            self.resolved = true
            self.origin = nil
        }
    }
}

private func confirmExternalLink(window: Window, information: String, origin: InAppLinkOrigin, useLoomCaption: Bool, success: @escaping () -> Void, cancel: @escaping () -> Void) {
    let decision = InAppLinkDecision(origin: origin)
    let complete: (Bool) -> Void = { confirmed in
        decision.resolve {
            guard confirmed else {
                cancel()
                return
            }
            guard LockdownMode.effectiveRule(for: .links) != .never else {
                showModalText(for: window, text: L.lockdown.blockedLinks)
                cancel()
                return
            }
            success()
        }
    }
    origin.perform {
        if LockdownMode.effectiveRule(for: .links) != .allow {
            confirmLockdownCategory(for: window, category: .links, title: L.inAppLinks.confirmOpenExternalHeader, information: information, action: L.inAppLinks.confirmOpenExternalOK, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: useLoomCaption, completion: complete)
            return
        }
        verifyAlert_button(for: window, header: L.inAppLinks.confirmOpenExternalHeader, information: information, ok: L.inAppLinks.confirmOpenExternalOK, successHandler: { _ in
            complete(true)
        }, cancelHandler: {
            complete(false)
        }, onDeinit: {
            decision.dismissed()
        })
    }
}

private func executeInviteLink(hash: String, context: AccountContext, window: Window, origin inheritedOrigin: InAppLinkOrigin, interaction: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) {
    let origin = InAppLinkOrigin(inheritedOrigin.context ?? Analytics.shared.unresolvedContext()).restricting(context: context, peerId: context.peerId)
    let openPeer: (Peer, ChatInitialAction?) -> Void = { peer, action in
        let destination = origin.restricting(context: context, peerId: peer.id)
        destination.perform {
            if peer.isForum {
                ForumUI.open(peer.id, addition: true, context: context, analyticsContext: destination.context)
            } else {
                interaction(peer.id, true, nil, action)
            }
        }
    }
    origin.perform {
        let signal = context.engine.peers.joinLinkInformation(hash) |> take(1) |> deliverOnMainQueue
        _ = origin.preserving(showModalProgress(signal: signal, for: window)).start(next: { result in
            switch result {
            case let .alreadyJoined(peer):
                openPeer(peer._asPeer(), nil)
            case let .invite(state):
                if state.flags.canRefulfillSubscription {
                    let signal = context.engine.peers.joinChatInteractively(with: hash) |> take(1) |> deliverOnMainQueue
                    _ = origin.preserving(showModalProgress(signal: signal, for: window)).start(next: { outcome in
                        switch outcome {
                        case let .joined(peer):
                            if let peer { openPeer(peer._asPeer(), nil) }
                        case let .webView(webView):
                            openJoinChatBotWebView(context: context, botId: webView.botPeer.id, url: webView.url, queryId: webView.queryId, joinedPeerId: webView.peerId, analyticsContext: origin.context)
                        }
                    }, error: { error in
                        switch error {
                        case .tooMuchJoined:
                            FeatureNavigationAppActions.showInactiveChannelsObserved(context, .join, analyticsContext: origin.context ?? Analytics.shared.unresolvedContext())
                        case .requestSent:
                            showModalText(for: window, text: L.requestJoin.sent)
                        case .tooMuchUsers:
                            showModalText(for: window, text: L.group.usersTooMuchError)
                        case .flood:
                            showModalText(for: window, text: L.joinLink.floodError)
                        case .generic:
                            showModalText(for: window, text: L.unscoped.unknownError)
                        }
                    })
                } else if state.subscriptionPricing != nil {
                    let paid = Atomic(value: false)
                    if let controller = Star_PurschaseInApp(context: context, invoice: nil, source: .starsChatSubscription(hash: hash), type: .subscription(state), analyticsContext: origin.context, completion: { status in
                        origin.perform {
                            guard case let .paid(_, peerId) = status, !paid.swap(true) else { return }
                            guard let peerId else { return }
                            let destination = origin.restricting(context: context, peerId: peerId)
                            delay(1.0, closure: {
                                destination.perform { interaction(peerId, true, nil, nil) }
                            })
                        }
                    }) {
                        showModal(with: controller, for: window)
                    }
                } else if state.flags.requestNeeded {
                    if let controller = RequestJoinChatModalController(context: context, joinhash: hash, invite: state, analyticsContext: origin.context, interaction: { peer in
                        openPeer(peer, nil)
                    }) {
                        showModal(with: controller, for: window)
                    }
                } else {
                    if let controller = JoinLinkPreviewModalController(context, hash: hash, join: result, analyticsContext: origin.context, interaction: { peer in
                        openPeer(peer, nil)
                    }) {
                        showModal(with: controller, for: window)
                    }
                }
            case let .peek(peer, peek):
                openPeer(peer._asPeer(), .closeAfter(peek))
            case .invalidHash:
                showModalText(for: window, text: L.link.expired)
            }
        }, error: { error in
            switch error {
            case .generic:
                showModalText(for: window, text: L.unscoped.unknownError)
            case .flood:
                showModalText(for: window, text: L.joinLink.floodError)
            }
        })
    }
}

private func analyticsLinkContext(_ inapp: inAppLink, inherited: AnalyticsContext?) -> AnalyticsContext {
    let origin = inherited ?? Analytics.shared.unresolvedContext()
    func validated(_ context: AccountContext, peerId: PeerId? = nil) -> AnalyticsContext {
        return Analytics.shared.captureContext(engine: context.engine, peerId: peerId ?? context.peerId, inherited: origin)
    }
    switch inapp {
    case let .peerInfo(_, peerId, _, _, _, _):
        return origin.restricting(peerId: peerId)
    case let .stickerPack(_, _, context, peerId):
        return validated(context, peerId: peerId)
    case let .joinGroupCall(_, context, peerId, _):
        return validated(context, peerId: peerId)
    case let .story(_, _, _, messageId, context):
        return validated(context, peerId: messageId?.peerId)
    case let .tonsite(_, context),
         let .followResolvedName(_, _, _, _, context, _, _),
         let .noPaidMessagesToken(_, _, _, context, _),
         let .contactToken(_, _, _, context, _),
         let .comments(_, _, context, _, _),
         let .topic(_, _, context, _, _),
         let .inviteBotToGroup(_, _, context, _, _, _, _),
         let .botInvite(_, _, context, _),
         let .shareUrl(_, context, _, _),
         let .joinchat(_, _, context, _),
         let .confirmPhone(_, context, _, _),
         let .socks(_, _, context, _),
         let .requestSecureId(_, context, _),
         let .unsupportedScheme(_, context, _),
         let .applyLocalization(_, context, _),
         let .wallpaper(_, context, _),
         let .theme(_, context, _),
         let .tonTransfer(_, context, _),
         let .sendGrams(_, context, _),
         let .settings(_, context, _),
         let .invoice(_, context, _),
         let .premiumOffer(_, _, context),
         let .restorePurchase(_, context),
         let .dictator(_, context),
         let .urlAuth(_, context),
         let .folder(_, _, context),
         let .boost(_, _, context),
         let .gift(_, _, context),
         let .businessLink(_, _, context),
         let .starsTopup(_, _, _, context),
         let .multigift(_, context),
         let .nft(_, _, context),
         let .joinCall(_, _, context),
         let .starsInfo(_, context, _),
         let .auction(_, _, context),
         let .oauth(_, _, context),
         let .createBot(_, context, _, _, _),
         let .addStyle(_, _, context):
        return validated(context)
    case .external, .botCommand, .callback, .code, .hashtag, .logout, .nothing, .instantView, .loginCode:
        return origin
    }
}

private func executeInvoiceLink(slug: String, context: AccountContext, window: Window, origin inheritedOrigin: InAppLinkOrigin) {
    let origin = InAppLinkOrigin(inheritedOrigin.context ?? Analytics.shared.unresolvedContext()).restricting(context: context, peerId: context.peerId)
    origin.perform {
        let signal = showModalProgress(signal: context.engine.payments.fetchBotPaymentInvoice(source: .slug(slug)) |> take(1) |> deliverOnMainQueue, for: window)
        _ = origin.preserving(signal).start(next: { invoice in
            if invoice.currency == XTR {
                if let controller = Star_PurschaseInApp(context: context, invoice: invoice, source: .slug(slug), type: invoice.subscriptionPeriod != nil ? .botSubscription(invoice) : .bot, analyticsContext: origin.context) {
                    showModal(with: controller, for: window)
                }
            } else {
                if let checkout = PaymentsCheckoutController(context: context, source: .slug(slug), invoice: invoice, analyticsContext: origin.context ?? Analytics.shared.unresolvedContext()) {
                    showModal(with: checkout, for: window)
                }
            }
        }, error: { error in
            let text: String
            switch error {
            case .alreadyActive:
                text = L.payments.invoiceAlreadyActive
            case .generic:
                text = L.payments.invoiceNotExists
            case .noPaymentNeeded, .starGiftResellTooEarly:
                text = L.unscoped.unknownError
            case .disallowedStarGift:
                text = L.gift.sendDisallowError
            case .starGiftUserLimit:
                text = L.gift.optionsGiftBuyLimitReached
            }
            showModalText(for: window, text: text)
        })
    }
}


private func notificationCategoryFocus(_ section: InAppSettingsSection.NotificationsSubSection.ChatNotificationSubSection) -> String {
    switch section {
    case .edit:
        return ""
    case .show:
        return "enabled"
    case .preview:
        return "previews"
    case .sound:
        return "sound"
    case .add_exception:
        return "addException"
    case .delete_exceptions:
        return "deleteAll"
    }
}

func executeTrackedFeedMessageLink(_ value: Any, report: @escaping (EngineFeedAction) -> Void) {
    guard let link = value as? inAppLink else { return }
    switch link {
    case .requestSecureId, .instantView:
        execute(inapp: link)
    default:
        guard analyticsLinkKind(link) != nil else {
            execute(inapp: link)
            return
        }
        let kind: EngineFeedLinkKind = if case .external = link { .external } else { .inApp }
        execute(inapp: link, afterComplete: EngineFeedAction.openLink(kind).reportOnSuccess(report))
    }
}

func execute(inapp:inAppLink, window: Window? = nil, isExternal: Bool = false, afterComplete: @escaping(Bool)->Void = { _ in }) {
    execute(inapp: inapp, window: window, isExternal: isExternal, afterComplete: afterComplete, analyticsContext: nil)
}

func execute(inapp:inAppLink, window: Window? = nil, isExternal: Bool = false, afterComplete: @escaping(Bool)->Void = { _ in }, analyticsContext: AnalyticsContext?) {
    let linksRule = LockdownMode.effectiveRule(for: .links)
    if linksRule != .allow {
        switch inapp {
        case .external, .nothing, .botCommand, .hashtag, .code, .logout, .tonsite:
            break
        case let .urlAuth(link, _):
            execute(inapp: .external(link: link, true), window: window, isExternal: isExternal, afterComplete: afterComplete, analyticsContext: analyticsContext)
            return
        default:
            let link = inapp.link
            if URLComponents(string: link)?.scheme != nil || link.lowercased().hasPrefix("t.me/") || link.hasPrefix("@") {
                confirmLockdownCategory(for: window ?? mainWindow, category: .links, title: L.inApp.linksOpenLinkTitle, information: link, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: isExternal) { confirmed in
                    if confirmed {
                        executeConfirmedLink(inapp, window: window, isExternal: isExternal, afterComplete: afterComplete, analyticsContext: analyticsContext)
                    } else {
                        afterComplete(false)
                    }
                }
                return
            }
        }
    }
    executeConfirmedLink(inapp, window: window, isExternal: isExternal, afterComplete: afterComplete, analyticsContext: analyticsContext)
}

private func executeConfirmedLink(_ inapp: inAppLink, window: Window?, isExternal: Bool, afterComplete: @escaping (Bool) -> Void, analyticsContext: AnalyticsContext?) {
    let analyticsContext: AnalyticsContext? = analyticsLinkContext(inapp, inherited: analyticsContext)
    let presentation = analyticsContext?.beginPresentation()
    defer { presentation?.end() }

    let getWindow:(AccountContext)->Window = { context in
        return window ?? context.window
    }
    
    if let linkKind = analyticsLinkKind(inapp) {
        Analytics.shared.send(AnalyticsEvents.linkOpen(linkKind: linkKind), scope: analyticsContext?.scope)
    }

    switch inapp {
    case let .external(link, needConfirm):
        if LockdownMode.effectiveRule(for: .links) == .never {
            showModalText(for: window ?? mainWindow, text: L.lockdown.blockedLinks)
            afterComplete(false)
            return
        }
        let origin = InAppLinkOrigin(analyticsContext)
        
        if link.isEmpty {
            return
        }
        var url:String = link.trimmed

        var reversedUrl = String(url.reversed())
        while reversedUrl.components(separatedBy: "#").count > 2 {
            if let index = reversedUrl.range(of: "#") {
                reversedUrl.replaceSubrange(index, with: "32%")
            }
        }
        url = String(reversedUrl.reversed())
        if isValidEmail(url) {
            if !url.hasPrefix("mailto:") {
                url = "mailto:" + url
            }
        } else if !url.hasPrefix("http") && !url.hasPrefix("ftp") {
            if let range = url.range(of: "://") {
                if url.length > 10, range.lowerBound > url.index(url.startIndex, offsetBy: 10) {
                    url = "http://" + url
                }
            } else if !url.hasPrefix("mailto:") {
                url = "http://" + url
            }
        }
        
        let urlValue = url


        let escaped = escape(with:url)
        if let urlQueryAllowed = Optional(escaped) {
            if let url = URL(string: urlQueryAllowed) ?? URL(string: urlValue) {
                let lockdown = LockdownMode.effectiveRule(for: .links) == .ask
                var needConfirm = needConfirm || lockdown || url.host != URL(string: urlValue)?.host

                var idnWarning: String? = nil
                if let host = url.host {
                    let (isHomograph, asciiHost) = detectIDNHomograph(host)
                    if isHomograph {
                        needConfirm = true
                        if let asciiHost = asciiHost, asciiHost != host {
                            idnWarning = L.inAppLinks.idnWarning(host, asciiHost)
                        }
                    }
                }

                if needConfirm {
                    let allowed = appDelegate?.allowedDomains ?? []
                    if let url = URL(string: urlValue) {
                        if !lockdown, let host = url.host, allowed.contains(host) {
                            needConfirm = false
                            idnWarning = nil
                        }
                    }
                }

                if !lockdown, let withToken = appDelegate?.tryApplyAutologinToken(url.absoluteString), let url = URL(string: withToken) {
                    afterComplete(NSWorkspace.shared.open(url))
                    return
                }

                let removePecentEncoding = url.host == URL(string: urlValue)?.host
                let success:()->Void = {
                    guard LockdownMode.effectiveRule(for: .links) != .never else {
                        showModalText(for: window ?? mainWindow, text: L.lockdown.blockedLinks)
                        afterComplete(false)
                        return
                    }
                    let delivery = analyticsContext?.beginPresentation()
                    defer { delivery?.end() }

                    var path = url.absoluteString
                    let supportSchemes:[String] = ["itunes.apple.com"]
                    for scheme in supportSchemes {
                        var url:URL? = nil
                        if path.contains(scheme) {
                            switch scheme {
                            case supportSchemes[0]: // itunes
                               path = "itms://" + path.nsstring.substring(from: path.nsstring.range(of: scheme).location)
                               url = URL(string: path)
                            default:
                                continue
                            }
                        }
                        if let url = url {
                            afterComplete(NSWorkspace.shared.open(url))
                            return
                        }
                    }
                    afterComplete(NSWorkspace.shared.open(url))
                }
                if needConfirm {
                    let displayUrl = removePecentEncoding ? (url.absoluteString.removingPercentEncoding ?? url.absoluteString) : escaped
                    var information = L.inAppLinks.confirmOpenExternalNew(displayUrl)
                    if let idnWarning = idnWarning {
                        information += "\n\n" + idnWarning
                    }
                    if lockdown, let host = url.host {
                        information = L.inAppLinks.destination(host) + information
                    }
                    confirmExternalLink(window: window ?? mainWindow, information: information, origin: origin, useLoomCaption: isExternal, success: success, cancel: { afterComplete(false) })
                } else {
                    success()
                }
            }

        }
    case let .peerInfo(_, peerId, action, openChat, postId, callback):
        let messageId:MessageId?
        if let postId = postId {
            messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: MessageId.Id(postId))
        } else {
            messageId = nil
        }
        callback(peerId, openChat, messageId, action)
        afterComplete(true)
    case let .comments(_, username, context, threadId, commentId):
        
        let origin = InAppLinkOrigin(analyticsContext).restricting(context: context, peerId: context.peerId)

        enum Error {
            case doesntExists
            case privateAccess
            case generic
        }
        
        var peerSignal: Signal<Peer, Error> = .fail(.doesntExists)
        if username.hasPrefix(privateTelegramPeerPrefix), let range = username.range(of: privateTelegramPeerPrefix) {
            if let channelId = Int64(username[range.upperBound...]), let id = PeerId._optionalInternalFromInt64Value(channelId) {
                let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: id)
                peerSignal = context.account.postbox.transaction { transaction -> Peer? in
                    return transaction.getPeer(peerId)
                } |> mapToSignalPromotingError { peer in
                    if let peer = peer {
                        return .single(peer)
                    } else {
                        return context.engine.peers.findChannelById(channelId: peerId.id._internalGetInt64Value())
                            |> mapToSignalPromotingError { value in
                                if let value = value {
                                    return .single(value._asPeer())
                                } else {
                                    return .fail(.privateAccess)
                                }
                            }
                        
                    }
                }
            }
        } else {
            peerSignal = context.engine.peers.resolvePeerByName(name: username, referrer: nil) |> filter { $0 != .progress } |> mapToSignalPromotingError { result -> Signal<Peer, Error> in
                if let result = result.result {
                    return .single(result._asPeer())
                } else {
                    return .fail(.doesntExists)
                }
            } |> mapError { _ in
                return .doesntExists
            }
        }
        
        let signal:Signal<(ThreadInfo, Peer), Error> = origin.preserving(peerSignal |> take(1)) |> mapToSignal { peer in
            let messageId: MessageId = MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: threadId)
            return fetchAndPreloadReplyThreadInfo(context: context, subject: peer.isChannel ? .channelPost(messageId) : .groupMessage(messageId))
                |> map {
                    return ($0, peer)
                } |> mapError { error in
                    switch error {
                    case .generic:
                        return .generic
                    }
            }
        } |> deliverOnMainQueue

        
        _ = origin.preserving(showModalProgress(signal: signal |> take(1), for: getWindow(context))).start(next: { values in
            let (result, peer) = values
            openResolvedCommentLink(result, peer: peer, threadId: threadId, commentId: commentId, context: context, origin: origin)
        }, error: { error in
            switch error {
            case .doesntExists:
                showModalText(for: getWindow(context), text: L.alert.userDoesntExists)
            case .privateAccess:
                showModalText(for: getWindow(context), text: L.alert.privateChannelAccessError)
            case .generic:
                break
            }
        })
        
        afterComplete(true)
    case let .topic(_, username, context, threadId, commentId):
        
        let origin = InAppLinkOrigin(analyticsContext).restricting(context: context, peerId: context.peerId)

        enum Error {
            case doesntExists
            case privateAccess
            case generic
        }
        
        var peerSignal: Signal<Peer, Error> = .fail(.doesntExists)
        if username.hasPrefix(privateTelegramPeerPrefix), let range = username.range(of: privateTelegramPeerPrefix) {
            if let channelId = Int64(username[range.upperBound...]), let id = PeerId._optionalInternalFromInt64Value(channelId) {
                let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: id)
                peerSignal = context.account.postbox.transaction { transaction -> Peer? in
                    return transaction.getPeer(peerId)
                } |> mapToSignalPromotingError { peer in
                    if let peer = peer {
                        return .single(peer)
                    } else {
                        return context.engine.peers.findChannelById(channelId: peerId.id._internalGetInt64Value())
                            |> mapToSignalPromotingError { value in
                                if let value = value {
                                    return .single(value._asPeer())
                                } else {
                                    return .fail(.privateAccess)
                                }
                            }
                        
                    }
                }
            }
        } else {
            peerSignal = context.engine.peers.resolvePeerByName(name: username, referrer: nil) |> filter { $0 != .progress} |> mapToSignalPromotingError { result -> Signal<Peer, Error> in
                if let result = result.result {
                    return .single(result._asPeer())
                } else {
                    return .fail(.doesntExists)
                }
            } |> mapError { _ in
                return .doesntExists
            }
        }
        _ = origin.preserving(peerSignal |> take(1) |> deliverOnMainQueue).start(next: { peer in
            openResolvedTopicLink(peer, threadId: threadId, commentId: commentId, context: context, origin: origin)
        }, error: { error in
            switch error {
            case .doesntExists:
                showModalText(for: getWindow(context), text: L.alert.userDoesntExists)
            case .privateAccess:
                showModalText(for: getWindow(context), text: L.alert.privateChannelAccessError)
            case .generic:
                break
            }
        })

        afterComplete(true)
    case let .followResolvedName(_, username, postId, forceProfile, context, action, callback):
        
        let origin = InAppLinkOrigin(analyticsContext).restricting(context: context, peerId: context.peerId)
        let invokeCallback:(Peer, MessageId?, ChatInitialAction?) -> Void = { peer, messageId, action in
            openResolvedLinkPeer(peer, messageId: messageId, action: action, forceProfile: forceProfile, context: context, window: getWindow(context), origin: origin, callback: callback)
        }

        if username.hasPrefix(privateTelegramPeerPrefix), let range = username.range(of: privateTelegramPeerPrefix) {
            if let channelId = Int64(username[range.upperBound...]), let id = PeerId._optionalInternalFromInt64Value(channelId) {
                let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: id)
                
                let peerSignal: Signal<Peer?, NoError> = context.account.postbox.transaction { transaction -> Peer? in
                    return transaction.getPeer(peerId)
                    } |> mapToSignal { peer in
                        if let peer = peer {
                            return .single(peer)
                        } else {
                            return context.engine.peers.findChannelById(channelId: peerId.id._internalGetInt64Value()) |> map { $0?._asPeer() }
                        }
                }
                
                _ = origin.preserving(showModalProgress(signal: peerSignal |> take(1) |> deliverOnMainQueue, for: getWindow(context))).start(next: { peer in
                    if let peer = peer {
                        let messageId:MessageId?
                        if let postId = postId {
                            messageId = MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: postId)
                        } else {
                            messageId = nil
                        }
                        if let peer = peer as? TelegramChannel {
                            if peer.participationStatus == .kicked {
                                showModalText(for: getWindow(context), text: L.alert.privateChannelAccessError)
                                return
                            }
                        }
                        invokeCallback(peer, messageId, action)
                    } else {
                        showModalText(for: getWindow(context), text: L.alert.privateChannelAccessError)
                    }
                })
            } else {
                showModalText(for: getWindow(context), text: L.alert.privateChannelAccessError)
            }
        } else {
            let phone = username.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
            let signal: Signal<EnginePeer?, NoError>
            if phone == username {
                signal = context.engine.peers.resolvePeerByPhone(phone: phone)
            } else {
                let referrer: String?
                if let action {
                    switch action {
                    case let .start(parameter, _):
                        let prefix = context.appConfiguration.getStringValue("starref_start_param_prefixes", orElse: "_tgref_")
                        if parameter.hasPrefix(prefix) {
                            referrer = String(parameter.suffix(parameter.length - prefix.length))
                        } else {
                            referrer = nil
                        }
                    default:
                        referrer = nil
                    }
                } else {
                    referrer = nil
                }
                signal = context.engine.peers.resolvePeerByName(name: username, referrer: referrer) |> filter { $0 != .progress } |> map { $0.result }
            }
                
            let _ = origin.preserving(showModalProgress(signal: signal |> take(1) |> mapToSignal { result -> Signal<Peer?, NoError> in
                return .single(result?._asPeer())
            } |> deliverOnMainQueue, for: getWindow(context))).start(next: { peer in
                if let peer = peer {
                    let messageId:MessageId?
                    if let postId = postId {
                        messageId = MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: postId)
                    } else {
                        messageId = nil
                    }
                    
                    if peer.isBot {
                        if let action = action {
                            switch action {
                            case let .attachBot(botname, _, choose):
                                executeAttachBotLink(peer, botname: botname, choose: choose, action: action, messageId: messageId, context: context, window: getWindow(context), origin: origin, callback: callback)

                            case let .makeWebview(appname, command):
                                executeWebAppLink(peer, appname: appname, command: command, messageId: messageId, context: context, window: getWindow(context), origin: origin, callback: invokeCallback)

                            default:
                                invokeCallback(peer, messageId, action)
                            }
                        } else {
                            invokeCallback(peer, messageId, action)
                        }
                    } else {
                        invokeCallback(peer, messageId, action)
                    }
                } else {
                    alert(for: getWindow(context), info: L.alert.userDoesntExists)
                    //showModalText(for: context.window, text: strings().alertUserDoesntExists)
                }
                    
            })
        }
        afterComplete(true)
    case let .contactToken(_, token, freeToken, context, callback):
        let window = getWindow(context)
        let signal = context.engine.peers.importContactToken(token: token) |> deliverOnMainQueue
        let _ = showModalProgress(signal: signal, for: window).start(next: { peer in
            guard let peer else {
                alert(for: window, info: L.alert.userDoesntExists)
                return
            }
            if let freeToken {
                openNoPaidMessagesPeer(peer, token: freeToken, context: context, window: window, callback: callback)
            } else {
                callback(peer.id, true, nil, nil)
            }
        })
        afterComplete(true)
    case let .noPaidMessagesToken(_, username, token, context, callback):
        let window = getWindow(context)
        let phone = username.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
        let signal: Signal<EnginePeer?, NoError>
        if phone == username {
            signal = context.engine.peers.resolvePeerByPhone(phone: phone)
        } else {
            signal = context.engine.peers.resolvePeerByName(name: username, referrer: nil) |> filter { $0 != .progress } |> map { $0.result }
        }
        let _ = showModalProgress(signal: signal |> deliverOnMainQueue, for: window).start(next: { peer in
            guard let peer else {
                alert(for: window, info: L.alert.userDoesntExists)
                return
            }
            openNoPaidMessagesPeer(peer, token: token, context: context, window: window, callback: callback)
        })
        afterComplete(true)
    case let .botInvite(_, username, context, callback):
        let window = getWindow(context)
        let signal = context.engine.peers.resolvePeerByName(name: username, referrer: nil, ageLimit: 0)
        |> filter { $0 != .progress }
        |> map { $0.result?._asPeer() }
        |> take(1)
        _ = showModalProgress(signal: signal, for: window).start(next: { peer in
            guard let bot = peer as? TelegramUser, bot.botInfo != nil, !bot.isDeleted else {
                alert(for: window, info: L.inAppLinks.botNotFound)
                afterComplete(false)
                return
            }
            if canInviteUsersToBot(bot) {
                presentBotInvitePicker(context: context, window: window, bot: bot)
            } else if isExternal {
                confirmLockdownChat(context: context, peerId: bot.id) {
                    context.bindings.rootNavigation().push(PeerInfoController(context: context, peer: bot))
                }
            } else {
                callback(bot.id, false, nil, nil)
            }
            afterComplete(true)
        })
    case let .inviteBotToGroup(_, username, context, action, rights, isChannel, callback):
        let _ = showModalProgress(signal: context.engine.peers.resolvePeerByName(name: username, referrer: nil) |> filter { $0.result != nil } |> map { $0.result! } |> deliverOnMainQueue, for: getWindow(context)).start(next: { botPeerId in
            
            
            var payload: String = ""
            if let action = action {
                switch action {
                case let .start(data, _):
                    payload = data
                default:
                    break
                }
            }
            let title: String
            if isChannel {
                title = L.selectPeers.titleSelectChannel
            } else if payload.isEmpty {
                title = L.selectPeers.titleSelectGroupOrChannel
            } else {
                title = L.selectPeers.titleSelectGroup
            }
            
            let result = selectModalPeers(window: getWindow(context), context: context, title: title, behavior: SelectChatsBehavior(settings: isChannel ? [.channels, .checkInvite] : payload.isEmpty ? [.groups, .channels, .checkInvite] : [.groups, .checkInvite], limit: 1), confirmation: { peerIds -> Signal<Bool, NoError> in
                return .single(true)
            })
            |> filter { $0.first != nil }
            |> map { $0.first! }
            |> mapToSignal { sourceId in
                return combineLatest( context.account.postbox.loadedPeerWithId(botPeerId._asPeer().id), context.account.postbox.loadedPeerWithId(sourceId)) |> map {
                    (dest: $0, source: $1)
                }
            } |> deliverOnMainQueue
            
                        
            _ = result.start(next: { values in
                     
                
                let add:(PeerId, Bool)->Void = { peerId, added in
                    if payload.isEmpty || values.source.isChannel {
                        if added {
                            callback(peerId, true, nil, nil)
                        } else {
                            addBotAsMember(context: context, peer: values.dest, to: values.source, completion: { peerId in
                                callback(peerId, true, nil, nil)
                            }, error: { error in
                                alert(for: getWindow(context), info: error)
                            })
                        }
                    } else {
                        let signal = showModalProgress(signal: context.engine.messages.requestStartBotInGroup(botPeerId: botPeerId._asPeer().id, groupPeerId: peerId, payload: payload), for: context.window)
                            
                        _ = signal.start(next: { result in
                            switch result {
                            case let .channelParticipant(participant):
                                context.peerChannelMemberCategoriesContextsManager.externallyAdded(peerId: peerId, participant: participant)
                            case .none:
                                break
                            }
                            callback(peerId, true, nil, nil)
                        }, error: { error in
                            alert(for: getWindow(context), info: L.unscoped.unknownError)
                        })
                    }
                    
                }
                
                let addAdmin:()->Void = {
                    if let modal = ChannelBotAdminController(context: context, peer: values.source, admin: values.dest, rights: rights, callback: { peerId in
                        add(peerId, true)
                    }) {
                        showModal(with: modal, for: getWindow(context))
                    }
                }
                let addSimple:()->Void = {
                    verifyAlert_button(for: getWindow(context), information: L.confirm.addBotToGroup(values.source.displayTitle), successHandler: { _ in
                        add(values.source.id, false)
                    })
                }
                if let peer = values.source as? TelegramChannel {
                    if peer.groupAccess.isCreator {
                        addAdmin()
                    } else if let adminRights = peer.adminRights, adminRights.rights.contains(.canAddAdmins) {
                        addAdmin()
                    } else {
                        addSimple()
                    }
                } else if let peer = values.source as? TelegramGroup {
                    switch peer.role {
                    case .creator:
                        addAdmin()
                    default:
                        addSimple()
                    }
                }
            })
            
        })
        afterComplete(true)
    case let .botCommand(command, interaction):
        interaction(command)
        afterComplete(true)
    case let .hashtag(hashtag, interaction):
        interaction(hashtag)
        afterComplete(true)
    case let .joinchat(_, hash, context, interaction):
        executeInviteLink(hash: hash, context: context, window: getWindow(context), origin: InAppLinkOrigin(analyticsContext), interaction: interaction)
        afterComplete(true)
    case let .callback(param, interaction):
        interaction(param)
        afterComplete(true)
    case let .code(param, interaction):
        interaction(param)
        afterComplete(true)
    case let .logout(interaction):
        interaction()
        afterComplete(true)
    case let .shareUrl(_, context, url, text):
        if !url.hasPrefix("@") {
            if let modal = ShareModalController(ShareLinkObject(context, link: url, text: text)) {
                showModal(with: modal, for: getWindow(context))
            }
        }
        afterComplete(true)
    case let .wallpaper(_, context, preview):
        switch preview {
        case let .gradient(id, colors, settings):
            let wallpaper: TelegramWallpaper = .gradient(.init(id: id, colors: colors.map { $0.argb }, settings: settings))
            if let modal = WallpaperPreviewController(context, wallpaper: Wallpaper(wallpaper), source: .link(wallpaper)) {
                showModal(with: modal, for: context.window)
            }
        case let .color(color):
            let wallpaper: TelegramWallpaper = .color(color.argb)
            if let modal = WallpaperPreviewController(context, wallpaper: Wallpaper(wallpaper), source: .link(wallpaper)) {
                showModal(with: modal, for: context.window)
            }
        case let .slug(slug, settings):
            _ = showModalProgress(signal: getWallpaper(network: context.account.network, slug: slug) |> deliverOnMainQueue, for: context.window).start(next: { wallpaper in
                if let modal = WallpaperPreviewController(context, wallpaper: Wallpaper(wallpaper).withUpdatedSettings(settings), source: .link(wallpaper)) {
                    showModal(with: modal, for: context.window)
                }
            }, error: { error in
                switch error {
                case .generic:
                    showModalText(for: getWindow(context), text: L.wallpaperPreview.doesntExists)
                }
            })
        }
        afterComplete(true)
    case let .stickerPack(_, reference, context, peerId):
        if let preview = StickerPackPreviewModalController(context, peerId: peerId, references: [reference]) {
            showModal(with: preview, for: getWindow(context))
        }
        afterComplete(true)
    case let .confirmPhone(_, context, phone, hash):
        _ = showModalProgress(signal: context.engine.auth.requestCancelAccountResetData(hash: hash) |> deliverOnMainQueue, for: context.window).start(next: { data in
            LoomScreens.open("settings.cancelreset", context: context, state: CancelResetAccountLoom.state(phone: phone), native: ["phone": phone, "data": data], presentation: .modal)
        }, error: { error in
            switch error {
            case .limitExceeded:
                alert(for: getWindow(context), info: L.login.floodWait)
            case .generic:
                alert(for: getWindow(context), info: L.unscoped.unknownError)
            }
        })
        afterComplete(true)
    case let .socks(_, settings, _, applyProxy):
        applyProxy(settings)
        afterComplete(true)

    case .nothing:
        afterComplete(true)
    case let .requestSecureId(_, context, value):
        if value.nonce.isEmpty {
            alert(for: getWindow(context), info: value.isModern ? "nonce is empty" : "payload is empty")
            return
        }
        _ = showModalProgress(signal: (requestSecureIdForm(accountPeerId: context.peerId, postbox: context.account.postbox, network: context.account.network, peerId: value.peerId, scope: value.scope, publicKey: value.publicKey) |> mapToSignal { form in
            return context.account.postbox.loadedPeerWithId(context.peerId) |> castError(RequestSecureIdFormError.self) |> map { peer in
                return (form, peer)
            }
        } |> deliverOnMainQueue), for: getWindow(context)).start(next: { form, peer in
            if let passport = PassportWindowController(context: context, peer: peer, request: value, form: form) {
                passport.show()
            }
        }, error: { error in
            switch error {
            case .serverError(let text):
                alert(for: getWindow(context), info: text)
            case .generic:
                alert(for: getWindow(context), info: L.error.anError)
            case .versionOutdated:
                updateAppAsYouWish(text: L.secureId.appVersionOutdated, updateApp: true)
            }
        })
        afterComplete(true)
    case let .applyLocalization(_, context, value):
        _ = showModalProgress(signal: context.engine.localization.requestLocalizationPreview(identifier: value) |> deliverOnMainQueue, for: getWindow(context)).start(next: { info in
            if appAppearance.language.primaryLanguage.languageCode == info.languageCode {
                alert(for: getWindow(context), info: L.applyLanguage.changeLanguageAlreadyActive(info.title))
            } else if info.totalStringCount == 0 {
                verifyAlert_button(for: getWindow(context), header: L.applyLanguage.unsufficientDataTitle, information: L.applyLanguage.unsufficientDataText(info.title), cancel: "", option: L.applyLanguage.unsufficientDataOpenPlatform, successHandler: { result in
                    switch result {
                    case .basic:
                        break
                    case .thrid:
                        execute(inapp: inAppLink.external(link: info.platformUrl, false))
                    }
                })
            } else {
                if let controller = LoomScreens.modal("settings.languagepreview", context: context, state: LocalizationPreviewLoomLibrary.state(info: info), native: ["info": info]) {
                    showModal(with: controller, for: getWindow(context))
                }
            }
           
        }, error: { error in
            switch error {
            case .generic:
                alert(for: getWindow(context), info: L.localization.previewErrorGeneric)
            }
        })
        afterComplete(true)
    case let .theme(_, context, name):
        _ = showModalProgress(signal: getTheme(account: context.account, slug: name), for: getWindow(context)).start(next: { value in
            if value.file == nil && value.settings == nil {
                showEditThemeModalController(context: context, theme: value)
            } else if let preview = LoomScreens.modal("settings.themepreview", context: context, native: ["source": ThemePreviewSource.cloudTheme(value)]) {
                showModal(with: preview, for: getWindow(context))
            }
        }, error: { error in
            switch error {
            case .generic:
                alert(for: getWindow(context), info: L.theme.getThemeError)
            case .unsupported:
                alert(for: getWindow(context), info: L.theme.getThemeError)
            case .slugInvalid:
                alert(for: getWindow(context), info: L.theme.getThemeError)
            }
        })
        afterComplete(true)
    case let .story(_, username, storyId, messageId, context):
        let origin = InAppLinkOrigin(analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(context: context, peerId: messageId?.peerId ?? context.peerId)
        let signal = showModalProgress(signal: context.engine.peers.resolvePeerByName(name: username, referrer: nil) |> filter { $0 != .progress } |> map { $0.result?._asPeer() }, for: getWindow(context))
        _ = origin.preserving(signal).start(next: { peer in
            if let peer = peer {
                let controller = context.bindings.rootNavigation().controller as? ChatController
                if let messageId = messageId, controller?.chatLocation.peerId == messageId.peerId {
                    controller?.chatInteraction.openStoryObserved(messageId, .init(peerId: peer.id, id: storyId), analyticsContext: origin.context ?? Analytics.shared.unresolvedContext())
                } else {
                    StoryModalController.ShowSingleStory(context: context, storyId: .init(peerId: peer.id, id: storyId), initialId: nil, emptyCallback: {
                        showModalText(for: getWindow(context), text: L.story.errorNotExist)
                    }, analyticsContext: origin.context)
                }
            } else {
                showModalText(for: getWindow(context), text: L.alert.userDoesntExists)
            }
        })
        afterComplete(true)
    case let .unsupportedScheme(link, context, path):
        if path == "plugin" {
            afterComplete(TelegramLoomPlugins.link(link, context: context))
            return
        }
        _ = (context.engine.resolve.getDeepLinkInfo(path: path) |> deliverOnMainQueue).start(next: { info in
            if let info = info {
               updateAppAsYouWish(text: info.message, updateApp: info.updateApp)
            }
        })
        afterComplete(true)
    case let .tonTransfer(link, context, _):
        if #available(macOS 10.15, *) {
            context.withWalletAvailability { [weak context] available in
                guard let context else { return }
                guard available else {
                    showModalText(for: context.window, text: L.inAppLinks.walletUnavailable)
                    return
                }
                if let walletContext = context.walletContext {
                    if let controller = WalletSendController(context: context, walletContext: walletContext, initialAddress: link) {
                        showModal(with: controller, for: context.window)
                    }
                }
            }
        }
        afterComplete(true)
    case let .sendGrams(_, context, data):
        if #available(macOS 10.15, *) {
            context.withWalletAvailability { [weak context] available in
                guard let context else { return }
                guard available else {
                    showModalText(for: context.window, text: L.inAppLinks.walletUnavailable)
                    return
                }
                guard let walletContext = context.walletContext else { return }
                let window = getWindow(context)
                switch data {
                case .invalid:
                    showModalText(for: window, text: L.inAppLinks.invalidWalletLink)
                case .wallet:
                    showWallet(context: context, for: window)
                case let .send(recipient, amount):
                    switch walletContext.stateValue.phase {
                    case .empty, .creating, .failed:
                        showWallet(context: context, for: window)
                    case .restoring, .wallet:
                        switch recipient {
                        case let .address(address):
                            if let controller = WalletSendController(context: context, walletContext: walletContext, initialAddress: address, initialAmount: amount) {
                                showModal(with: controller, for: window)
                            }
                        case let .username(username):
                            let signal = context.engine.peers.resolvePeerByName(name: username, referrer: nil)
                            |> filter { $0 != .progress }
                            |> take(1)
                            |> map { $0.result?._asPeer() as? TelegramUser }
                            |> deliverOnMainQueue
                            _ = showModalProgress(signal: signal, for: window).start(next: { user in
                                guard let user else {
                                    showModalText(for: window, text: L.alert.userDoesntExists)
                                    return
                                }
                                if let controller = WalletSendController(context: context, walletContext: walletContext, peer: user, initialAmount: amount, completed: {
                                    closeAllModals(window: window)
                                    confirmLockdownChatNavigation(context: context, peerId: user.id) {
                                        context.bindings.rootNavigation().push(ChatController(context: context, chatLocation: .peer(user.id)))
                                    }
                                }) {
                                    showModal(with: controller, for: window)
                                }
                            })
                        }
                    }
                }
            }
        }
        afterComplete(true)
    case .instantView:
        afterComplete(true)
    case let .settings(_, context, section):
        let controller: ViewController
        switch section {
        case .themes:
            guard let appearance = AppAppearanceViewController(context: context) else {
                afterComplete(false)
                return
            }
            controller = appearance
        case let .devices(subSection):
            switch subSection {
            case .none:
                guard let sessions = LoomScreens.controller("settings.sessions", context: context) else {
                    afterComplete(false)
                    return
                }
                controller = sessions
            case .terminate_sessions:
                verifyAlert_button(for: getWindow(context), information: L.recentSessions.confirmTerminateOthers, successHandler: { _ in
                    _ = showModalProgress(signal: context.activeSessionsContext.removeOther(), for: getWindow(context)).start()
                })
                afterComplete(true)
                return
            case .auto_terminate:
                guard let sessions = LoomScreens.controller("settings.sessions", context: context, state: ["focus": .string("ttl")]) else {
                    afterComplete(false)
                    return
                }
                controller = sessions
            }
        case let .folders(subSection):
            switch subSection {
            case .none, .edit:
                controller = ChatListFiltersListController(context: context)
            case .new:
                guard let folder = ChatListFilterController(context: context, filter: ChatListFilter.new(excludeIds: []), isNew: true) else {
                    afterComplete(true)
                    return
                }
                controller = folder
            }
        case let .privacy(subSection):
            switch subSection {
            case .none:
                guard let privacy = LoomScreens.controller("settings.privacy", context: context) else {
                    afterComplete(false)
                    return
                }
                controller = privacy
            case .phone:
                pushSelectivePrivacySettings(context: context, kind: .phoneNumber, navigation: context.bindings.rootNavigation())
                afterComplete(true)
                return
            case .calls:
                pushSelectivePrivacySettings(context: context, kind: .voiceCalls, navigation: context.bindings.rootNavigation())
                afterComplete(true)
                return
            case .p2p:
                pushSelectivePrivacySettings(context: context, kind: .voiceCalls, navigation: context.bindings.rootNavigation())
                afterComplete(true)
                return
            case .forwards:
                pushSelectivePrivacySettings(context: context, kind: .forwards, navigation: context.bindings.rootNavigation())
                afterComplete(true)
                return
            case .profile_photos:
                pushSelectivePrivacySettings(context: context, kind: .profilePhoto, navigation: context.bindings.rootNavigation())
                afterComplete(true)
                return
            case .bio:
                pushSelectivePrivacySettings(context: context, kind: .bio, navigation: context.bindings.rootNavigation())
                afterComplete(true)
                return
            case .birthday:
                pushSelectivePrivacySettings(context: context, kind: .birthday, navigation: context.bindings.rootNavigation())
                afterComplete(true)
                return
            case .gifts:
                pushSelectivePrivacySettings(context: context, kind: .gifts, navigation: context.bindings.rootNavigation())
                afterComplete(true)
                return
            case .saved_music:
                pushSelectivePrivacySettings(context: context, kind: .savedMusic, navigation: context.bindings.rootNavigation())
                afterComplete(true)
                return
            case .blocked:
                guard let blocked = LoomScreens.controller("settings.blocked", context: context) else {
                    afterComplete(false)
                    return
                }
                controller = blocked
            case .passcode:
                guard let passcode = LoomScreens.controller("settings.passcode_settings", context: context) else {
                    afterComplete(false)
                    return
                }
                controller = passcode
            case .two_step:
                let presentController: (ViewController, Bool, Bool) -> Void = { controller, root, animated in
                    let navigation = context.bindings.rootNavigation()
                    if root {
                        removeUntilPrivacyAndSecurity(navigation)
                    }
                    if !animated {
                        navigation.stackInsert(controller, at: navigation.stackCount)
                    } else {
                        navigation.push(controller)
                    }
                }
                LoomScreens.open("settings.twostep", context: context, native: ["presentController": presentController], presentation: .push)
                afterComplete(true)
                return
            case .email:
                let signal = context.engine.auth.twoStepAuthData()
                    |> map(Optional.init)
                    |> `catch` { _ -> Signal<TwoStepAuthData?, NoError> in
                        return .single(nil)
                    }
                    |> map { $0?.loginEmailPattern }
                    |> deliverOnMainQueue
                _ = signal.start(next: { emailPattern in
                    LoomScreens.open("passkeys.setup_email", context: context, state: ["hasPattern": .bool(emailPattern != nil)], presentation: .modal)
                })
                afterComplete(true)
                return
            case let .auto_delete(autoDeleteSubSection):
                switch autoDeleteSubSection {
                case .none, .delete_all:
                    let signal = context.engine.privacy.requestAccountPrivacySettings() |> deliverOnMainQueue
                    _ = signal.start(next: { privacy in
                        let updated: (Int32, Bool) -> Void = { timeout, _ in
                            _ = context.engine.privacy.updateGlobalMessageRemovalTimeout(timeout: timeout).start()
                        }
                        if let controller = LoomScreens.controller("settings.autoremove", context: context, native: ["privacy": privacy, "updated": updated]) {
                            context.bindings.rootNavigation().push(controller)
                        }
                    })
                    afterComplete(true)
                    return
                }
            case .data_settings:
                guard let websites = LoomScreens.controller("sessions.websites", context: context) else {
                    afterComplete(false)
                    return
                }
                controller = websites
            }
        case .enable_log:
            if !Logger.shared.logToFile {
                MTLogSetEnabled(true)
                _ = updateLoggingSettings(accountManager: context.sharedContext.accountManager, {
                    $0.withUpdatedLogToFile(true)
                }).start()
                Logger.shared.logToFile = true
                verifyAlert(
                    for: getWindow(context),
                    information: L.log.restartInfo,
                    ok: L.common.restart,
                    successHandler: { _ in
                        restartApp()
                    }
                )
            } else {
                showModalText(for: getWindow(context), text: L.logs.enabled)
            }
            
            afterComplete(true)
            return
        case .password:
            let presentController: (ViewController, Bool, Bool) -> Void = { controller, isRoot, animated in
                let navigation = context.bindings.rootNavigation()
                if isRoot {
                    removeUntilPrivacyAndSecurity(navigation)
                }

                if !animated {
                    navigation.stackInsert(controller, at: navigation.stackCount)
                } else {
                    navigation.push(controller)
                }
            }
            guard let twoStep = LoomScreens.controller("settings.twostep", context: context, native: ["presentController": presentController]) else {
                afterComplete(false)
                return
            }
            controller = twoStep
        case .phone_privacy:
            let privacySignal = context.privacy |> take(1) |> deliverOnMainQueue

            let _ = (privacySignal
                |> deliverOnMainQueue).startStandalone(next: { info in
                if let info = info {
                    if let controller = selectivePrivacySettingsController(context, kind: .birthday, current: info.birthday, callSettings: nil, phoneDiscoveryEnabled: nil, updated: { updated, updatedCallSettings, _, _ in
                        context.updatePrivacy(updated, kind: .birthday)
                    }) {
                        context.bindings.rootNavigation().push(controller)
                    }
                }
            })
            afterComplete(true)
            return
        case let .send_gift(subSection):
            switch subSection {
            case .none:
                multigift(context: context)
            case .self_:
                if let gifting = GiftingController(context: context, peerId: context.peerId, isBirthday: false) {
                    showModal(with: gifting, for: getWindow(context))
                }
            }
            afterComplete(true)
            return
        case .ask_question:
            _ = showModalProgress(signal: context.engine.peers.supportPeerId(), for: getWindow(context)).start(next: { peerId in
                if let peerId = peerId {
                    confirmLockdownChatNavigation(context: context, peerId: peerId) {
                        context.bindings.rootNavigation().push(ChatController(context: context, chatLocation: .peer(peerId)))
                    }
                }
            })
            afterComplete(true)
            return
        case .faq:
            openFaq(context: context)
            afterComplete(true)
            return
        case .privacy_policy:
            execute(inapp: .external(link: "https://telegram.org/privacy", true))
            afterComplete(true)
            return
        case .search:
            let mainController = context.bindings.mainViewController
            mainController.showPreferences()
            if let accountController = mainController.tabController.tab(at: mainController.settingsIndex).controller as? AccountViewController {
                accountController.focusOnSearch = true
                if accountController.isLoaded() {
                    _ = (accountController.ready.get() |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak accountController] _ in
                        DispatchQueue.main.async {
                            accountController?.focusSearch(animated: true)
                        }
                    })
                }
            }
            afterComplete(true)
            return
        case let .business(subSection):
            switch subSection {
            case .none:
                if let controller = PremiumBoardingController(context: context, source: .business_standalone, focusOnItemTag: nil) {
                    context.bindings.rootNavigation().push(controller)
                }
            case .do_not_hide_ads:
                if let controller = PremiumBoardingController(context: context, source: .business_standalone, focusOnItemTag: .toggleAds) {
                    context.bindings.rootNavigation().push(controller)
                }
            }
            afterComplete(true)
            return
        case let .stars(subSection):
            switch subSection {
            case .none:
                if let controller = Star_ListScreen(context: context, source: .account) {
                    showModal(with: controller, for: getWindow(context))
                }
            case .top_up:
                if let controller = Star_ListScreen(context: context, source: .buy(suffix: nil, amount: nil)) {
                    showModal(with: controller, for: getWindow(context))
                }
            case .stats:
                if let controller = FragmentStarMonetizationController(context: context, peerId: context.peerId, revenueContext: nil) {
                    context.bindings.rootNavigation().push(controller)
                }
            case .gift:
                multigift(context: context, type: .stars)
            case .earn:
                if let controller = Affiliate_PeerController(context: context, peerId: context.peerId) {
                    context.bindings.rootNavigation().push(controller)
                }
            }
            afterComplete(true)
            return
        case .premium:
            if let controller = PremiumBoardingController(context: context, source: .settings) as? ModalViewController {
                showModal(with: controller, for: getWindow(context))
            }
            afterComplete(true)
            return
        case .language:
            guard let language = LoomScreens.controller("settings.language", context: context) else {
                afterComplete(false)
                return
            }
            controller = language
        case let .translation(subSection):
            let focus: String
            switch subSection {
            case .none:
                focus = ""
            case .do_not_translate:
                focus = "doNotTranslate"
            }
            guard let language = LoomScreens.controller("settings.language", context: context, state: ["focus": .string(focus)]) else {
                afterComplete(false)
                return
            }
            controller = language
        case .ton:
            if let controller = Star_ListScreen(context: context, currency: .ton, source: .account) {
                showModal(with: controller, for: getWindow(context))
            }
            afterComplete(true)
            return
        case let .appearance(subSection):
            switch subSection {
            case .none:
                guard let appearance = AppAppearanceViewController(context: context) else {
                    afterComplete(false)
                    return
                }
                controller = appearance
            case .text_size:
                guard let appearance = AppAppearanceViewController(context: context, focusOnItemTag: .fontSize) else {
                    afterComplete(false)
                    return
                }
                controller = appearance
            case .wallpapers:
                if let modal = ChatWallpaperModalController(context) {
                    showModal(with: modal, for: getWindow(context))
                }
                afterComplete(true)
                return
            case .themes:
                guard let appearance = AppAppearanceViewController(context: context, focusOnItemTag: .theme) else {
                    afterComplete(false)
                    return
                }
                controller = appearance
            case .color_theme:
                guard let appearance = AppAppearanceViewController(context: context, focusOnItemTag: .accentColor) else {
                    afterComplete(false)
                    return
                }
                controller = appearance
            case .stickers_and_emoji:
                guard let stickers = LoomScreens.controller("stickers.installed", context: context) else {
                    afterComplete(false)
                    return
                }
                controller = stickers
            }
        case let .data(subSection):
            switch subSection {
            case .none:
                guard let data = LoomScreens.controller("settings.data_storage", context: context) else {
                    afterComplete(false)
                    return
                }
                controller = data
            case .storage:
                guard let storage = StorageUsageController(context) else { return }
                controller = storage
            case .network:
                guard let networkUsage = LoomScreens.controller("settings.network_usage", context: context) else { return }
                controller = networkUsage
            case .auto_download:
                guard let data = LoomScreens.controller("settings.data_storage", context: context, state: ["focus": .string("reset")]) else {
                    afterComplete(false)
                    return
                }
                controller = data
            case .proxy(let proxySubSection):
                let push: (ViewController) -> Void = { vc in
                    context.bindings.rootNavigation().push(vc)
                }
                if let proxyController = LoomScreens.controller("proxy.list", context: context, native: ["pushController": push]) {
                    context.bindings.rootNavigation().push(proxyController)
                }
                if proxySubSection == .add {
                    delay(0.3, closure: {
                        if let addController = LoomScreens.controller("proxy.edit", context: context) {
                            context.bindings.rootNavigation().push(addController)
                        }
                    })
                }
                afterComplete(true)
                return
            }
        case let .notifications(subSection):
            switch subSection {
            case .none, .include_channels, .include_muted_chats, .count_unread_messages, .sound, .message_effect, .badge, .show, .accounts, .new_contacts, .reset:
                let focus: String
                switch subSection {
                case .include_channels:
                    focus = "includeChannels"
                case .include_muted_chats:
                    focus = "includeMutedChats"
                case .count_unread_messages:
                    focus = "unreadCountCategory"
                case .sound:
                    focus = "tone"
                case .message_effect:
                    focus = "messageEffect"
                case .badge:
                    focus = "badgeEnabled"
                case .show:
                    focus = "messagePreviews"
                case .accounts:
                    focus = "allAccounts"
                case .new_contacts:
                    focus = "joinedNotifications"
                case .reset:
                    focus = "reset"
                default:
                    focus = ""
                }
                guard let notifications = LoomScreens.controller("settings.notifications", context: context, state: ["focus": .string(focus)]) else {
                    afterComplete(false)
                    return
                }
                controller = notifications
            case let .private_chats(chatSubSection):
                let category = NotificationSettingsCategory.privateChats
                guard let categoryController = LoomScreens.controller(
                    "settings.notificationcategory",
                    context: context,
                    state: ["stories": .bool(false), "focus": .string(chatSubSection.map(notificationCategoryFocus) ?? "")],
                    native: ["category": category]
                ) else {
                    afterComplete(false)
                    return
                }
                (categoryController as? LoomScreenController)?.titleText = category.title
                controller = categoryController
            case let .groups(chatSubSection):
                let category = NotificationSettingsCategory.groupChats
                guard let categoryController = LoomScreens.controller(
                    "settings.notificationcategory",
                    context: context,
                    state: ["stories": .bool(false), "focus": .string(chatSubSection.map(notificationCategoryFocus) ?? "")],
                    native: ["category": category]
                ) else {
                    afterComplete(false)
                    return
                }
                (categoryController as? LoomScreenController)?.titleText = category.title
                controller = categoryController
            case let .channels(chatSubSection):
                let category = NotificationSettingsCategory.channels
                guard let categoryController = LoomScreens.controller(
                    "settings.notificationcategory",
                    context: context,
                    state: ["stories": .bool(false), "focus": .string(chatSubSection.map(notificationCategoryFocus) ?? "")],
                    native: ["category": category]
                ) else {
                    afterComplete(false)
                    return
                }
                (categoryController as? LoomScreenController)?.titleText = category.title
                controller = categoryController
            case let .stories(storiesSubSection):
                let focus: String
                switch storiesSubSection {
                case .new:
                    focus = "enabled"
                case .important:
                    focus = "important"
                case .show_sender:
                    focus = "previews"
                case .sound:
                    focus = "sound"
                case .add_exception:
                    focus = "addException"
                case .delete_exceptions:
                    focus = "deleteAll"
                case .none:
                    focus = ""
                }
                let category = NotificationSettingsCategory.stories
                guard let categoryController = LoomScreens.controller(
                    "settings.notificationcategory",
                    context: context,
                    state: ["stories": .bool(true), "focus": .string(focus)],
                    native: ["category": category]
                ) else {
                    afterComplete(false)
                    return
                }
                (categoryController as? LoomScreenController)?.titleText = category.title
                controller = categoryController
            case let .reactions(reactionsSubSection):
                let focus: String
                switch reactionsSubSection {
                case .messages:
                    focus = "messages"
                case .stories:
                    focus = ""
                case .show_sender:
                    focus = "showSender"
                case .sound:
                    focus = "sound"
                case .none:
                    focus = ""
                }
                guard let reactions = LoomScreens.controller("settings.reactionnotifications", context: context, state: ["focus": .string(focus)]) else {
                    afterComplete(false)
                    return
                }
                controller = reactions
            }
        case let .calls(subSection):
            switch subSection {
            case .none:
                context.bindings.mainViewController.showCalls()
            case .start_call:
                showNewCallModal(context: context)
            }
            afterComplete(true)
            return
        case let .edit_profile(subSection):
            let focus = subSection == .username ? "username" : ""
            guard LoomScreens.open("settings.editAccountInfo", context: context, state: ["focus": .string(focus)], presentation: .push) != nil else {
                afterComplete(false)
                return
            }
            afterComplete(true)
            return
        case .change_number:
            guard let intro = LoomScreens.controller("settings.phone.intro", context: context) else {
                afterComplete(false)
                return
            }
            let navigation = MajorNavigationController(type(of: intro), intro, context.window)
            navigation.alwaysAnimate = true
            navigation._frameRect = NSMakeRect(0, 0, 350, 400)
            navigation.readyOnce()
            showModal(with: navigation, for: context.window)
            afterComplete(true)
            return
        case .my_stories:
            let listContext = PeerStoryListContext(account: context.account, peerId: context.peerId, isArchived: false, folderId: nil)
            controller = StoryMediaController(context: context, peerId: context.peerId, listContext: listContext, standalone: true)
        case .general:
            context.bindings.mainViewController.showPreferences()
            afterComplete(true)
            return
        case .chat:
            context.bindings.mainViewController.showChatList()
            afterComplete(true)
            return
        }
        context.bindings.rootNavigation().push(controller)
        afterComplete(true)
    case let .joinGroupCall(_, context, peerId, callId):
        selectGroupCallJoiner(context: context, peerId: peerId, completion: { peerId, schedule, isStream in
            _ = requestOrJoinGroupCall(context: context, peerId: peerId, joinAs: context.peerId, initialCall: callId, reference: nil).start(next: { result in
                switch result {
                case let .success(callContext), let .samePeer(callContext):
                    applyGroupCallResult(context.sharedContext, callContext)
                default:
                    alert(for: getWindow(context), info: L.error.anError)
                }
            })
        })
       
        afterComplete(true)
    case let .invoice(_, context, slug):
        executeInvoiceLink(slug: slug, context: context, window: getWindow(context), origin: InAppLinkOrigin(analyticsContext))
        afterComplete(true)
    case let .premiumOffer(_, ref, context):
        if !context.premiumIsBlocked {
            if context.isPremium {
                showModalText(for: getWindow(context), text: L.premium.offsetAlreadyHave)
            } else {
                if let modal = findPremiumBoarding(in: getWindow(context)) {
                    _ = modal.screen.handle("buy")
                } else {
                    prem(with: PremiumBoardingController(context: context, source: .deeplink(ref)), for: getWindow(context))
                }
            }
        }
        afterComplete(true)
    case let .restorePurchase(_, context):
        if let modal = findPremiumBoarding(in: getWindow(context)) {
            _ = modal.screen.handle("restore")
        }
        afterComplete(true)
    case let .dictator(_, context):
        AppActions.perform(.settingsDictatorOpen, context)
        afterComplete(true)
    case let .urlAuth(link, context):
        _ = showModalProgress(signal: context.engine.messages.requestMessageActionUrlAuth(subject: .url(url: link, inAppOrigin: nil)), for: getWindow(context)).start(next: { result in
            switch result {
            case let .accepted(url):
                if let url {
                    execute(inapp: .external(link: url, false))
                }
            case .default:
                execute(inapp: .external(link: link, true))
            case let .request(domain, bot, clientData, flags, matchCodes, userIdHint):
                let data = LoginWidgetData(
                    domain: domain,
                    bot: EnginePeer(bot),
                    clientData: clientData,
                    flags: flags,
                    subject: .url(url: link, inAppOrigin: nil),
                    matchCodes: matchCodes,
                    userIdHint: userIdHint
                )
                showLoginWidgetConfirmation(context: context, sharedContext: context.sharedContext, data: data)
            }
        })
        afterComplete(true)
    case let .folder(_, slug, context):
        loadAndShowSharedFolder(context: context, slug: slug)
        afterComplete(true)
    case let .loginCode(_, code):
        appDelegate?.applyExternalLoginCode(code)
        afterComplete(true)
    case let .boost(_, username, context):
        let signal: Signal<(Peer, ChannelBoostStatus?, MyBoostStatus?)?, NoError> = resolveUsername(username: username, context: context) |> mapToSignal { value in
            if let value = value {
                return combineLatest(context.engine.peers.getChannelBoostStatus(peerId: value.id), context.engine.peers.getMyBoostStatus()) |> map {
                    (value, $0, $1)
                }
            } else {
                return .single(nil)
            }
        }
        _ = showModalProgress(signal: signal, for: getWindow(context)).start(next: { value in
            if let value = value, let boosts = value.1 {
                if let controller = BoostChannelModalController(context: context, peer: value.0, boosts: boosts, myStatus: value.2 ) {
                    showModal(with: controller, for: getWindow(context))
                }
            } else {
                if value == nil {
                    if username.contains(privateTelegramPeerPrefix) {
                        alert(for: getWindow(context), info: L.channel.boostPrivateError)
                    } else {
                        alert(for: getWindow(context), info: L.alert.userDoesntExists)
                    }
                } else {
                    alert(for: getWindow(context), info: L.unscoped.unknownError)
                }
                
            }
        })
        afterComplete(true)
    case let .gift(_, slug, context):
        _ = showModalProgress(signal: context.engine.payments.checkPremiumGiftCode(slug: slug), for: getWindow(context)).start(next: { info in
            if let info = info, let controller = GiftLinkModalController(context: context, info: info) {
                showModal(with: controller, for: getWindow(context))
            } else {
                alert(for: getWindow(context), info: L.unscoped.unknownError)
            }
        })
        afterComplete(true)
    case let .multigift(_, context):
        let behaviour = SelectContactsBehavior.init(settings: [.contacts, .remote, .excludeBots], excludePeerIds: [], limit: 10)
        
        _ = selectModalPeers(window: getWindow(context), context: context, title: L.premium.giftTitle, behavior: behaviour).start(next: { peerIds in
            
            if let controller = PremiumGiftingController(context: context, peerIds: peerIds) {
                showModal(with: controller, for: getWindow(context))
            }
        })
        afterComplete(true)
    case .businessLink(link: _, slug: let slug, context: let context):
        _ = showModalProgress(signal: context.engine.peers.resolveMessageLink(slug: slug), for: getWindow(context)).startStandalone(next: { link in
            if let link {
                let navigation = context.bindings.rootNavigation()
                let current = navigation.controller as? ChatController
                let textState = ChatTextInputState(inputText: link.message, selectionRange: link.message.length ..< link.message.length, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: link.entities), associatedMedia: [:]))
                if let current {
                    if current.chatLocation.peerId == link.peer.id {
                        current.chatInteraction.invokeInitialAction(action: .inputText(text: textState, behavior: .automatic))
                    } else {
                        current.chatInteraction.openInfo(link.peer.id, true, nil, .inputText(text: textState, behavior: .automatic))
                    }
                } else {
                    confirmLockdownChatNavigation(context: context, peerId: link.peer.id) {
                        navigation.push(ChatAdditionController(context: context, chatLocation: .peer(link.peer.id), initialAction: .inputText(text: textState, behavior: .automatic)))
                    }
                }
            } else {
                showModalText(for: getWindow(context), text: L.chatLink.unavailable)
            }
        })
        afterComplete(true)
    case let .tonsite(link, context):
        BrowserStateContext.get(context).open(tab: .tonsite(url: link), analyticsContext: analyticsContext, scope: .baseline)
        afterComplete(true)
    case let .starsTopup(_, amount, purpose, context):
        let balance = context.starsContext.state |> map { $0?.balance } |> take(1) |> deliverOnMainQueue
        _ = balance.startStandalone(next: { balance in
            if let balance = balance {
                if balance.value >= amount {
                    showModalText(for: getWindow(context), text: L.stars.youHaveEnough, callback: { value in
                        if let controller = Star_ListScreen(context: context, source: .buy(suffix: purpose, amount: nil)) {
                            showModal(with: controller, for: getWindow(context))
                        }
                    })
                } else {
                    if let controller = Star_ListScreen(context: context, source: .buy(suffix: purpose, amount: amount)) {
                        showModal(with: controller, for: getWindow(context))
                    }
                }
            }
        })
        afterComplete(true)
    case let .nft(_, slug, context):
        _ = showModalProgress(signal: context.engine.payments.getUniqueStarGift(slug: slug), for: getWindow(context)).start(next: { gift in
            if let controller = StarGift_Nft_Controller(context: context, gift: .unique(gift), source: .quickLook(nil, gift), transaction: nil) {
                showModal(with: controller, for: getWindow(context))
            }
        }, error: { error in
            switch error {
            case .alreadyBurned:
                showModalText(for: getWindow(context), text: L.chatService.giftUsedForCrafting)
            default:
                showModalText(for: getWindow(context), text: L.unscoped.unknownError)
            }
        })
        afterComplete(true)
    case let .joinCall(_, slug, context):
        let morphSource = ModalMorphContextSource.current
        let morphSnapshot = ModalMorphContextSource.captureSnapshot()
        _ = showModalProgress(signal: context.engine.calls.getCurrentGroupCall(reference: .link(slug: slug)), for: getWindow(context)).start(next: { summary in
            if let summary, let controller = JoinGroupCallController(context: context, summary: summary, reference: .link(slug: slug)) {
                showModal(with: controller, for: getWindow(context), morphSource: morphSource, morphSnapshot: morphSnapshot)
            }
        }, error: { error in
            switch error {
            case .generic:
                showModalText(for: getWindow(context), text: L.groupCall.inviteLinkExpired)
            }
        })
        afterComplete(true)
    case let .starsInfo(_, context, isTon):
        if let controller = Star_ListScreen(context: context, currency: isTon ? .ton : .stars, source: .account) {
            showModal(with: controller, for: getWindow(context))
        }
        afterComplete(true)
    case let .auction(_, slug, context):
        let signal = context.giftAuctionsManager.auctionContext(for: .slug(slug)) |> deliverOnMainQueue

        _ = showModalProgress(signal: signal, for: getWindow(context)).startStandalone(next: { auctionContext in
            if let auctionContext {
                if auctionContext.isActive {
                    if let modal = Star_AuctionBidController(context: context, peerId: context.peerId, gift: auctionContext.gift.generic!, auctionContext: auctionContext) {
                        showModal(with: modal, for: getWindow(context))
                    }
                } else {
                    if let preview = Star_AuctionPreviewController(context: context, auctionContext: auctionContext, peerId: context.peerId, callback: {
                        
                        if auctionContext.gift.generic?.upgradeVariantsCount != nil {
                            _ = showModalProgress(signal: context.engine.payments.getStarGiftUpgradeAttributes(giftId: auctionContext.gift.giftId), for: getWindow(context)).startStandalone(next: { attributes in
                                if let attributes {
                                    if let modal = StarGift_SelfAuction_Controller(context: context, gift: auctionContext.gift, attributes: attributes, giftAuctionContext: auctionContext) {
                                        showModal(with: modal, for: getWindow(context))
                                    }
                                }
                            })
                        } else if let modal = PreviewStarGiftController(context: context, option: .starGift(option: PeerStarGift(media: auctionContext.gift.generic!.file, stars: 0, limited: true, native: auctionContext.gift)), peer: .init(context.myPeer!), disallowedGifts: .init(), starGiftsProfile: nil) {
                            showModal(with: modal, for: getWindow(context))
                        }
                        
                        
                    }) {
                        showModal(with: preview, for: getWindow(context))
                    }
                }
            } else {
                showModalText(for: getWindow(context), text: L.auction.errorNotExists)
            }
        })
        afterComplete(true)
    case let .oauth(_, token, context):
        guard isExternal else {
            afterComplete(false)
            return
        }
        let oauthUrl = "tg://oauth?token=\(token)"
        _ = showModalProgress(signal: context.engine.messages.requestMessageActionUrlAuth(subject: .url(url: oauthUrl, inAppOrigin: nil)), for: getWindow(context)).start(next: { result in
            switch result {
            case let .accepted(url):
                if let url = url {
                    execute(inapp: .external(link: url, false))
                } else {
                    showModalText(for: getWindow(context), text: L.inAppLinks.loginSuccess)
                }
            case .default:
                showModalText(for: getWindow(context), text: L.inAppLinks.authFailed)
            case let .request(domain, bot, clientData, flags, matchCodes, userIdHint):
                let data = LoginWidgetData(
                    domain: domain,
                    bot: EnginePeer(bot),
                    clientData: clientData,
                    flags: flags,
                    subject: .url(url: oauthUrl, inAppOrigin: nil),
                    matchCodes: matchCodes,
                    userIdHint: userIdHint
                )
                showLoginWidgetConfirmation(context: context, sharedContext: context.sharedContext, data: data)
            }
        })
        afterComplete(true)
    case let .createBot(_, context, managerUsername, botUsername, title):
        _ = (context.engine.peers.resolvePeerByName(name: managerUsername, referrer: nil) |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
            guard case let .result(result) = result else {
                return .complete()
            }
            return .single(result)
        } |> deliverOnMainQueue).start(next: { peer in
            if let peer = peer, let user = peer._asPeer() as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.canManageBots) {
                if let controller = CreateBotModalController(context: context, managerUsername: managerUsername, botUsername: botUsername, botTitle: title, viaDeeplink: true) {
                    showModal(with: controller, for: getWindow(context))
                }
            } else {
                showModalText(for: getWindow(context), text: L.inAppLinks.botManagementDisabled(managerUsername))
            }
        })
        afterComplete(true)
    case let .addStyle(_, slug, context):
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let signal = fetchAiStylePreviewInfo(context: context, slug: slug, analyticsContext: origin) |> deliverOnMainQueue
        _ = origin.preservingPresentation(showModalProgress(signal: signal, for: getWindow(context))).start(next: { info in
            if let info {
                if let modal = AiStylePreviewModalController(context: context, slug: slug, info: info, analyticsContext: origin) {
                    showModal(with: modal, for: getWindow(context))
                }
            } else {
                showModalText(for: getWindow(context), text: L.inAppLinks.styleNotFound)
            }
        })
        afterComplete(true)
    }

}

private func updateAppAsYouWish(text: String, updateApp: Bool) {
    //
    if updateApp {
        verifyAlert_button(for: mainWindow, header: appName, information: text, ok: L.alert.buttonOKUpdateApp, cancel: L.modal.cancel, option: nil, successHandler: { _ in
            if updateApp {
                #if APP_STORE
                execute(inapp: inAppLink.external(link: itunesAppLink, false))
                #else
                (NSApp.delegate as? AppDelegate)?.checkForUpdates(updateApp)
                #endif
            }
        })
    } else {
        alert(for: mainWindow, info: text, ok: L.modal.ok)
    }
    
}

enum inAppLink {
    
    
    case external(link:String, Bool) // link, confirm
    case tonsite(link: String, context: AccountContext)
    case peerInfo(link: String, peerId:PeerId, action:ChatInitialAction?, openChat:Bool, postId:Int32?, callback:(PeerId, Bool, MessageId?, ChatInitialAction?)->Void)
    case followResolvedName(link: String, username:String, postId:Int32?, forceProfile: Bool, context: AccountContext, action:ChatInitialAction?, callback:(PeerId, Bool, MessageId?, ChatInitialAction?)->Void)
    case noPaidMessagesToken(link: String, username: String, token: String, context: AccountContext, callback:(PeerId, Bool, MessageId?, ChatInitialAction?)->Void)
    case contactToken(link: String, token: String, freeToken: String?, context: AccountContext, callback:(PeerId, Bool, MessageId?, ChatInitialAction?)->Void)
    case comments(link: String, username:String, context: AccountContext, threadId: Int32, commentId: Int32?)
    case topic(link: String, username:String, context: AccountContext, threadId: Int32, commentId: Int32?)
    case botInvite(link: String, username: String, context: AccountContext, callback: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void)
    case inviteBotToGroup(link: String, username:String, context: AccountContext, action:ChatInitialAction?, rights: String?, isChannel: Bool, callback:(PeerId, Bool, MessageId?, ChatInitialAction?)->Void)
    case botCommand(String, (String)->Void)
    case callback(String, (String)->Void)
    case code(String, (String)->Void)
    case hashtag(String, (String)->Void)
    case shareUrl(link: String, AccountContext, String, String?)
    case joinchat(link: String, String, context: AccountContext, callback:(PeerId, Bool, MessageId?, ChatInitialAction?)->Void)
    case logout(()->Void)
    case stickerPack(link: String, StickerPackPreviewSource, context: AccountContext, peerId:PeerId?)
    case confirmPhone(link: String, context: AccountContext, phone: String, hash: String)
    case nothing
    case socks(link: String, ProxyServerSettings, context: AccountContext, applyProxy:(ProxyServerSettings)->Void)
    case requestSecureId(link: String, context: AccountContext, value: inAppSecureIdRequest)
    case unsupportedScheme(link: String, context: AccountContext, path: String)
    case applyLocalization(link: String, context: AccountContext, value: String)
    case wallpaper(link: String, context: AccountContext, preview: WallpaperPreview)
    case theme(link: String, context: AccountContext, name: String)
    case tonTransfer(link: String, context: AccountContext, data: ParsedWalletUrl)
    case sendGrams(link: String, context: AccountContext, data: ParsedSendGramsLink)
    case instantView(link: String, webpage: TelegramMediaWebpage, anchor: String?)
    case settings(link: String, context: AccountContext, section: InAppSettingsSection)
    case joinGroupCall(link: String, context: AccountContext, peerId: PeerId, call: CachedChannelData.ActiveCall)
    case invoice(link: String, context: AccountContext, slug: String)
    case premiumOffer(link: String, ref: String?, context: AccountContext)
    case restorePurchase(link: String, context: AccountContext)
    case dictator(link: String, context: AccountContext)
    case urlAuth(link: String, context: AccountContext)
    case loginCode(link: String, code: String)
    case folder(link: String, slug: String, context: AccountContext)
    case story(link: String, username: String, storyId: Int32, messageId: MessageId?, context: AccountContext)
    case boost(link: String, username: String, context: AccountContext)
    case gift(link: String, slug: String, context: AccountContext)
    case businessLink(link: String, slug: String, context: AccountContext)
    case starsTopup(link: String, amount: Int64, purpose: String, context: AccountContext)
    case multigift(link: String, context: AccountContext)
    case nft(link: String, slug: String, context: AccountContext)
    case joinCall(link: String, slug: String, context: AccountContext)
    case starsInfo(link: String, context: AccountContext, isTon: Bool)
    case auction(link: String, slug: String, context: AccountContext)
    case oauth(link: String, token: String, context: AccountContext)
    case createBot(link: String, context: AccountContext, managerUsername: String, botUsername: String, title: String?)
    case addStyle(link: String, slug: String, context: AccountContext)
    var link: String {
        switch self {
        case let .noPaidMessagesToken(link, _, _, _, _), let .contactToken(link, _, _, _, _):
            return link
        case let .external(link,_):
            if link.hasPrefix("mailto:") {
                return link.replacingOccurrences(of: "mailto:", with: "")
            }
            return link
        case let .peerInfo(link, _, _, _, _, _):
            return link
        case let .comments(link, _, _, _, _):
            return link
        case let .topic(link, _, _, _, _):
            return link
        case let .followResolvedName(link, _, _, _, _, _, _):
            return link
        case let .botInvite(link, _, _, _):
            return link
        case let .inviteBotToGroup(link, _, _, _, _, _, _):
            return link
        case let .botCommand(link, _), let .callback(link, _), let .code(link, _), let .hashtag(link, _):
            return link
        case let .shareUrl(link, _, _, _):
            return link
        case let .joinchat(link, _, _, _):
            return link
        case let .stickerPack(link, _, _, _):
            return link
        case let .confirmPhone(link, _, _, _):
            return link
        case let .socks(link, _, _, _):
            return link
        case let .requestSecureId(link, _, _):
            return link
        case let .unsupportedScheme(link, _, _):
            return link
        case let .applyLocalization(link, _, _):
            return link
        case let .wallpaper(link, _, _):
            return link
        case let .theme(link, _, _):
            return link
        case let .tonTransfer(link, _, _):
            return link
        case let .sendGrams(link, _, _):
            return link
        case let .instantView(link, _, _):
            return link
        case let .settings(link, _, _):
            return link
        case let .joinGroupCall(link, _, _, _):
            return link
        case let .invoice(link, _, _):
            return link
        case let .premiumOffer(link, _, _):
            return link
        case let .restorePurchase(link, _):
            return link
        case let .dictator(link, _):
            return link
        case let .urlAuth(link, _):
            return link
        case let .folder(link, _, _):
            return link
        case let .loginCode(link, _):
            return link
        case let .story(link, _, _, _, _):
            return link
        case let .boost(link, _, _):
            return link
        case let .gift(link, _, _):
            return link
        case let .multigift(link, _):
            return link
        case let .businessLink(link, _, _):
            return link
        case let .tonsite(link, _):
            return link
        case let .starsTopup(link, _, _, _):
            return link
        case let .nft(link, _, _):
            return link
        case let .joinCall(link, _, _):
            return link
        case let .starsInfo(link, _, _):
            return link
        case let .auction(link, _, _):
            return link
        case let .oauth(link, _, _):
            return link
        case let .createBot(link, _, _, _, _):
            return link
        case let .addStyle(link, _, _):
            return link
        case .nothing:
            return ""
        case .logout:
            return ""
        }
    }
}

func inApp(for url:NSString, context: AccountContext? = nil, peerId:PeerId? = nil, messageId: MessageId? = nil, openInfo:((PeerId, Bool, MessageId?, ChatInitialAction?)->Void)? = nil, hashtag:((String)->Void)? = nil, command:((String)->Void)? = nil, applyProxy:((ProxyServerSettings) -> Void)? = nil, confirm: Bool = false) -> inAppLink {

    let source = normalizedTelegramLinkQuery(url as String)
    if #available(macOS 10.15, *), let context, let walletContext = context.walletContext, WalletContext.isTonConnectUrl(source) {
        return .callback(source, { link in
            context.withWalletAvailability { [weak context, weak walletContext] available in
                guard let context, let walletContext else { return }
                guard available else {
                    showModalText(for: context.window, text: L.inAppLinks.walletUnavailable)
                    return
                }
                walletProcessTonConnectUrl(link, context: context, walletContext: walletContext, window: context.window)
            }
        })
    }

    let options = InAppLinkParsingOptions(
        peerId: peerId,
        messageId: messageId,
        urlAuthDomains: context.map { urlHandlingConfiguration(for: $0.appConfiguration).urlAuthDomains } ?? [],
        hasContext: context != nil,
        hasOpenInfo: openInfo != nil,
        hasHashtag: hashtag != nil,
        hasCommand: command != nil,
        hasApplyProxy: applyProxy != nil,
        confirm: confirm
    )
    switch parseInAppLink(url, options: options) {
    case let .external(link, confirm):
        return .external(link: link, confirm)
    case let .tonsite(link):
        guard let context else { return .nothing }
        return .tonsite(link: link, context: context)
    case let .followResolvedName(link, username, postId, forceProfile, action):
        guard let context, let openInfo else { return .nothing }
        return .followResolvedName(link: link, username: username, postId: postId, forceProfile: forceProfile, context: context, action: action.map(chatInitialAction), callback: openInfo)
    case let .contactToken(link, token, freeToken):
        guard let context, let openInfo else { return .nothing }
        return .contactToken(link: link, token: token, freeToken: freeToken, context: context, callback: openInfo)
    case let .noPaidMessagesToken(link, username, token):
        guard let context, let openInfo else { return .nothing }
        return .noPaidMessagesToken(link: link, username: username, token: token, context: context, callback: openInfo)
    case let .comments(link, username, threadId, commentId):
        guard let context else { return .nothing }
        return .comments(link: link, username: username, context: context, threadId: threadId, commentId: commentId)
    case let .topic(link, username, threadId, commentId):
        guard let context else { return .nothing }
        return .topic(link: link, username: username, context: context, threadId: threadId, commentId: commentId)
    case let .botInvite(link, username):
        guard let context, let openInfo else { return .nothing }
        return .botInvite(link: link, username: username, context: context, callback: openInfo)
    case let .inviteBotToGroup(link, username, action, rights, isChannel):
        guard let context, let openInfo else { return .nothing }
        return .inviteBotToGroup(link: link, username: username, context: context, action: action.map(chatInitialAction), rights: rights, isChannel: isChannel, callback: openInfo)
    case let .botCommand(value):
        guard let command else { return .nothing }
        return .botCommand(value, command)
    case let .hashtag(value):
        guard let hashtag else { return .nothing }
        return .hashtag(value, hashtag)
    case let .shareUrl(link, url, text):
        guard let context else { return .nothing }
        return .shareUrl(link: link, context, url, text)
    case let .joinchat(link, invite):
        guard let context, let openInfo else { return .nothing }
        return .joinchat(link: link, invite, context: context, callback: openInfo)
    case let .stickerPack(link, source, peerId):
        guard let context else { return .nothing }
        return .stickerPack(link: link, stickerPackSource(source), context: context, peerId: peerId)
    case let .confirmPhone(link, phone, hash):
        guard let context else { return .nothing }
        return .confirmPhone(link: link, context: context, phone: phone, hash: hash)
    case .nothing:
        return .nothing
    case let .socks(link, settings):
        guard let context, let applyProxy else { return .nothing }
        return .socks(link: link, settings, context: context, applyProxy: applyProxy)
    case let .requestSecureId(link, value):
        guard let context else { return .nothing }
        return .requestSecureId(link: link, context: context, value: value)
    case let .unsupportedScheme(link, path):
        guard let context else { return .nothing }
        return .unsupportedScheme(link: link, context: context, path: path)
    case let .applyLocalization(link, value):
        guard let context else { return .nothing }
        return .applyLocalization(link: link, context: context, value: value)
    case let .wallpaper(link, preview):
        guard let context else { return .nothing }
        return .wallpaper(link: link, context: context, preview: preview)
    case let .theme(link, name):
        guard let context else { return .nothing }
        return .theme(link: link, context: context, name: name)
    case let .tonTransfer(link, data):
        guard let context else { return .nothing }
        if #available(macOS 10.15, *), WalletContext.transferAddress(from: link) == nil {
            return .nothing
        }
        return .tonTransfer(link: link, context: context, data: data)
    case let .sendGrams(link, data):
        guard let context else { return .nothing }
        return .sendGrams(link: link, context: context, data: data)
    case let .settings(link, section):
        guard let context else { return .nothing }
        return .settings(link: link, context: context, section: section)
    case let .invoice(link, slug):
        guard let context else { return .nothing }
        return .invoice(link: link, context: context, slug: slug)
    case let .premiumOffer(link, ref):
        guard let context else { return .nothing }
        return .premiumOffer(link: link, ref: ref, context: context)
    case let .restorePurchase(link):
        guard let context else { return .nothing }
        return .restorePurchase(link: link, context: context)
    case let .dictator(link):
        guard let context else { return .nothing }
        return .dictator(link: link, context: context)
    case let .urlAuth(link):
        guard let context else { return .nothing }
        return .urlAuth(link: link, context: context)
    case let .loginCode(link, code):
        return .loginCode(link: link, code: code)
    case let .folder(link, slug):
        guard let context else { return .nothing }
        return .folder(link: link, slug: slug, context: context)
    case let .story(link, username, storyId, messageId):
        guard let context else { return .nothing }
        return .story(link: link, username: username, storyId: storyId, messageId: messageId, context: context)
    case let .boost(link, username):
        guard let context else { return .nothing }
        return .boost(link: link, username: username, context: context)
    case let .gift(link, slug):
        guard let context else { return .nothing }
        return .gift(link: link, slug: slug, context: context)
    case let .businessLink(link, slug):
        guard let context else { return .nothing }
        return .businessLink(link: link, slug: slug, context: context)
    case let .starsTopup(link, amount, purpose):
        guard let context else { return .nothing }
        return .starsTopup(link: link, amount: amount, purpose: purpose, context: context)
    case let .multigift(link):
        guard let context else { return .nothing }
        return .multigift(link: link, context: context)
    case let .nft(link, slug):
        guard let context else { return .nothing }
        return .nft(link: link, slug: slug, context: context)
    case let .joinCall(link, slug):
        guard let context else { return .nothing }
        return .joinCall(link: link, slug: slug, context: context)
    case let .starsInfo(link, isTon):
        guard let context else { return .nothing }
        return .starsInfo(link: link, context: context, isTon: isTon)
    case let .auction(link, slug):
        guard let context else { return .nothing }
        return .auction(link: link, slug: slug, context: context)
    case let .oauth(link, token):
        guard let context else { return .nothing }
        return .oauth(link: link, token: token, context: context)
    case let .createBot(link, managerUsername, botUsername, title):
        guard let context else { return .nothing }
        return .createBot(link: link, context: context, managerUsername: managerUsername, botUsername: botUsername, title: title)
    case let .addStyle(link, slug):
        guard let context else { return .nothing }
        return .addStyle(link: link, slug: slug, context: context)
    case let .peer(link, peerId, messageId, openChat):
        guard let context, let openInfo else { return .nothing }
        return .peerInfo(link: link, peerId: peerId, action: nil, openChat: openChat, postId: messageId, callback: openingKnownPeer(context: context, openInfo))
    }
}

private func openingKnownPeer(context: AccountContext, _ open: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void {
    return { peerId, openChat, messageId, action in
        let known: Signal<Bool, NoError> = context.account.postbox.transaction { transaction -> Bool in
            return transaction.getPeer(peerId) != nil
        }
        _ = (known |> deliverOnMainQueue).start(next: { known in
            if known {
                open(peerId, openChat, messageId, action)
            } else {
                showModalText(for: context.window, text: peerId.namespace == Namespaces.Peer.CloudUser ? L.alert.userDoesntExists : L.group.unavailable)
            }
        })
    }
}

private func stickerPackSource(_ source: ParsedStickerPack) -> StickerPackPreviewSource {
    switch source {
    case let .stickers(name):
        return .stickers(.name(name))
    case let .emoji(name):
        return .emoji(.name(name))
    }
}

private func chatInitialAction(_ action: ParsedChatLinkAction) -> ChatInitialAction {
    switch action {
    case let .start(parameter, behavior):
        return .start(parameter: parameter, behavior: behavior)
    case let .inputText(text, behavior):
        return .inputText(text: ChatTextInputState(inputText: text), behavior: behavior)
    case let .source(messageId, timecode):
        return .source(messageId, timecode)
    case let .joinVoiceChat(hash):
        return .joinVoiceChat(hash)
    case let .attachBot(bot, payload, choose):
        return .attachBot(bot, payload, choose)
    case let .makeWebview(appname, command):
        return .makeWebview(appname: appname, command: command)
    case let .album(album, mode):
        return .album(album: album, mode: mode == .stories ? .stories : .gifts)
    case let .openMedia(timecode):
        return .openMedia(timecode)
    case let .pollOption(data):
        return .pollOption(data)
    case .direct:
        return .direct
    }
}

func resolveInstantViewUrl(account: Account, url: String) -> Signal<inAppLink, NoError> {
    return webpagePreview(account: account, urls: [url]) |> filter { $0 != .progress } |> map { $0.result }
        |> mapToSignal { webpage -> Signal<inAppLink, NoError> in
            if let webpage = webpage {
                
                if case let .Loaded(content) = webpage.content {
                    if content.instantPage != nil {
                        var anchorValue: String?
                        if let anchorRange = url.range(of: "#") {
                            let anchor = url[anchorRange.upperBound...]
                            if !anchor.isEmpty {
                                anchorValue = String(anchor)
                            }
                        }
                        return .single(.instantView(link: url, webpage: webpage, anchor: anchorValue))
                    } else {
                        return .single(.external(link: url, false))
                    }
                } else {
                    return .complete()
                }
            } else {
                return .single(.external(link: url, false))
            }
    }
}
