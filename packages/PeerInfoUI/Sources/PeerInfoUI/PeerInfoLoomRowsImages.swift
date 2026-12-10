import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramTheme
import TelegramContext
import InlineStickers
import TelegramUtils
import TelegramMediaImages
import InputDataUI
import LoomCore
import LoomUI
import InlineStickerLayer
import ShortPeerRow

final class PeerInfoLoomRowsImages: LoomImageSource {
    static let prefix = "peerRows:"
    private static let mapPrefix = prefix + "locationMap:"
    private static let locationPinPrefix = prefix + "locationPin:"
    private static let balancePrefix = prefix + "balance:"
    static let secretKeyPrefix = prefix + "secretKey:"
    static let communityNext = prefix + "communityNext"
    static let communityStackSize: CGSize = {
        let fallback = CGSize(width: 1.5, height: 1.5)
        guard let data = NSImage(named: "Icon_Community_AvatarStack")?.tiffRepresentation,
              let image = NSBitmapImageRep(data: data), image.pixelsWide > 1, image.pixelsHigh > 1 else { return fallback }
        let samples = stride(from: 0, to: image.pixelsHigh, by: 2).flatMap { y in
            stride(from: 0, to: image.pixelsWide, by: 2).map { x in
                (x: x, y: y, alpha: image.colorAt(x: x, y: y)?.alphaComponent ?? 0)
            }
        }
        guard let maxAlpha = samples.map(\.alpha).max(), maxAlpha > 0 else { return fallback }
        let front = samples.filter { $0.alpha >= maxAlpha * 0.9 }
        guard let left = front.map(\.x).min(), let right = front.map(\.x).max(), right > left,
              let top = front.map(\.y).min(), let bottom = front.map(\.y).max(), bottom > top else { return fallback }
        return CGSize(width: CGFloat(image.pixelsWide) / CGFloat(right - left), height: CGFloat(image.pixelsHigh) / CGFloat(bottom - top))
    }()
    private var actionImages: [String: CGImage] = [:]
    private var cache: [String: CGImage] = [:]
    private static let shared = Atomic<(accent: String, images: [String: CGImage])>(value: ("", [:]))
    private weak var context: (any AccountContextProtocol)?
    private var inlineStickers: [Int64: (item: InlineStickerItem, textColor: NSColor)] = [:]
    private var profileLabelTint: NSColor?
    private var warningIconColor: NSColor?
    private weak var locationRow: PeerInfoLocationRowItem?
    private let mapImages = LoomMediaImages()

    private weak var avatars: LoomPeerAvatars?

    func withAvatars(for item: PeerInfoLoomRowsItem) -> LoomPeerAvatars {
        let avatars = LoomPeerAvatars(account: item.context.account, fallback: self, placeholderFont: { size in .avatar(size.width == 36 ? 14 : 22) })
        self.avatars = avatars
        if let peer = item.avatarPeer { avatars.update([peer]) }
        return avatars
    }

    static func mapName(_ row: PeerInfoLocationRowItem) -> String? {
        row.resource.map { mapPrefix + $0.id.stringRepresentation }
    }

    static func locationPinName() -> String {
        let colors = theme.colors
        return locationPinPrefix + PeerInfoLoomRowsItem.hex(colors.accentIcon) + ":" + PeerInfoLoomRowsItem.hex(colors.underSelectedColor)
    }

    private static let warningPrefix = prefix + "warning:"

    static func warningName(_ color: NSColor) -> String {
        warningPrefix + PeerInfoLoomRowsItem.hex(color)
    }

    static func hoursName(revealed: Bool, tint: NSColor?) -> String {
        let direction = revealed ? "hoursUp" : "hoursDown"
        return prefix + direction + "." + (tint.map(PeerInfoLoomRowsItem.hex) ?? "theme")
    }

    private static let agentIconPrefix = prefix + "agentIcon:"

    static func agentIconName(_ row: AgentIconRowItem) -> String {
        agentIconPrefix + "\(row.iconEmojiId ?? 0):\(Int(row.iconSize.width)):" + PeerInfoLoomRowsItem.hex(theme.colors.accent) + ":" + row.name
    }

    static let personalChannelStatusPrefix = "peerRowsStatus:"

    static func personalChannelStatus(_ peerId: PeerId) -> String {
        personalChannelStatusPrefix + "\(peerId.toInt64())"
    }

    static func actionName(_ id: Int) -> String {
        prefix + "action:\(id):" + PeerInfoLoomRowsItem.hex(theme.colors.accent)
    }

    static let rasterMarker = "@window"

    func drawsRowThumbInWindowSpace(_ name: String) -> Bool {
        name.hasSuffix(Self.rasterMarker)
    }

    static func balanceName(_ id: Int, text: String) -> String {
        balancePrefix + "\(id):" + PeerInfoLoomRowsItem.hex(theme.colors.grayText) + ":" + text
    }

    func update(_ item: PeerInfoLoomRowsItem) {
        if let peer = item.avatarPeer { avatars?.update([peer]) }
        actionImages.removeAll(keepingCapacity: true)
        for (index, id) in item.legacyActionIds.enumerated() {
            guard let row = item.rows[index] as? PeerInfoActionRowItem else { continue }
            if let icon = row.icon {
                actionImages[Self.actionName(id)] = icon
            }
        }
        for (index, name) in item.valueImageNames where index < item.rows.count {
            if let row = item.rows[index] as? PeerInfoActionRowItem, case let .nextImage(image) = row.type {
                actionImages[name] = image
            }
        }
        profileLabelTint = item.appearance?.label
        locationRow = item.locationRow
        warningIconColor = item.warningRow?.iconColor
        updateMap()
        inlineStickers.removeAll()
        context = item.context
        for text in item.inlineStickerTexts {
            let color = PeerInfoLoomRowsItem.inlineStickerTextColor(text)
            text.enumerateAttribute(TextInputAttributes.embedded, in: NSRange(location: 0, length: text.length)) { value, _, _ in
                guard let sticker = value as? InlineStickerItem, let emoji = sticker.customEmojiAttribute else { return }
                inlineStickers[emoji.fileId] = (sticker, color)
            }
        }
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        guard size.width > 10, size.height > 0, let context, let fileId = Int64(id),
              let sticker = inlineStickers[fileId], let emoji = sticker.item.customEmojiAttribute else { return nil }
        let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                           emoji: emoji, size: size, playPolicy: sticker.item.playPolicy ?? .loop, textColor: sticker.textColor,
                                           isSelected: profileLabelTint != nil && emoji.file?.mimeType == "bundle/jpeg")
        return RowStickerMedia(layer, context: context)
    }

    private final class RowStickerMedia: LoomInlineMedia {
        private let sticker: InlineStickerItemLayer
        private weak var context: (any AccountContextProtocol)?

        init(_ sticker: InlineStickerItemLayer, context: any AccountContextProtocol) {
            self.sticker = sticker
            self.context = context
            sticker.isPlayable = false
        }

        var layer: CALayer { sticker }

        func setPlayable(_ playable: Bool) {
            sticker.isPlayable = playable && context?.isLite(.emoji) == false
        }

        func hosted(in view: NSView?) {
            sticker.superview = view
        }
    }

    func warningLayer(_ element: Element) -> LoomHostedLayer? {
        guard let color = warningIconColor, element.style.image == Self.warningName(color) else { return nil }
        return WarningIconLayer(color: color)
    }

    private final class WarningIconLayer: LoomHostedLayer {
        let layer: CALayer = SimpleLayer()
        private let color: NSColor
        private var rasterScale: CGFloat?

        init(color: NSColor) {
            self.color = color
            layer.contentsGravity = .center
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            guard rasterScale != scale else { return }
            rasterScale = scale
            layer.contentsScale = scale
            layer.contents = TelegramThemeHooks.shared.image(.iconDialogSendingError).precomposed(color, scale: scale)
        }
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix)
    }

    func owns(_ name: String) -> Bool {
        if actionImages[name] != nil { return true }
        if name.hasSuffix(Self.rasterMarker), actionImages[String(name.dropLast(Self.rasterMarker.count))] != nil { return true }
        if let row = locationRow, name == Self.mapName(row) { return true }
        return false
    }

    func reset() {
        cache.removeAll()
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == Self.communityNext {
            update(theme.icons.generalNext, false)
            return nil
        }
        if name.hasPrefix(Self.mapPrefix) {
            return loadMap(name, size: size, scale: scale, update: update)
        }
        if name.hasPrefix(Self.locationPinPrefix) {
            update(theme.icons.locationPin, false)
            return nil
        }
        if name.hasPrefix(Self.agentIconPrefix) {
            return loadAgentIcon(name, size: size, scale: scale, update: update)
        }
        if name.hasPrefix(Self.balancePrefix) || name.hasPrefix(Self.secretKeyPrefix) {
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
                let arrow = revealed ? theme.icons.general_chevron_up : theme.icons.general_chevron_down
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

    static func upright(_ image: CGImage) -> CGImage? {
        guard let data = image.dataProvider?.data as Data?, let space = image.colorSpace else { return image }
        let row = image.bytesPerRow
        var flipped = Data(count: data.count)
        flipped.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { input in
                for y in 0 ..< image.height {
                    out.baseAddress!.advanced(by: y * row).copyMemory(from: input.baseAddress!.advanced(by: (image.height - 1 - y) * row), byteCount: row)
                }
            }
        }
        guard let provider = CGDataProvider(data: flipped as CFData) else { return image }
        return CGImage(width: image.width, height: image.height, bitsPerComponent: image.bitsPerComponent, bitsPerPixel: image.bitsPerPixel,
                       bytesPerRow: row, space: space, bitmapInfo: image.bitmapInfo, provider: provider, decode: nil,
                       shouldInterpolate: image.shouldInterpolate, intent: image.renderingIntent) ?? image
    }

    private func loadAgentIcon(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let fields = name.dropFirst(Self.agentIconPrefix.count).split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        guard fields.count == 4, let fileId = Int64(fields[0]), let side = Int(fields[1]) else { return nil }
        let fallback = agentFallbackIcon(name: String(fields[3]), dimensions: NSMakeSize(CGFloat(side), CGFloat(side)))
        update(fallback, false)
        guard fileId != 0, let emoji = (context as? LoomUIContextProviding)?.loomImages else { return nil }
        return emoji.loadImage("emoji:\(fileId)", size: size, scale: scale) { image, final in
            update(image ?? fallback, final)
        }
    }

    private func loadMap(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let row = locationRow, name == Self.mapName(row) else { return nil }
        var radius: CGFloat = 0
        if case let .Corner(value)? = row.arguments?.corners.topLeft {
            radius = value
        }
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

    static func image(_ key: String) -> CGImage? {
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

    static func make(_ key: String) -> CGImage? {
        let parts = key.split(separator: ".").map(String.init)
        guard parts.count == 2 else { return nil }
        let color: NSColor = parts[1] == "white" ? .white : theme.colors.accent
        switch parts[0] {
        case "copy": return TelegramThemeHooks.shared.image(.iconFastCopyLink).precomposed(color)
        case "gift": return TelegramThemeHooks.shared.image(.iconGiftBirthday).precomposed(color)
        case "qr": return TelegramThemeHooks.shared.image(.iconWalletQR).precomposed(color)
        default: return nil
        }
    }

    private static let sizes = Atomic<[String: NSSize]>(value: [:])

    static func size(_ key: String) -> NSSize {
        if let size = sizes.with({ $0[key] }) { return size }
        let size = image(key + ".accent").map { NSMakeSize(CGFloat($0.width) / System.backingScale, CGFloat($0.height) / System.backingScale) } ?? .zero
        _ = sizes.modify { $0.merging([key: size]) { _, new in new } }
        return size
    }
}
