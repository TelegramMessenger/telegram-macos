import FeatureNavigation
import InputDataUI
import Foundation
import PlatformServices
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import LoomUI
import HostedRows
import FoundationUtils

enum ChatLoomDrawnRegionActions {
    @discardableResult
    static func perform(_ region: ChatLoomTextBubble.Region, target: ChatLoomDrawnRowTarget, local: CGPoint, root: any LoomPageView, host: ChatLoomHistoryList? = nil) -> Bool {
        if region == .share, let message = target.item.firstMessage {
            let interaction = target.item.chatInteraction
            if interaction.showsPinnedMessageSource {
                interaction.showPinnedMessage(message.id)
                return true
            }
            let source = (target.item as? ChatCompactTextItem)?.chrome.source
                ?? (target.item as? ChatCompactCardItem)?.chrome.source
                ?? (target.item as? ChatCompactMediaChromeRow)?.mediaChrome?.source
            if let source {
                if message.id.peerId == repliesPeerId, let thread = message.replyAttribute?.threadMessageId {
                    interaction.openReplyThread(thread, false, true, .comments(origin: source))
                } else {
                    interaction.openInfo(source.peerId, true, source, nil)
                }
                return true
            }
        }
        if let run = target.textRuns.last(where: { $0.region == region && $0.frame.contains(local) }) {
            return run.perform(item: target.item, window: root.hostWindow)
        }
        if region == .reply, let reply = target.item.compactReply {
            ChatCompactReply.activate(target.item, model: reply.model)
            return true
        }
        if region == .replyInfo, target.item.compactReply?.model is SummarizeReplyModel {
            target.item.context.openFeaturePage("cocoon")
            return true
        }
        if region == .forwardPhoto, let message = target.item.message, let peer = message.forwardInfo?.author {
            target.item.chatInteraction.openInfoFromMessage(peer.id, false, nil, nil, message: message)
            return true
        }
        if region == .forwardName, let forward = target.item.message?.forwardInfo, ChatCompactForward.isHidden(forward),
           let frame = target.regions.last(where: { $0.region == .forwardName && $0.frame.contains(local) })?.frame {
            ChatCompactForward.showHiddenName(for: root, frame: target.rootRect(frame))
            return true
        }
        if region == .psa, let type = target.item.message?.forwardInfo?.psaType,
           let frame = target.regions.last(where: { $0.region == .psa && $0.frame.contains(local) })?.frame {
            ChatCompactForward.showPsa(type, for: root, frame: target.rootRect(frame))
            return true
        }
        if region == .boost {
            target.item.chatInteraction.boostToUnrestrict(.basic)
            return true
        }
        if region == .adminBadge {
            let morph = morphRegion(target: target, root: root, host: host) { current in
                current.regions.last(where: { $0.region == .adminBadge })?.frame
            }
            return ChatCompactChrome.badgeInteraction(target.item, morphRegion: morph)
        }
        if region == .media, let sticker = target.item as? ChatCompactStickerItem {
            return sticker.activateMedia()
        }
        if region == .comments {
            let comments = (target.item as? ChatCompactCardItem)?.chrome.comments ?? (target.item as? ChatCompactTextItem)?.chrome.comments
            if ChatCompactChrome.openComments(comments, interaction: target.item.chatInteraction) {
                return true
            }
        }
        if region == .verification, let item = target.item as? any ChatCompactVerifiedRow {
            return item.openVerification()
        }
        if region == .status, let item = target.item as? any ChatFloatingAvatarRow {
            item.openInfo()
            return true
        }
        if region == .senderName, let item = target.item as? ChatCompactMediaChromeRow, item.mediaChrome?.header != nil {
            item.openInfo()
            return true
        }
        if region == .share, let item = target.item as? ChatCompactMediaChromeRow { return item.shareCompactMedia() }
        if region == .comments || region == .commentsOverlay, let item = target.item as? ChatCompactMediaChromeRow, item.openCompactComments() { return true }
        if region == .effect, target.item.entry.additionalData.messageEffect != nil {
            if let message = target.item.message {
                target.item.chatInteraction.runPremiumScreenEffect(message, target.item.isBubbled && target.item.isIncoming, false)
            }
            return true
        }
        if region == .avatar, let compact = target.item as? ChatCompactStickerLocationRow {
            if compact.entry.additionalData.authorStoryStats != nil, let peer = compact.peer {
                compact.chatInteraction.openChatPeerStories(compact.parent.id, peer.id, nil)
            } else {
                compact.openInfo()
            }
            return true
        }
        if region == .avatar, let row = target.item as? any ChatCompactListRow, row.listChrome != nil,
           let message = row.message, let peer = row.peer {
            if row.entry.additionalData.authorStoryStats != nil {
                row.chatInteraction.openChatPeerStories(message.id, peer.id, nil)
            } else {
                row.openInfo()
            }
            return true
        }
        return ChatLoomDrawnRowActions.chrome(region, target: target, local: local, root: root)
    }

    static func showMenu(target: ChatLoomDrawnRowTarget, local: CGPoint, event: PlatformInputEvent, root: any LoomPageView) -> Bool {
        guard target.region(at: local) == .avatar else { return false }
        let menu: LoomMenuHost?
        if let compact = target.item as? ChatCompactStickerLocationRow, let peer = compact.peer {
            menu = ChatAvatarContextMenu.photoContextMenu(compact, peer: .init(peer), setOpenProgress: { _ in })()
        } else if let row = target.item as? any ChatCompactListRow, let peer = row.peer {
            menu = ChatAvatarContextMenu.photoContextMenu(row, peer: .init(peer), setOpenProgress: { _ in })()
        } else {
            return false
        }
        guard let menu else { return false }
        LoomMenuHost.present(menu, event: event, for: root)
        return true
    }

    static func activateAnchor(target: ChatLoomDrawnRowTarget, local: CGPoint, pressed: CGPoint, clickCount: Int, root: (any LoomPageView)? = nil, host: ChatLoomHistoryList? = nil) -> Bool {
        let anchors = target.anchors.filter { !ChatLoomDrawnScrub.isScrubbable($0.id) }
        guard clickCount == 1, let anchor = anchors.last(where: { $0.frame.contains(local) }),
              anchors.last(where: { $0.frame.contains(pressed) })?.id == anchor.id else { return false }
        if let card = target.item as? ChatCompactCardItem {
            return card.activate(anchor.id, morph: anchorMorphRegion(anchor.id, target: target, root: root, host: host))
        }
        if let media = target.item as? ChatCompactMediaChromeRow {
            return media.activate(anchor.id)
        }
        if let text = target.item as? ChatCompactTextItem {
            if anchor.id.hasPrefix("richtext:media:") {
                let progress = CGRect(x: anchor.frame.midX - 20, y: anchor.frame.midY - 20, width: 40, height: 40)
                if progress.contains(local), progress.contains(pressed) {
                    return text.activate("richtext:transfer:" + anchor.id.dropFirst("richtext:media:".count))
                }
            }
            return text.activate(anchor.id, morph: anchorMorphRegion(anchor.id, target: target, root: root, host: host))
        }
        return false
    }

    private static func anchorMorphRegion(_ id: String, target: ChatLoomDrawnRowTarget, root: (any LoomPageView)?, host: ChatLoomHistoryList?) -> (() -> ModalMorphRegion?)? {
        morphRegion(target: target, root: root, host: host) { current in
            current.anchors.last(where: { $0.id == id })?.frame
        }
    }

    private static func morphRegion(target: ChatLoomDrawnRowTarget, root: (any LoomPageView)?, host: ChatLoomHistoryList?,
                                    frame: @escaping (ChatLoomDrawnRowTarget) -> CGRect?) -> (() -> ModalMorphRegion?)? {
        guard let root, let host else { return nil }
        let key = target.key
        let stableId = target.item.stableId
        return { [weak root, weak host] in
            guard let root, let current = host?.drawnTarget(key: key), current.item.stableId == stableId,
                  let frame = frame(current) else { return nil }
            let rect = current.rootRect(frame)
            guard rect.width >= 1, rect.height >= 1, (root as PlatformHost).bounds.intersects(rect) else { return nil }
            return ModalMorphRegion(view: root, rect: rect)
        }
    }

    static func fragmentAdMenuItem(target: ChatLoomDrawnRowTarget, local: CGPoint) -> HostedRowItem? {
        guard let anchor = target.anchors.last(where: { $0.frame.contains(local) && !ChatLoomDrawnScrub.isScrubbable($0.id) }),
              anchor.id == "webpage:adMore" else { return nil }
        if let card = target.item as? ChatCompactCardItem, card.message?.adAttribute?.canReport == true { return card }
        return nil
    }
}
