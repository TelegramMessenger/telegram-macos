import Foundation
import PeerInfoLayout
import PlatformServices
import SwiftSignalKit
import Postbox
import TelegramTheme
import TelegramContext
import InlineStickerLayer
import TelegramUtils
import TelegramMediaImages
import InputDataUI
import LoomCore
import LoomUI

final class PeerInfoLoomRowsImages: LoomImageSource {
    static let prefix = "peerRows:"
    private static let mapPrefix = prefix + "locationMap:"
    private static let locationPinPrefix = prefix + "locationPin:"
    private static let balancePrefix = prefix + "balance:"
    static let communityNext = prefix + "communityNext"
    let agentIcons = AgentIconDelivery()
    private var themeKey: ObjectIdentifier?
    private var actionImages: [String: LoomPixelImage] = [:]
    private var cache: [String: LoomPixelImage] = [:]
    private static let shared = Atomic<(accent: String, images: [String: LoomPixelImage])>(value: ("", [:]))
    private weak var context: (any AccountContextProtocol)?
    private var inlineStickers: [Int64: (item: InlineStickerItem, textColor: PlatformColor)] = [:]
    private var profileLabelTint: PlatformColor?
    private weak var locationRow: PeerInfoLocationRowItem?
    private let mapImages = LoomMediaImages()

    static func mapName(_ row: PeerInfoLocationRowItem) -> String? {
        row.resource.map { mapPrefix + $0.id.stringRepresentation }
    }

    static func locationPinName() -> String {
        let colors = theme.colors
        return locationPinPrefix + PeerInfoLoomRowsItem.hex(colors.accentIcon) + ":" + PeerInfoLoomRowsItem.hex(colors.underSelectedColor)
    }

    static func hoursName(revealed: Bool, tint: PlatformColor?) -> String {
        let direction = revealed ? "hoursUp" : "hoursDown"
        return prefix + direction + "." + (tint.map(PeerInfoLoomRowsItem.hex) ?? "theme")
    }

    static let agentIconPrefix = prefix + "agentIcon:"

    static func agentIconName(_ provider: LoomRecord, width: CGFloat) -> String {
        agentIconPrefix + "\(provider["icon"]?.asString ?? "0"):\(Int(width)):" + PeerInfoLoomRowsItem.hex(theme.colors.accent) + ":" + (provider["title"]?.asString ?? "")
    }

    static func actionName(_ id: Int) -> String {
        prefix + "action:\(id):" + PeerInfoLoomRowsItem.hex(theme.colors.accent)
    }

    static let rasterMarker = "@window"

    func drawsRowThumbInWindowSpace(_ name: String) -> Bool {
        name.hasSuffix(Self.rasterMarker)
    }

    func update(_ items: [PeerInfoLoomRowsItem]) {
        let currentTheme = ObjectIdentifier(theme)
        if themeKey != currentTheme { themeKey = currentTheme; cache.removeAll() }
        actionImages.removeAll(keepingCapacity: true)
        inlineStickers.removeAll(keepingCapacity: true)
        profileLabelTint = nil
        locationRow = nil
        for item in items {
            for (index, id) in item.legacyActionIds.enumerated() {
                guard let row = item.rows[index] as? PeerInfoActionRowItem else { continue }
                if case let .balance(parts) = row.type { for part in parts { actionImages[part.imageName] = part.currency.icon.cgImage } }
                if let icon = row.icon { actionImages[Self.actionName(id)] = icon }
            }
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
        if name == Self.communityNext {
            update(theme.icons[.generalNext], false)
            return nil
        }
        if name.hasPrefix(Self.mapPrefix) {
            return loadMap(name, size: size, scale: scale, update: update)
        }
        if name.hasPrefix(Self.locationPinPrefix) {
            update(theme.icons[.locationPin], false)
            return nil
        }
        if name.hasPrefix(Self.agentIconPrefix) {
            return loadAgentIcon(name, size: size, scale: scale, update: agentIcons.receiver(name, update: update))
        }
        if name.hasPrefix(Self.balancePrefix) {
            update(actionImages[name], false)
            return nil
        }
        if name.hasSuffix(Self.rasterMarker), let image = actionImages[String(name.dropLast(Self.rasterMarker.count))] {
            update(Self.upright(image), false)
            return nil
        }
        if let image = actionImages[name] {
            update(Self.upright(image), false)
            return nil
        }
        let key = String(name.dropFirst(Self.prefix.count))
        if key.hasPrefix("hours") {
            let parts = key.split(separator: ".")
            if parts.count == 2 {
                let revealed = parts[0] == "hoursUp"
                let arrow = revealed ? theme.icons[.general_chevron_up] : theme.icons[.general_chevron_down]
                if parts[1] != "theme", let color = profileLabelTint {
                    update(TelegramThemeHooks.shared.image(.iconHorizontalChevron).precomposed(color, flipVertical: revealed, scale: scale), false)
                } else {
                    update(arrow, false)
                }
            }
            return nil
        }
        if let cached = cache[name] {
            update(cached, false)
            return nil
        }
        let image = Self.image(key)
        cache[name] = image
        update(image, false)
        return nil
    }

    static func upright(_ image: LoomPixelImage) -> LoomPixelImage? {
        let source = PlatformImage(image)
        guard let pixels = source.pixels else { return image }
        let rows = PeerInfoPixelRows.reversed(pixels.premultipliedRGBA, rowBytes: source.width * 4)
        return PlatformImage(width: source.width, height: source.height, pixels: PlatformPixels(premultipliedRGBA: rows, colorSpace: pixels.colorSpace))?.cgImage ?? image
    }

    private func loadAgentIcon(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        let fields = name.dropFirst(Self.agentIconPrefix.count).split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        guard fields.count == 4, let fileId = Int64(fields[0]), fileId != 0,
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

    static func image(_ key: String) -> LoomPixelImage? {
        let accent = PeerInfoLoomRowsItem.hex(theme.colors.accent)
        if let image = shared.with({ $0.accent == accent ? $0.images[key] : nil }) { return image }
        guard let image = make(key) else { return nil }
        _ = shared.modify { current in
            var images = current.accent == accent ? current.images : [:]
            images[key] = image
            return (accent, images)
        }
        return image
    }

    static func make(_ key: String) -> LoomPixelImage? {
        let parts = key.split(separator: ".").map(String.init)
        guard parts.count == 2 else { return nil }
        let color: PlatformColor = parts[1] == "white" ? .white : theme.colors.accent
        switch parts[0] {
        case "copy": return TelegramThemeHooks.shared.image(.iconFastCopyLink).precomposed(color)
        case "gift": return TelegramThemeHooks.shared.image(.iconGiftBirthday).precomposed(color)
        case "qr": return TelegramThemeHooks.shared.image(.iconWalletQR).precomposed(color)
        default: return nil
        }
    }

    private static let sizes = Atomic<[String: CGSize]>(value: [:])

    static func size(_ key: String) -> CGSize {
        if let size = sizes.with({ $0[key] }) { return size }
        let size = image(key + ".accent").map { $0.pointSize(scale: System.backingScale) } ?? .zero
        _ = sizes.modify { $0.merging([key: size]) { _, new in new } }
        return size
    }
}
