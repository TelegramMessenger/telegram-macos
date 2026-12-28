import Foundation
import LoomUI

extension ChatLoomDrawnCard {
    static let suggestedPhotoVideoPrefix = "action.video."

    fileprivate static func parse(_ source: String) -> (key: Int, token: String)? {
        guard source.hasPrefix(sourcePrefix) else { return nil }
        let rest = source.dropFirst(sourcePrefix.count)
        guard let colon = rest.firstIndex(of: ":"), let key = Int(rest[..<colon]) else { return nil }
        return (key, String(rest[rest.index(after: colon)...]))
    }

    private static func layerSource(_ source: String) -> (key: Int, token: String)? {
        guard let (key, token) = parse(source),
              token == "activity.spinner" || token.hasPrefix(suggestedPhotoVideoPrefix) || token.hasPrefix("gift.sticker") else { return nil }
        return (key, token)
    }

    static func hostsLayer(_ source: String) -> Bool {
        layerSource(source) != nil
    }

    static func hostedLayer(owner: ChatLoomDrawnRows, source: String) -> LoomHostedLayer? {
        guard let (key, token) = layerSource(source),
              let families = owner.registration(for: key)?.families,
              !families.isDisjoint(with: .cards) else { return nil }
        if token == "activity.spinner" || token.hasPrefix(suggestedPhotoVideoPrefix) {
            let item = { [weak owner] in owner?.rowItem?(key) }
            return ChatLoomDrawnActivityMedia.layer(token: token, item: item) ?? ChatLoomDrawnActionMedia.layer(token: token, item: item)
        }
        guard owner.rowItem?(key) is ChatCompactServiceCardItem else { return nil }
        return ChatLoomDrawnFileStickerLayer { [weak owner] in
            (owner?.rowItem?(key) as? ChatCompactServiceCardItem)?.drawnCardSticker(token)
        }
    }

    static func mediaControl(owner: ChatLoomDrawnRows, source: String, size: CGSize) -> LoomNativeControl? {
        guard let (key, token) = parse(source), token == "activity.blackHole",
              let families = owner.registration(for: key)?.families, !families.isDisjoint(with: .cards) else { return nil }
        return ChatLoomDrawnActivityMedia.control(token: token, item: { [weak owner] in owner?.rowItem?(key) }, size: size)
    }
}
