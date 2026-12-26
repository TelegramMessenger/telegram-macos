import Foundation
import LoomUI
import TelegramContext
import TelegramCore

public protocol ChatLoomDrawnCardStickerRow: AnyObject {
    func drawnCardSticker(_ token: String) -> ChatLoomDrawnFileStickerLayer.Source?
    func drawnCardVideo(_ token: String) -> (video: TelegramMediaFile, context: any AccountContextProtocol, corners: LoomImageOptions)?
}

extension ChatLoomDrawnCardStickerRow {
    public func drawnCardVideo(_ token: String) -> (video: TelegramMediaFile, context: any AccountContextProtocol, corners: LoomImageOptions)? { nil }
}

extension ChatLoomDrawnCard {
    public static let stickerTokens = ["gift.sticker", "empty.sticker"]
    public static let videoTokens = ["empty.video"]
    public static let suggestedPhotoVideoPrefix = "action.video."

    fileprivate static func parse(_ source: String) -> (key: Int, token: String)? {
        guard source.hasPrefix(sourcePrefix) else { return nil }
        let rest = source.dropFirst(sourcePrefix.count)
        guard let colon = rest.firstIndex(of: ":"), let key = Int(rest[..<colon]) else { return nil }
        return (key, String(rest[rest.index(after: colon)...]))
    }

    private static func layerSource(_ source: String) -> (key: Int, token: String, isVideo: Bool)? {
        guard let (key, token) = parse(source) else { return nil }
        let isVideo = videoTokens.contains { token.hasPrefix($0) }
        guard token == "activity.spinner" || token.hasPrefix(suggestedPhotoVideoPrefix) || isVideo || stickerTokens.contains(where: { token.hasPrefix($0) }) else { return nil }
        return (key, token, isVideo)
    }

    public static func hostsLayer(_ source: String) -> Bool {
        layerSource(source) != nil
    }

    public static func hostedLayer(owner: ChatLoomDrawnRows, source: String) -> LoomHostedLayer? {
        guard let (key, token, isVideo) = layerSource(source),
              let families = owner.registration(for: key)?.families,
              !families.isDisjoint(with: .cards) else { return nil }
        if token == "activity.spinner" || token.hasPrefix(suggestedPhotoVideoPrefix) {
            let item = { [weak owner] in owner?.rowItem?(key) }
            return ChatLoomDrawnActivityMedia.layer(token: token, item: item) ?? ChatLoomDrawnActionMedia.layer(token: token, item: item)
        }
        guard let row = owner.rowItem?(key) as? ChatLoomDrawnCardStickerRow else { return nil }
        if isVideo {
            guard let video = row.drawnCardVideo(token) else { return nil }
            return ChatLoomDrawnWebpageLiveLayer(standalone: video.video, context: video.context, corners: video.corners)
        }
        return ChatLoomDrawnFileStickerLayer { [weak owner] in
            (owner?.rowItem?(key) as? ChatLoomDrawnCardStickerRow)?.drawnCardSticker(token)
        }
    }

    public static func mediaControl(owner: ChatLoomDrawnRows, source: String, size: CGSize) -> LoomNativeControl? {
        guard let (key, token) = parse(source), token == "activity.blackHole",
              let families = owner.registration(for: key)?.families, !families.isDisjoint(with: .cards) else { return nil }
        return ChatLoomDrawnActivityMedia.control(token: token, item: { [weak owner] in owner?.rowItem?(key) }, size: size)
    }
}
