import Foundation
import LoomUI

extension ChatLoomDrawnCard {
    static let suggestedPhotoVideoPrefix = "action.video."

    private static func parse(_ source: String) -> (key: Int, token: Substring)? {
        guard source.hasPrefix(sourcePrefix) else { return nil }
        let rest = source.dropFirst(sourcePrefix.count)
        guard let colon = rest.firstIndex(of: ":"), let key = Int(rest[..<colon]) else { return nil }
        return (key, rest[rest.index(after: colon)...])
    }

    static func hostsLayer(_ source: String) -> Bool {
        parse(source)?.token.hasPrefix(suggestedPhotoVideoPrefix) == true
    }

    static func hostedLayer(owner: ChatLoomDrawnRows, source: String) -> LoomHostedLayer? {
        guard let (key, token) = parse(source), token.hasPrefix(suggestedPhotoVideoPrefix),
              let families = owner.registration(for: key)?.families,
              !families.isDisjoint(with: .cards) else { return nil }
        let item = { [weak owner] in owner?.rowItem?(key) }
        return ChatLoomDrawnActionMedia.layer(token: String(token), item: item)
    }

    static func mediaControl(owner: ChatLoomDrawnRows, source: String, size: CGSize) -> LoomNativeControl? {
        guard let (key, token) = parse(source), token == "activity.blackHole",
              let families = owner.registration(for: key)?.families, !families.isDisjoint(with: .cards),
              owner.rowItem?(key) is ChatCompactActivityItem else { return nil }
        return ChatLoomDrawnActivityBlackHole(item: { [weak owner] in owner?.rowItem?(key) }, size: size)
    }
}
