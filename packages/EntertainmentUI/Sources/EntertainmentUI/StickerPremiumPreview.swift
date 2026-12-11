import Cocoa
import Foundation
import LoomCore
import LoomUI
import TelegramCore
import Postbox
import TelegramTheme
import InlineStickerLayer

public final class StickerPremiumPreview: EntertainmentStickerPremiumPreview {
    private let account: Account
    private var files: [String: TelegramMediaFile] = [:]

    public init(account: Account) {
        self.account = account
    }

    public func record(file: TelegramMediaFile, width: CGFloat, dark: Bool) -> Value {
        let side = min(200, width / 2.2)
        var size = NSMakeSize(side, side)
        if let dimensions = file.dimensions?.size {
            size = Self.fitted(dimensions, in: size)
        }
        let media = register(file: file)
        var effectSize = NSZeroSize
        if let effect = file.premiumEffect {
            effectSize = Self.fitted(effect.dimensions.size, in: NSMakeSize(size.width * 1.5, size.height * 1.5))
        }
        var fields: [String: Value] = [:]
        fields["sticker"] = .string(media.sticker)
        fields["effect"] = .string(media.effect)
        fields["stickerWidth"] = .double(Double(size.width))
        fields["stickerHeight"] = .double(Double(size.height))
        fields["effectWidth"] = .double(Double(effectSize.width))
        fields["effectHeight"] = .double(Double(effectSize.height))
        fields["dark"] = .bool(dark)
        return .record(fields)
    }

    public func rawRecord(file: TelegramMediaFile, width: CGFloat, dark: Bool) -> Value {
        let media = register(file: file)
        return .record([
            "sticker": .string(media.sticker),
            "effect": .string(media.effect),
            "width": .double(Double(width)),
            "stickerDimensions": Self.dimensionsRecord(file.dimensions?.size),
            "effectDimensions": Self.dimensionsRecord(file.premiumEffect?.dimensions.size),
            "dark": .bool(dark),
        ])
    }

    private static func dimensionsRecord(_ size: CGSize?) -> Value {
        guard let size else { return .null }
        return .record(["width": .double(Double(size.width)), "height": .double(Double(size.height))])
    }

    private func register(file: TelegramMediaFile) -> (sticker: String, effect: String) {
        let id = String(file.fileId.id)
        let sticker = "premiumSticker:" + id
        let effect = "premiumEffect:" + id
        files.removeAll()
        files[sticker] = file
        if let thumbnail = file.premiumEffect {
            files[effect] = Self.effectFile(of: file, effect: thumbnail)
        }
        return (sticker, effect)
    }

    private static func effectFile(of file: TelegramMediaFile, effect: TelegramMediaFile.VideoThumbnail) -> TelegramMediaFile {
        var attributes = file.attributes.filter { attribute in
            if case .ImageSize = attribute {
                return false
            }
            return true
        }
        attributes.append(.ImageSize(size: effect.dimensions))
        return TelegramMediaFile(fileId: file.fileId, partialReference: file.partialReference, resource: effect.resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: file.mimeType, size: nil, attributes: attributes, alternativeRepresentations: [])
    }

    private static func fitted(_ size: CGSize, in box: CGSize) -> CGSize {
        let scale = min(box.width / max(1, size.width), box.height / max(1, size.height))
        return CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
    }

    public func reset() {
        files.removeAll()
    }

    public func hostedLayer(for element: Element) -> LoomHostedLayer? {
        let name = element.style.image
        guard name.hasPrefix("premiumSticker:") || name.hasPrefix("premiumEffect:"), let file = files[name] else {
            return nil
        }
        return StickerPremiumPreviewMedia(account: account, file: file)
    }
}

private final class StickerPremiumPreviewMedia: LoomHostedLayer {
    let layer = CALayer()
    private let account: Account
    private let file: TelegramMediaFile
    private weak var view: NSView?
    private var sticker: InlineStickerItemLayer?
    private var size: CGSize = .zero

    init(account: Account, file: TelegramMediaFile) {
        self.account = account
        self.file = file
    }

    func hosted(in view: NSView?) {
        self.view = view
        sticker?.superview = view
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, self.size != size else { return }
        self.size = size
        sticker?.removeFromSuperlayer()
        let current = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: .loop, fetchMode: .always)
        current.superview = view
        current.frame = CGRect(origin: .zero, size: size)
        current.masksToBounds = true
        current.transform = CATransform3DMakeScale(-1, 1, 1)
        current.isVisibleForFetching = true
        current.isPlayable = true
        layer.addSublayer(current)
        sticker = current
    }
}
