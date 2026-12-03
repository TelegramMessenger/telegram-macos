import Cocoa
import ExternalVideoUtils
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

extension ChatLoomDrawnWebpage {
    static func addArticleStatus(_ layout: WPArticleLayout, image: TelegramMediaImage, frame: CGRect, token: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let item = chrome.rowItem,
              let representation = image.representationForDisplayAtSize(PixelDimensions(1280, 1280)) else { return true }
        let status = ChatLoomDrawnRichStatus.snapshot("article:\(token):\(representation.resource.id.stringRepresentation)", item: item, local: articleLocal) {
            layout.context.account.postbox.mediaBox.resourceStatus(representation.resource, approximateSynchronousValue: false)
                |> map { ChatLoomDrawnRichSnapshot(articleStatus($0)) }
        }
        let spinner = ExternalVideoLoader.isPlayable(layout.content) && ChatLoomDrawnRichStatus.snapshot("article:video:\(token)", item: item) {
            sharedVideoLoader.status(for: layout.content)
                |> map { status in
                    if case .fetching? = status { return ChatLoomDrawnRichSnapshot(.Fetching(isActive: true, progress: 0)) }
                    return ChatLoomDrawnRichSnapshot(.Local)
                }
                |> `catch` { _ in .single(ChatLoomDrawnRichSnapshot(.Local)) }
        }.map {
            if case .Fetching = $0.status { return true }
            return false
        } == true

        if let status = status?.status {
            let diameter = ChatLoomDrawnRichMediaStatus.diameter
            let rect = frame.focus(CGSize(width: diameter, height: diameter)).offsetBy(dx: frame.minX, dy: frame.minY)
            switch status {
            case .Remote, .Fetching, .Paused:
                guard let radial = articleRadial(status) else { return false }
                guard chrome.element(ChatLoomDrawnRichMediaStatus.dark(articleStatusID, radial, frame: rect)) else { return false }
            case .Local:
                if !spinner, layout.isFullImageSize, let icon = ExternalVideoLoader.playIcon(layout.content) {
                    let iconFrame = frame.focus(icon.backingSize).offsetBy(dx: frame.minX, dy: frame.minY)
                    guard chrome.element(ChatLoomDrawnGeneratedImages.element("wpPlay", icon, iconFrame)) else { return false }
                }
            }
        }
        if spinner {
            let rect = frame.focus(CGSize(width: 25, height: 25)).offsetBy(dx: frame.minX, dy: frame.minY)
            var element = ChatLoomDrawnElement.rect("wpExternalProgress", rect, color: theme.colors.accent)
            element.custom = "pollSpinner"
            element.overlay = true
            return chrome.element(element)
        }
        return true
    }

    private static let articleStatusID = "wpStatus"

    private static let articleLocal = ChatLoomDrawnRichStatus.Local(id: articleStatusID) { snapshot in
        articleRadial(snapshot.status).map { .record(LoomRecord(["st": .string($0.state), "p": .double(Double($0.progress))])) }
    }

    private static func articleRadial(_ status: MediaResourceStatus) -> ChatLoomDrawnRichMediaStatus.Radial? {
        switch status {
        case .Remote: return .init(state: "remote", progress: 0)
        case .Fetching, .Paused: return .init(state: "fetching", progress: 0.3)
        case .Local: return nil
        }
    }

    private static func articleStatus(_ status: MediaResourceStatus) -> MediaResourceStatus {
        switch status {
        case .Local: return .Local
        case .Remote: return .Remote(progress: 0)
        case .Fetching, .Paused: return .Fetching(isActive: true, progress: 0)
        }
    }

    static func staticSticker(_ file: TelegramMediaFile, id: String, frame: CGRect, account: Account, small: Bool) -> ChatLoomDrawnElement {
        let dimensions = file.dimensions?.size.aspectFitted(frame.size) ?? frame.size
        let reference = stickerPackFileReference(file)
        let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: dimensions, boundingSize: frame.size, intrinsicInsets: NSEdgeInsets())
        let name = store("\(imagePrefix)sticker:\(file.resource.id.stringRepresentation):\(argumentsToken(arguments))", .transform(signal: { scale in
            chatMessageSticker(postbox: account.postbox, file: reference, small: small, scale: scale, fetched: true)
        }, arguments: arguments))
        return .source(id, name, frame, mode: "stretch")
    }

    static func addStickerPreview(_ layout: WPArticleLayout, frame: CGRect, token: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        if let id = layout.aiTextStyleEmojiFileId {
            let rect = CGRect(origin: frame.origin, size: CGSize(width: 50, height: 50))
            return chrome.element(.media("wpStyleEmoji", kind: "wp", argument: "emoji.\(token)~\(id)", rect))
        }
        let multiple = layout.stickerFiles.count > 1
        let side: CGFloat = multiple ? 20 : 50
        for (index, file) in layout.stickerFiles.enumerated() {
            let frame = CGRect(x: frame.minX + CGFloat(index % 2) * (side + 10),
                               y: frame.minY + CGFloat(index / 2) * (side + 10), width: side, height: side)
            let id = "wpTile.\(file.fileId.id).\(index)"
            let element: ChatLoomDrawnElement
            if file.mimeType == "image/webp", !file.isAnimatedSticker, !file.isVideoSticker, !file.isWebm {
                element = staticSticker(file, id: id, frame: frame, account: layout.context.account, small: false)
            } else {
                element = .media(id, kind: "wp", argument: "tile.\(token)~\(index)", frame)
            }
            guard chrome.element(element) else { return false }
        }
        return true
    }

    static func auctionTimeout(_ attribute: TelegramMediaWebpageGiftAuctionAttribute, timestamp: Int32) -> ChatLoomDrawnCountdown.Reading {
        if let start = attribute.gift.generic?.auctionStartDate, start > timestamp {
            return .init(text: L.starGift.auctionStartsIn(timerText(Int(start - timestamp))), live: true)
        }
        if attribute.endDate > timestamp {
            return .init(text: timerText(Int(attribute.endDate - timestamp)), live: true)
        }
        return .init(text: L.chat.linkPreviewAuctionFinished, live: false)
    }

    static func addAuction(_ layout: WPArticleLayout, attribute: TelegramMediaWebpageGiftAuctionAttribute, frame: CGRect, token: String,
                           to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let gift = attribute.gift.generic
        let filters = theme.contentFilter
        if let background = gift?.background {
            let colors = [background.edgeColor, background.centerColor].map { filters.apply(NSColor(UInt32($0))) }
            var element = ChatLoomDrawnElement.rect("wpAuctionBackground", frame, color: .clear, radius: 10)
            element.custom = "wpAuctionBackground"
            element.extra = ["colors": .list(colors.map { .string(ChatLoomTextBubble.color($0)) })]
            if let particle = ChatLoomDrawnWebpageMedia.icon("wpAuctionParticle", {
                TelegramThemeHooks.shared.image(.starReactionParticle).precomposed(.white)
            }) {
                element.extra["star"] = .string(ChatLoomDrawnGeneratedImages.name(particle))
            }
            guard chrome.element(element) else { return false }
        }

        let timeout = auctionTimeout(attribute, timestamp: layout.context.timestamp).text
        if let item = chrome.rowItem {
            ChatLoomDrawnCountdown.watch(item, id: "wpAuctionTime") { [weak layout] in
                layout.map { auctionTimeout(attribute, timestamp: $0.context.timestamp) }
            }
        }
        let font = NSFont.normal(.small)
        let timeoutLayout = TextViewLayout(.initialize(string: timeout, color: .white, font: font), alignment: .center)
        timeoutLayout.measure(width: .greatestFiniteMagnitude)
        let pill = CGRect(x: frame.minX + 5, y: frame.minY + 5, width: timeoutLayout.layoutSize.width + 8, height: timeoutLayout.layoutSize.height + 4)
        var label = ChatLoomDrawnElement.rect("wpAuctionTime", pill, color: .blackTransparent, radius: pill.height / 2)
        label.custom = "wpAuctionTime"
        label.extra = ["title": .string(timeout), "fs": .double(font.pointSize)]
        label.overlay = true
        guard chrome.element(label) else { return false }

        if let file = gift?.file {
            let side: CGFloat = 60
            let tile = frame.focus(CGSize(width: side, height: side)).offsetBy(dx: frame.minX, dy: frame.minY)
            let element: ChatLoomDrawnElement
            if file.mimeType == "image/webp", !file.isAnimatedSticker, !file.isVideoSticker, !file.isWebm {
                element = staticSticker(file, id: "wpAuctionPrize", frame: tile, account: layout.context.account, small: false)
            } else {
                element = .media("wpAuctionPrize", kind: "wp", argument: "prize.\(token)~\(file.fileId.id)", tile)
            }
            guard chrome.element(element) else { return false }
        }

        let text = NSMutableAttributedString()
        text.append(string: gift?.title ?? "", color: NSColor.white, font: .medium(.text))
        text.append(string: "\n")
        let availability = gift?.soldOut != nil ? L.chat.linkPreviewAuctionSoldOut
            : L.gifting.starGiftBadgeRemaining(Int(gift?.availability?.remains ?? 0))
        text.append(string: availability, color: NSColor.white.withAlphaComponent(0.7), font: .normal(.small))
        let info = TextViewLayout(text, alignment: .center)
        info.measure(width: .greatestFiniteMagnitude)
        return chrome.add("wpAuctionInfo", info, at: CGPoint(x: frame.midX - round(info.layoutSize.width / 2),
                                                             y: frame.maxY - 10 - info.layoutSize.height)) != nil
    }
}
