import TelegramContext
import Foundation
import LoomUI; import TelegramTheme
import TelegramCore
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
        let peerId: EnginePeer.Id = self.chatInteraction.peerId
        let mode = self.mode
        let openInfo: (EnginePeer.Id, Bool, EngineMessage.Id?, ChatInitialAction?, AnalyticsContext) -> Void = { [weak self] peerId, toChat, postId, action, analyticsContext in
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
                
                let source = strongSelf.opensLinksInRoot ? nil : strongSelf.page
                if toChat || action != nil, album == nil {
                    
                    if peerId == strongSelf.chatInteraction.peerId {
                        strongSelf.inheritAnalyticsContext(origin)
                        if let postId = postId {
                            var fromId: EngineMessage.Id? = nil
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
                    } else if source == nil || source?.navigationController != nil {
                        context.openChat(.peer(peerId), in: source?.navigationController, focus: .init(messageId: postId), action: action, additional: !mode.isSavedMessagesThread, analyticsContext: origin)
                    }
                } else if source == nil || source?.navigationController != nil {
                    let threadInfo = strongSelf.chatInteraction.threadInfo(peerId, holder: strongSelf.chatLocationContextHolder)
                    let stories = peerId == strongSelf.chatInteraction.peerId ? strongSelf.stories : nil
                    let mediaOnly = peerId == context.peerId || peerId == EnginePeer.Id(anonymousSavedMessagesId)
                    if mode.isSavedMessagesThread && (mediaOnly || LoomSkinHost.token("profileMediaList", screen: "peerinfo.root") != 1) {
                        pushPeerMedia(from: source, context: context, peerId: peerId, thread: threadInfo, inherited: origin)
                    } else {
                        ChatUIHooks.pushPeerInfoObserved(source, context, peerId, threadInfo, stories, mediaMode, album, analyticsContext: origin)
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
            LoomScreens.open("invitelinks.joinrequests", context: context, native: ["peerId": peerId, "manager": importersContext], presentation: .push, navigation: navigation, onResult: { [weak self] result in
                guard result == "inviteLinks", let navigation = self?.navigationController else { return }
                LoomScreens.open("invite.links", context: context, native: ["peerId": peerId, "isChannel": false], presentation: .push, navigation: navigation)
            })
        }

        self.chatInteraction.dismissPendingRequests = { [weak self] peerIds in
            guard let `self` = self else {
                return
            }
            AccountPreferences(self.context.account.id.int64).dismissPendingRequests(peerIds, for: self.chatInteraction.peerId)
            self.chatInteraction.update { $0.updatingHeader { $0.inviteRequestsPending = nil }.withUpdatedInviteRequestsPendingPeers(nil) }
        }

        self.chatInteraction.setupChatThemes = { [weak self] in
            self?.showChatThemeSelector()
        }

        self.chatInteraction.closeChatThemes = { [weak self] in
            self?.themeSelector?.handle("cancel")
        }

        chatInteraction.openProxySettings = { [weak self] in
            guard let navigation = self?.navigationController else { return }
            LoomScreens.open("proxy.list", context: context, presentation: .push, navigation: navigation)
        }

        chatInteraction.toggleSendAs = { updatedPeerId in
            context.sayIfRefused(context.engine.peers.updatePeerSendAsPeer(peerId: peerId, sendAs: updatedPeerId))
        }

        chatInteraction.openSetPeerAvatar = {
            ChatNavigationHooks.setPeerPhoto(context, peerId)
        }

        chatInteraction.switchInlinePeer = { [weak self] switchId, initialAction in
            if let strongSelf = self {
                let controller = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(switchId.toInt64()))], native: ["action": initialAction as Any]) as! LoomScreenController
                ChatController.binding(controller)?.switchInlineReturn = ChatSwitchInlineReturn(peerId: strongSelf.chatInteraction.peerId, mode: strongSelf.mode)
                strongSelf.navigationController?.push(controller)
            }
        }

        chatInteraction.showEmojiUseTooltip = { [weak self] in
            self?.genericView.inputView.showEmojiTooltip(L.emojiPack.moreEmoji)
        }

        chatInteraction.toggleSidebar = { [weak self] in
            guard let self, self.canShowEntertainmentSidebar else { return }
            DeviceSettings.toggleSidebarShown(self.context.bindings.panes?.showsEmoji != true)
            self.chatInteraction.update({ $0.withToggledSidebarEnabled(true).withToggledSidebarShown(DeviceSettings.sidebarShown) })
            self.context.bindings.panes?.focusEmoji(DeviceSettings.sidebarShown, animated: true)
        }

        chatInteraction.focusInputField = { [weak self] in
            _ = self?.context.window.makeFirstResponder(self?.firstResponder())
        }

        chatInteraction.getGradientOffsetRect = { [weak self] in
            guard let `self` = self else {
                return .zero
            }
            let point = self.genericView.scroll.rect.origin
            return CGRect(origin: point, size: self.genericView.frame.size)
        }
    }
}

func pushPeerMedia(from source: LoomScreenController?, context: any AccountContextProtocol, peerId: EnginePeer.Id, thread: ThreadInfo?, inherited: AnalyticsContext) {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: inherited)
    let presentation = origin.beginPresentation()
    let page = LoomScreens.controller("peerinfo.media", context: context, state: ["peerId": .int(Int(peerId.toInt64()))], native: ["thread": thread as Any, "analytics": origin]) as? LoomScreenHost
    presentation.end()
    guard let page else { return }
    if let current = page.analyticsContext, current.isExcluded || (!origin.isExcluded && current.scope?.isValid != true) {
        page.analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: current)
    } else {
        page.analyticsContext = origin
    }
    (source?.navigationController ?? context.bindings.rootNavigation()).push(page)
}
