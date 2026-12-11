import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import InAppSettings
import ChatHistoryModel
import ChatModeTypes
import InputDataUI
import TelegramLinks
import AppAnalytics

extension ChatController {
    func installPeerInfoActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: PeerId = self.chatInteraction.peerId
        let mode = self.mode
        let openInfo: (PeerId, Bool, MessageId?, ChatInitialAction?, AnalyticsContext) -> Void = { [weak self] peerId, toChat, postId, action, analyticsContext in
            if let strongSelf = self {
                if let contents = strongSelf.mode.customChatContents, contents.openAuthor(peerId) {
                    return
                }
                let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                
                var album: Int32?
                var mediaMode: PeerMediaCollectionMode? = nil
                if case let .album(id, collection) = action {
                    album = id
                    mediaMode = collection
                } else {
                    album = nil
                }
                
                if toChat || action != nil, album == nil {
                    
                    if peerId == strongSelf.chatInteraction.peerId {
                        strongSelf.inheritAnalyticsContext(origin)
                        if let postId = postId {
                            var fromId: MessageId? = nil
                            var pollOptionId: Data? = nil
                            if let action = action {
                                switch action {
                                case let .source(id, _):
                                    fromId = id
                                case let .pollOption(optionData):
                                    pollOptionId = optionData
                                default:
                                    break
                                }
                            }
                            strongSelf.chatInteraction.focusMessageId(fromId, .init(messageId: postId, string: nil, pollOptionId: pollOptionId), TableScrollState.CenterEmpty)
                        }
                        if let action = action {
                            strongSelf.chatInteraction.update({ $0.updatedInitialAction(action) })
                            strongSelf.chatInteraction.invokeInitialAction()
                        }
                    } else {
                        if mode.isSavedMessagesThread {
                            ChatUIHooks.shared.navigateToChatObserved(strongSelf.linkNavigation?() ?? strongSelf.navigationController, context, .peer(peerId), .init(messageId: postId), action, false, analyticsContext: origin)
                        } else {
                            ChatUIHooks.shared.navigateToChatObserved(strongSelf.linkNavigation?() ?? strongSelf.navigationController, context, .peer(peerId), .init(messageId: postId), action, true, analyticsContext: origin)
                        }
                    }
                } else {
                    
                    let threadInfo: ThreadInfo? = strongSelf.chatInteraction.threadInfo(peerId, holder: strongSelf.chatLocationContextHolder)
                    
                    let stories: PeerExpiringStoryListContext?
                    if peerId == strongSelf.chatInteraction.peerId {
                        stories = strongSelf.stories
                    } else {
                        stories = nil
                    }
                    if let navigation = strongSelf.linkNavigation?() ?? strongSelf.navigationController {
                        if mode.isSavedMessagesThread {
                            if let controller = ChatUIHooks.shared.makePeerMediaControllerObserved(context, peerId, threadInfo: threadInfo, isBot: false, analyticsContext: origin) {
                                navigation.push(controller)
                            }
                        } else {
                            ChatUIHooks.shared.pushPeerInfoObserved(navigation, context, peerId, threadInfo, stories, mediaMode, album, analyticsContext: origin)
                        }
                    }
                }
            }
        }

        chatInteraction.openInfo = { peerId, toChat, postId, action in
            openInfo(peerId, toChat, postId, action, Analytics.shared.unresolvedContext())
        }

        chatInteraction.openInfoWithAnalytics = openInfo

        self.chatInteraction.openPendingRequests = { [weak self] in
            guard let importersContext = self?.tempImportersContext, let navigation = self?.navigationController else {
                return
            }
            let openInviteLinks: () -> Void = { [weak self] in
                guard let navigation = self?.navigationController else { return }
                LoomScreens.open("invite.links", context: context, native: ["peerId": peerId, "isChannel": false], presentation: .push, navigation: navigation)
            }
            LoomScreens.open("invitelinks.joinrequests", context: context, native: [
                "peerId": peerId,
                "manager": importersContext,
                "openInviteLinks": openInviteLinks,
            ], presentation: .push, navigation: navigation)
        }

        self.chatInteraction.dismissPendingRequests = { [weak self] peerIds in
            guard let `self` = self else {
                return
            }
            FastSettings.dismissPendingRequests(peerIds, for: self.chatInteraction.peerId)
            self.chatInteraction.update {
                $0.withUpdatedInviteRequestsPending(nil)
                    .withUpdatedInviteRequestsPendingPeers(nil)
            }
        }

        self.chatInteraction.setupChatThemes = { [weak self] in
            self?.showChatThemeSelector()
        }

        self.chatInteraction.closeChatThemes = { [weak self] in
            self?.themeSelector?.handle("cancel")
        }

        chatInteraction.openProxySettings = { [weak self] in
            let push: (ViewController) -> Void = { [weak self] controller in
                self?.navigationController?.push(controller)
            }
            if let controller = LoomScreens.controller("proxy.list", context: context, native: ["pushController": push]) {
                self?.navigationController?.push(controller)
            }
        }

        chatInteraction.toggleSendAs = { updatedPeerId in
            _ = context.engine.peers.updatePeerSendAsPeer(peerId: peerId, sendAs: updatedPeerId).start()
        }

        chatInteraction.openSetPeerAvatar = {
            ChatNavigationHooks.shared.setPeerPhoto(context, peerId)
        }

        chatInteraction.switchInlinePeer = { [weak self] switchId, initialAction in
            if let strongSelf = self {
                strongSelf.navigationController?.push(ChatSwitchInlineController(context: context, peerId: switchId, fallbackId:strongSelf.chatInteraction.peerId, fallbackMode: strongSelf.mode, initialAction: initialAction))
            }
        }

        chatInteraction.showEmojiUseTooltip = { [weak self] in
            if let view = self?.genericView.inputView.emojiView {
                tooltip(for: view, text: L.emojiPack.moreEmoji)
            }
        }

        chatInteraction.toggleSidebar = { [weak self] in
            guard let self, self.canShowEntertainmentSidebar else { return }
            FastSettings.toggleSidebarShown(!ChatInputUIHooks.shared.isEntertainmentSidebarVisible(self.context.window))
            self.chatInteraction.update({ $0.withToggledSidebarEnabled(true).withToggledSidebarShown(FastSettings.sidebarShown) })
            ChatInputUIHooks.shared.updateEntertainmentSidebar(true)
        }

        chatInteraction.focusInputField = { [weak self] in
            _ = self?.context.window.makeFirstResponder(self?.firstResponder())
        }

        chatInteraction.getGradientOffsetRect = { [weak self] in
            guard let `self` = self else {
                return .zero
            }
            let point = self.genericView.scroll.rect.origin
            return CGRect(origin: point, size: self.frame.size)
        }
    }
}
