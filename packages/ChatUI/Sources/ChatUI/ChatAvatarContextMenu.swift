import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InputView
import DustLayer
import AvatarUI
import ChatHistoryModel
import InAppSettings
import InputDataUI
import InputTextView
import LocalAnimations
import Localization
import MessageUtils
import PremiumStatusUI
import TelegramContext
import TelegramTheme
import TelegramUtils

enum ChatAvatarContextMenu {
    static func photoContextMenu(_ item: any ChatFloatingAvatarRow, peer: Peer, setOpenProgress: @escaping (Signal<Never, NoError>) -> Void) -> () -> ContextMenu? {
        let chatInteraction = item.chatInteraction
        let authorStoryStats = item.entry.additionalData.authorStoryStats
        return { [weak chatInteraction] in
                    
                    let menu = ContextMenu()
                    
                    if let _ = authorStoryStats, let messageId = item.message?.id {
                        menu.addItem(ContextMenuItem(L.chat.contextPeerOpenStory, handler: { 
                            chatInteraction?.openChatPeerStories(messageId, peer.id, { signal in
                                setOpenProgress(signal)
                            })
                        }, itemImage: MenuAnimation.menu_stories.value))
                    }
                    
                    menu.addItem(ContextMenuItem(L.chat.contextPeerOpenInfo, handler: {
                        chatInteraction?.openInfoFromMessage(peer.id, false, nil, nil, message: item.message)
                    }, itemImage: MenuAnimation.menu_open_profile.value))
                    
                    menu.addItem(ContextMenuItem(L.chat.contextPeerSendMessage, handler: {
                        chatInteraction?.openInfoFromMessage(peer.id, true, nil, nil, message: item.message)
                    }, itemImage: MenuAnimation.menu_read.value))

                    if !peer.isChannel || peer.addressName != nil {
                        menu.addItem(ContextMenuItem(L.chat.contextPeerMention, handler: {
                            let attr: NSMutableAttributedString = NSMutableAttributedString()

                            if let addressName = peer.addressName {
                                attr.append(string: "@\(addressName) ", font: .normal(theme.fontSize))
                            } else {
                                attr.append(string: peer.compactDisplayTitle, font: .normal(theme.fontSize))
                                if peer.isUser {
                                    attr.addAttribute(TextInputAttributes.textMention, value: ChatTextInputTextMentionAttribute(peerId: peer.id), range: attr.range)
                                }
                                attr.append(string: " ", font: .normal(theme.fontSize))
                            }
                            _ = chatInteraction?.appendText(attr)
                        }, itemImage: MenuAnimation.menu_atsign.value))
                    }

                    if let chatPeer = chatInteraction?.peer, (chatPeer.isGroup || chatPeer.isSupergroup), !chatPeer.isMonoForum, chatInteraction?.isLogInteraction == false, let mode = chatInteraction?.mode, mode == .history || mode.isThreadMode || mode.isTopicMode {
                        menu.addItem(ContextMenuItem(L.shortcutsController.chatSearchMessages, handler: {
                            chatInteraction?.searchPeerMessages(peer)
                        }, itemImage: MenuAnimation.menu_search.value))
                    }

                    if let channel = chatInteraction?.peer as? TelegramChannel, let context = chatInteraction?.interactionContext, peer.id != context.peerId {
                        
                        menu.addItem(ContextSeparatorItem())
                        
                        let canEditTag = !channel.isChannel && ((peer.id == context.peerId && channel.hasPermission(.editRank)) || channel.hasPermission(.manageRanks))
                        let authorId = peer.id
                        let peerId = channel.id

                        let fetchParticipant = context.engine.peers.fetchChannelParticipant(peerId: peerId, participantId: authorId)
                            |> mapToSignal { participant -> Signal<RenderedChannelParticipant?, NoError> in
                                guard let participant = participant else { return .single(nil) }
                                return context.account.postbox.loadedPeerWithId(authorId) |> map { peer in
                                    return RenderedChannelParticipant(participant: participant, peer: .init(peer))
                                }
                            }
                            |> take(1)
                            |> deliverOnMainQueue

                        if canEditTag {
                            menu.addItem(ContextMenuItem(L.channel.memberEditTag, handler: {
                                _ = fetchParticipant.start(next: { rendered in
                                    if let rendered, let controller = ChatHistoryUIHooks.shared.makeChannelParticipantController(context, peerId, rendered) {
                                        showModal(with: controller, for: context.window)
                                    }
                                })
                            }, itemImage: MenuAnimation.menu_tag_rename.value))
                        }

                        if chatInteraction?.isLogInteraction == true {
                            menu.items += ChatHistoryUIHooks.shared.participantModerationMenuItems(context, channel, peer, nil)
                        } else if channel.hasPermission(.banMembers) {
                            menu.addItem(ContextMenuItem(L.channel.memberRestrict, handler: {
                                _ = fetchParticipant.start(next: { rendered in
                                    let updated: (TelegramChatBannedRights) -> Void = { updatedRights in
                                        _ = context.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(peerId: peerId, memberId: authorId, bannedRights: updatedRights).start()
                                    }
                                    if let rendered = rendered, let controller = LoomScreens.modal("peer.restricted", context: context, native: [
                                        "peerId": peerId,
                                        "memberId": authorId,
                                        "initialParticipant": rendered.participant,
                                        "updated": updated,
                                    ]) {
                                        showModal(with: controller, for: context.window)
                                    }
                                })
                            }, itemImage: MenuAnimation.menu_restrict.value))
                        }

                        if channel.hasPermission(.addAdmins) {
                            menu.addItem(ContextMenuItem(L.channel.memberPromote, handler: {
                                _ = fetchParticipant.start(next: { rendered in
                                    if let rendered = rendered {
                                        if let controller = LoomScreens.modal("channel.admin", context: context, native: [
                                            "peerId": peerId,
                                            "adminId": authorId,
                                            "initialParticipant": rendered.participant,
                                        ]) {
                                            showModal(with: controller, for: context.window)
                                        }
                                    }
                                })
                            }, itemImage: MenuAnimation.menu_promote.value))
                        }
                    }
                    return menu
        }
    }
}
