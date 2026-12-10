import AppKit
import ChatHistoryModel
import LoomUI
import Postbox
import HostedRows
import TGUIKit
import TelegramContext

enum ChatLoomDrawnRegionActions {
    @discardableResult
    static func perform(_ region: ChatLoomTextBubble.Region, target: ChatLoomDrawnRowTarget, local: CGPoint, root: LoomView) -> Bool {
        if let run = target.textRuns.last(where: { $0.region == region && $0.frame.contains(local) }) {
            return run.perform(item: target.item, window: root.window as? Window)
        }
        if region == .reply, let reply = target.item.compactReply {
            ChatCompactReply.activate(target.item, model: reply.model)
            return true
        }
        if region == .replyInfo, let summary = target.item.compactReply?.model as? SummarizeReplyModel {
            summary.showInfo()
            return true
        }
        if region == .forwardPhoto, let message = target.item.message, let peer = message.forwardInfo?.author {
            target.item.chatInteraction.openInfoFromMessage(peer.id, false, nil, nil, message: message)
            return true
        }
        if region == .forwardName, let forward = target.item.message?.forwardInfo, ChatCompactForward.isHidden(forward),
           let frame = target.regions.last(where: { $0.region == .forwardName && $0.frame.contains(local) })?.frame {
            ChatCompactForward.showHiddenName(for: root, frame: frame.offsetBy(dx: target.row.minX + target.dx, dy: target.row.minY))
            return true
        }
        if region == .psa, let type = target.item.message?.forwardInfo?.psaType,
           let frame = target.regions.last(where: { $0.region == .psa && $0.frame.contains(local) })?.frame {
            ChatCompactForward.showPsa(type, for: root, frame: frame.offsetBy(dx: target.row.minX + target.dx, dy: target.row.minY))
            return true
        }
        if region == .adminBadge {
            let badge = target.regions.last(where: { $0.region == .adminBadge && $0.frame.contains(local) })?.frame
            let rect = badge?.offsetBy(dx: target.row.minX + target.dx, dy: target.row.minY)
            return ChatCompactChrome.badgeInteraction(target.item, morphSource: { [weak root] in
                guard let root, let rect else { return nil }
                return ChatLoomDrawnRowActions.morphProxy(root: root, rect: rect)
            })
        }
        if region == .media, let sticker = target.item as? ChatCompactStickerItem, sticker.staticSticker != nil {
            return sticker.activateMedia()
        }
        if let card = target.item as? ChatCompactCardItem, card.perform(region) { return true }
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
        if region == .effect, target.item.historyMessageEffect != nil {
            target.item.playHistoryMessageEffect()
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
        if let row = target.item as? any ChatCompactListRow, row.listChrome != nil, let message = row.message {
            if region == .avatar, let peer = row.peer {
                if row.entry.additionalData.authorStoryStats != nil {
                    row.chatInteraction.openChatPeerStories(message.id, peer.id, nil)
                } else {
                    row.openInfo()
                }
                return true
            }
            if region == .share, row.isSharable {
                ChatHistoryRowActions.share(message, interaction: row.chatInteraction)
                return true
            }
        }
        if let text = target.item as? ChatCompactTextItem, text.perform(region) { return true }
        return ChatLoomDrawnRowActions.chrome(region, target: target, local: local, root: root)
    }

    static func showMenu(target: ChatLoomDrawnRowTarget, local: CGPoint, event: NSEvent, root: LoomView) -> Bool {
        if target.region(at: local) == .avatar, let compact = target.item as? ChatCompactStickerLocationRow,
           let peer = compact.peer, let menu = ChatAvatarContextMenu.photoContextMenu(compact, peer: peer, setOpenProgress: { _ in })() {
            AppMenu.show(menu: menu, event: event, for: root)
            return true
        }
        if target.region(at: local) == .avatar, let row = target.item as? any ChatCompactListRow,
           let peer = row.peer, let menu = ChatAvatarContextMenu.photoContextMenu(row, peer: peer, setOpenProgress: { _ in })() {
            AppMenu.show(menu: menu, event: event, for: root)
            return true
        }
        return false
    }

    static func activateAnchor(target: ChatLoomDrawnRowTarget, local: CGPoint, pressed: CGPoint, clickCount: Int, root: LoomView? = nil, host: ChatLoomDrawnRowHost? = nil) -> Bool {
        let anchors = target.anchors.filter { !ChatLoomDrawnScrub.isScrubbable($0.id) }
        guard clickCount == 1, let anchor = anchors.last(where: { $0.frame.contains(local) }),
              anchors.last(where: { $0.frame.contains(pressed) })?.id == anchor.id else { return false }
        if let card = target.item as? ChatCompactCardItem {
            let rect = anchor.frame.offsetBy(dx: target.row.minX + target.dx, dy: target.row.minY)
            return card.activate(anchor.id, morph: { [weak root] in
                root.flatMap { ChatLoomDrawnRowActions.morphProxy(root: $0, rect: rect) }
            })
        }
        if let media = target.item as? ChatCompactMediaItem {
            return media.activate(anchor.id)
        }
        if let attachment = target.item as? ChatCompactAttachmentItem {
            return attachment.activate(anchor.id)
        }
        if let text = target.item as? ChatCompactTextItem {
            let rect = anchor.frame.offsetBy(dx: target.row.minX + target.dx, dy: target.row.minY)
            if anchor.id.hasPrefix("richtext:media:") {
                let progress = CGRect(x: anchor.frame.midX - 20, y: anchor.frame.midY - 20, width: 40, height: 40)
                if progress.contains(local), progress.contains(pressed) {
                    return text.activate("richtext:transfer:" + anchor.id.dropFirst("richtext:media:".count))
                }
            }
            return text.activate(anchor.id, morph: { [weak root] in
                root.flatMap { ChatLoomDrawnRowActions.morphProxy(root: $0, rect: rect) }
            })
        }
        return false
    }

    static func fragmentAdMenuItem(target: ChatLoomDrawnRowTarget, local: CGPoint) -> HostedRowItem? {
        guard let anchor = target.anchors.last(where: { $0.frame.contains(local) && !ChatLoomDrawnScrub.isScrubbable($0.id) }),
              anchor.id == "webpage:adMore" else { return nil }
        if let card = target.item as? ChatCompactCardItem, card.message?.adAttribute?.canReport == true { return card }
        return nil
    }

    static func scrubAnchor(target: ChatLoomDrawnRowTarget, local: CGPoint) -> (id: String, frame: CGRect)? {
        target.anchors.last(where: { ChatLoomDrawnScrub.isScrubbable($0.id) && $0.frame.contains(local) })
    }
}

extension ChatLoomDrawnText.Role {
    init(_ role: ChatLoomDrawnRowChrome.DrawnText.Role) {
        switch role {
        case .name: self = .name
        case .forward: self = .forward
        case .badge: self = .badge
        case .time: self = .time
        case .other: self = .other
        }
    }
}

extension ChatLoomTextBubble {
    static func drawnTexts(body: Text?, time: Text?, stamp: CGRect, parts: [Part], richTexts: [ChatLoomDrawnText],
                           chrome: ChatLoomDrawnRowChrome?) -> [ChatLoomDrawnText] {
        var texts: [ChatLoomDrawnText] = []
        for part in parts {
            let frame = CGRect(origin: part.text.origin, size: part.text.drawingSize)
            switch part.suffix {
            case "n": texts.append(ChatLoomDrawnText(frame: frame, layout: part.text.layout, role: .name, selectable: false))
            case "b": texts.append(ChatLoomDrawnText(frame: frame, layout: part.text.layout, role: .badge, selectable: false))
            case "f": texts.append(ChatLoomDrawnText(frame: frame, layout: part.text.layout, role: .forward, selectable: false))
            default: break
            }
        }
        let chromeTexts = chrome?.texts ?? []
        texts += chromeTexts.filter { $0.role != .time }.map { ChatLoomDrawnText(frame: $0.frame, layout: $0.layout, role: .init($0.role), selectable: $0.selectable) }
        if let body {
            let bodyIsRichPlaceholder = (body.layout as? TextViewLayout).flatMap(ChatLoomDrawnRichTextHost.entry) != nil
            texts.append(ChatLoomDrawnText(frame: CGRect(origin: body.origin, size: body.drawingSize), layout: body.layout, role: .body, selectable: !bodyIsRichPlaceholder))
        }
        for part in parts where part.suffix.hasPrefix("t") {
            texts.append(ChatLoomDrawnText(frame: CGRect(origin: part.text.origin, size: part.text.drawingSize), layout: part.text.layout, role: .body))
        }
        texts += richTexts
        if let date = chromeTexts.last(where: { $0.role == .time }) {
            texts.append(ChatLoomDrawnText(frame: date.frame, layout: date.layout, role: .time, selectable: false))
        } else if let time {
            texts.append(ChatLoomDrawnText(frame: stamp, layout: time.layout, role: .time, selectable: false))
        }
        return texts
    }
}

extension ChatLoomDrawnRows {
    func imageChain(context: any AccountContextProtocol, base: LoomImageSource?) -> LoomImageSource? {
        var source: LoomImageSource? = images.chrome.attach(fallback: base)
        source = inlineEmoji.attach(context: context, fallback: source)
        let service = ChatLoomDrawnServiceAssets(owner: self, fallback: source)
        serviceState.assets = service
        source = visual.attach(fallback: service)
        if let audio = ChatLoomDrawnAudioLive.live(for: self) { source = audio.images.attach(fallback: source) }
        return source
    }
}
