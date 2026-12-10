import Cocoa
import AlertsUI
import LockdownDialogs
import LoomCore
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import Localization
import InAppSettings

extension NewsFeedModel {
    func makeArguments() -> NewsArguments {
        let context = self.context
        let window = context.window
        let showJoinError: (JoinChannelError) -> Void = { error in
            switch error {
            case .inviteRequestSent:
                showModalText(for: window, text: L.chat.sendJoinRequestInfo, title: L.chat.sendJoinRequestTitle)
            default:
                showModalText(for: window, text: L.unscoped.unknownError)
            }
        }

        let service = self.feedService
        let arguments = NewsArguments(context: context, service: service, open: { [weak self] post in
            self?.updateState { current in
                var current = current
                current.selectedPostId = post.messageId
                return current
            }
            post.report(.openPost, service: service)
            AppActions.perform(.newsOpenMessage, context, (post.messageId, post.recommendation(for: post.messageId)))
        }, openPeer: { post in
            post.report(.openChannel, service: service)
            AppActions.perform(.newsOpenPeer, context, (post.peer.id, post.recommendation(for: post.messageId)))
        }, addToChats: { peer in
            _ = showModalProgress(signal: context.engine.peers.joinChannel(peerId: peer.id, hash: nil) |> deliverOnMainQueue, for: window).startStandalone(next: { result in
                if case .joined = result {
                    _ = context.engine.peers.updatePeerMuteSetting(peerId: peer.id, threadId: nil, muteInterval: Int32.max).startStandalone()
                    showModalText(for: window, text: L.news.controllerAddedToChats(peer.displayTitle))
                }
            }, error: showJoinError)
        }, updateNews: { peer, added in
            if added {
                _ = showModalProgress(signal: context.engine.peers.joinChannel(peerId: peer.id, hash: nil, forNews: true) |> deliverOnMainQueue, for: window).startStandalone(next: { result in
                    if case .joined = result {
                        showModalText(for: window, text: L.news.controllerAddedToNews(peer.displayTitle))
                    }
                }, error: showJoinError)
            } else {
                _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peer.id)) |> deliverOnMainQueue).startStandalone(next: { current in
                    if case let .channel(channel)? = current, case .member = channel.participationStatus {
                        return
                    }
                    confirmLockdownDestructiveAction(for: window, title: L.confirm.delete, information: peer.displayTitle, action: L.confirm.delete) { confirmed in
                        if confirmed {
                            _ = context.engine.peers.removePeerChat(peerId: peer.id, reportChatSpam: false).startStandalone()
                            showModalText(for: window, text: L.news.controllerRemovedFromNews(peer.displayTitle))
                        }
                    }
                })
            }
        }, copyLink: { link in
            copyToClipboard(link)
            showModalText(for: window, text: L.share.linkCopied)
        }, toggleInterest: { [weak self] id in
            self?.toggleInterest(id)
        }, performEmptyAction: { [weak self] action in
            self?.performEmptyAction(action)
        }, swipeAction: { [weak self] post, action in
            self?.postSwipeAction(action, post: post)
        }, undoFeedback: { [weak self] post in
            self?.undoFeedback(post)
        }, chooseFeedback: { [weak self] post, choice in
            self?.chooseFeedback(post, choice: choice)
        })
        arguments.recordReadActivity = { [weak self] in self?.trackNewsReading(activity: true) }
        arguments.undoFeedbackMorph = { [weak self] post in self?.undoFeedback(post, appears: false) }
        arguments.hideFromForYou = { [weak self] post in self?.hideFromForYou(post) }
        arguments.expandText = { [weak self] post in
            self?.updateState { value in var state = value; state.expandedText.insert(post.identity); return state }
        }
        arguments.toggleDisplayMode = { [weak self] post in
            self?.updateState { value in
                var state = value
                state.rowModes[post.presentationScope, default: [:]][post.identity] = post.displayMode == .compact ? .expanded : .compact
                return state
            }
        }
        self.arguments = arguments
        return arguments
    }
}
