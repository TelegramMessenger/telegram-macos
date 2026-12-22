import InputDataUI
import Foundation
import LockdownDialogs
import PlatformServices
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils

extension NewsFeedModel {
    func makeArguments() -> NewsArguments {
        let context = self.context
        let window = context.window
        let service = feedService
        let arguments = NewsArguments(context: context, service: service, open: { [weak self] post in
            self?.updateState { $0.selectedPostId = post.messageId }
            post.report(.openPost, service: service)
            AppActions.perform(.newsOpenMessage, context, (post.messageId, post.recommendation(for: post.messageId), post.translationVisit))
        }, openPeer: { post in
            post.report(.openChannel, service: service)
            AppActions.perform(.newsOpenPeer, context, (post.peer.id, post.recommendation(for: post.messageId), post.translationVisit))
        }, removeFromNews: { peer in
            _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peer.id)) |> deliverOnMainQueue).startStandalone(next: { current in
                if case let .channel(channel)? = current, case .member = channel.participationStatus { return }
                confirmLockdownDestructiveAction(for: window, title: L.confirm.delete, information: peer.displayTitle, action: L.confirm.delete) { confirmed in
                    guard confirmed else { return }
                    _ = context.engine.peers.removePeerChat(peerId: peer.id, reportChatSpam: false).startStandalone()
                    LoomAppUI.toast(L.news.controllerRemovedFromNews(peer.displayTitle), for: window)
                }
            })
        }, copyLink: { link in
            Platform.current.pasteboard.copy(link)
        }, toggleInterest: { [weak self] in self?.toggleInterest($0) },
           performEmptyAction: { [weak self] in self?.performEmptyAction($0) },
           swipeAction: { [weak self] in self?.postSwipeAction($1, post: $0) },
           undoFeedback: { [weak self] in self?.undoFeedback($0) },
           chooseFeedback: { [weak self] in self?.chooseFeedback($0, choice: $1) })
        arguments.recordReadActivity = { [weak self] in self?.trackNewsReading(activity: true) }
        arguments.undoFeedbackMorph = { [weak self] in self?.undoFeedback($0, appears: false) }
        arguments.hideFromForYou = { [weak self] in self?.hideFromForYou($0) }
        arguments.expandText = { [weak self] post in self?.updateState { $0.expandedText.insert(post.identity) } }
        arguments.toggleDisplayMode = { [weak self] post in
            self?.updateState { $0.rowModes[post.presentationScope, default: [:]][post.identity] = post.displayMode.other }
        }
        self.arguments = arguments
        return arguments
    }
}
