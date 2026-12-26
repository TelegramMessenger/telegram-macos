import Foundation
import PlatformServices
import SwiftSignalKit
import Postbox
import TelegramTheme
import TelegramContext
import InlineStickerLayer
import TelegramMediaImages
import InputDataUI
import LoomCore
import LoomUI

final class PeerInfoLoomRowsImages: LoomImageSource {
    static let prefix = "peerRows:"
    private static let mapPrefix = prefix + "locationMap:"
    private static let agentIconPrefix = prefix + "agentIcon:"
    let agentIcons = AgentIconDelivery()
    private weak var context: (any AccountContextProtocol)?
    private var inlineStickers: [Int64: (item: InlineStickerItem, textColor: PlatformColor)] = [:]
    private var profileLabelTint: PlatformColor?
    private weak var locationRow: PeerInfoLocationRowItem?
    private let mapImages = LoomMediaImages()

    static func mapName(_ row: PeerInfoLocationRowItem) -> String? {
        row.resource.map { mapPrefix + $0.id.stringRepresentation }
    }

    func update(_ items: [PeerInfoLoomRowsItem]) {
        inlineStickers.removeAll(keepingCapacity: true)
        profileLabelTint = nil
        locationRow = nil
        for item in items {
            if profileLabelTint == nil { profileLabelTint = item.appearance?.label }
            if locationRow == nil { locationRow = item.locationRow }
            context = item.context
            for segments in item.inlineStickerTexts {
                let color = PeerInfoLoomRowsItem.inlineStickerTextColor(segments)
                for sticker in segments.compactMap(\.sticker) {
                    if let emoji = sticker.customEmojiAttribute { inlineStickers[emoji.fileId] = (sticker, color) }
                }
            }
            let channel = item.personalChannelEmoji
            for sticker in channel.items {
                if let emoji = sticker.customEmojiAttribute { inlineStickers[emoji.fileId] = (sticker, channel.color) }
            }
        }
        updateMap()
    }

    func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        guard size.width > 10, size.height > 0, let context, let fileId = Int64(id),
              let sticker = inlineStickers[fileId], let emoji = sticker.item.customEmojiAttribute else { return nil }
        let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                           emoji: emoji, size: size, playPolicy: sticker.item.playPolicy ?? .loop, textColor: sticker.textColor,
                                           isSelected: profileLabelTint != nil && emoji.file?.mimeType == "bundle/jpeg")
        return LoomAnimatedEmoji(layer)
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.mapPrefix) {
            return loadMap(name, size: size, scale: scale, update: update)
        }
        let update = agentIcons.receiver(name, update: update)
        guard name.hasPrefix(Self.agentIconPrefix), let fileId = Int64(name.dropFirst(Self.agentIconPrefix.count)), fileId != 0,
              let emoji = (context as? LoomUIContextProviding)?.loomImages else { update(nil, false); return nil }
        return emoji.loadImage("emoji:\(fileId)", size: size, scale: scale, update: update)
    }

    private func loadMap(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let row = locationRow, name == Self.mapName(row) else { return nil }
        let radius = row.arguments?.corners.topLeft ?? 0
        let options = LoomImageOptions(topLeft: radius, topRight: radius, bottomLeft: radius, bottomRight: radius)
        return mapImages.loadImage(LoomMediaImages.name(String(name.dropFirst(Self.mapPrefix.count))), size: size, scale: scale, options: options, update: update)
    }

    private func updateMap() {
        guard let row = locationRow, let resource = row.resource, let media = row.media else { return }
        let account = row.context.account
        mapImages.update([resource.id.stringRepresentation: LoomMediaImages.Item(media: media, dimensions: row.arguments?.imageSize, signal: { _ in
            chatMapSnapshotImage(account: account, resource: resource)
        })])
    }
}
