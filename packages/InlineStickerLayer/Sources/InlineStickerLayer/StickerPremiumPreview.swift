import Foundation
import LottiePlayer
import LoomCore
import LoomUI
import TelegramCore
import Postbox
import PlatformServices

public final class StickerPremiumPreview {
    private let account: Account
    private var files: [String: TelegramMediaFile] = [:]

    public init(account: Account) { self.account = account }

    public func rawRecord(file: TelegramMediaFile, width: CGFloat, dark: Bool) -> Value {
        let id = String(file.fileId.id), sticker = "premiumSticker:" + id, effect = "premiumEffect:" + id
        files = [sticker: file]
        if let thumbnail = file.premiumEffect { files[effect] = Self.effectFile(of: file, effect: thumbnail) }
        return ["sticker": .string(sticker), "effect": .string(effect), "width": .double(Double(width)), "dark": .bool(dark),
                "stickerDimensions": Self.dimensionsRecord(file.dimensions?.size),
                "effectDimensions": Self.dimensionsRecord(file.premiumEffect?.dimensions.size)]
    }

    public static func dimensionsRecord(_ size: CGSize?) -> Value {
        guard let size else { return .null }
        return .record(["width": .double(Double(size.width)), "height": .double(Double(size.height))])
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

    public func reset() { files.removeAll() }

    public func stickerLayer(file: TelegramMediaFile) -> LoomHostedLayer {
        StickerPackPreviewMedia(account: account, file: file)
    }

    public func hostedLayer(for element: Element) -> LoomHostedLayer? {
        files[element.style.image].map(stickerLayer)
    }
}

public final class StickerPackPreviewMedia: LoomHostedArtwork {
    private let account: Account
    private let file: TelegramMediaFile
    private let playPolicy: LottiePlayPolicy
    private let fetchMode: InlineStickerItemLayer.FetchMode
    private var sticker: InlineStickerItemLayer?
    private var badgeSampleRevision = 0
    private var tint: LoomColor?
    private var size: CGSize = .zero

    public init(account: Account, file: TelegramMediaFile, playPolicy: LottiePlayPolicy = .loop, fetchMode: InlineStickerItemLayer.FetchMode = .always) {
        self.account = account
        self.file = file
        self.playPolicy = playPolicy
        self.fetchMode = fetchMode
        super.init(playsMedia: false)
    }

    public override func hostChanged() { sticker?.superview = host }

    public override func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        guard size.width > 0, size.height > 0 else { return }
        let color = element.style.foreground.map { theme.colorOrNil($0) ?? theme.colors["text"] ?? LoomColor.black }
        if self.size != size || tint != color {
            updateSticker(size: size, color: color)
        }
        sampleEditBadge(name: element.style.image, revision: Int(exactly: element.style.value) ?? 0)
    }

    private func updateSticker(size: CGSize, color: LoomColor?) {
        self.size = size
        tint = color
        sticker?.contentDidUpdate = nil
        sticker?.removeFromSuperlayer()
        badgeSampleRevision = 0
        let current = color.map { InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: playPolicy, tint: $0, fetchMode: fetchMode) }
            ?? InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: playPolicy, fetchMode: fetchMode)
        current.superview = host
        current.isVisibleForFetching = true
        current.isPlayable = true
        layer.addSublayer(current)
        sticker = current
    }

    private func sampleEditBadge(name: String, revision: Int) {
        guard let sticker, revision != badgeSampleRevision else { return }
        badgeSampleRevision = revision
        sticker.contentDidUpdate = nil
        guard revision > 0 else { return }
        let send: (LoomPixelImage) -> Bool = { [weak self, weak sticker] image in
            guard let sample = stickerEditBadgeSample(PlatformImage(image)) else { return false }
            DispatchQueue.main.async { [weak self, weak sticker] in
                guard let self, let sticker, self.sticker === sticker, self.badgeSampleRevision == revision,
                      let view = self.host as? LoomView else { return }
                _ = view.runtime.handle("editBadgeSample", [.string(name), .int(revision), sample])
            }
            return true
        }
        #if os(macOS)
        if let contents = sticker.contents, CFGetTypeID(contents as CFTypeRef) == LoomPixelImage.typeID,
           send(contents as! LoomPixelImage) { return }
        #else
        if let image = sticker.contents as? LoomPixelImage, send(image) { return }
        #endif
        sticker.contentDidUpdate = { [weak sticker] image in
            if send(image) { sticker?.contentDidUpdate = nil }
        }
    }
}

func stickerEditBadgeSample(_ image: PlatformImage) -> Value? {
    let side = 16, inset = 5
    guard let bytes = image.pixels(width: 29, height: 29, colorSpace: .sRGB).map({ [UInt8]($0.premultipliedRGBA) }) else { return nil }
    var sums = [0, 0, 0]
    for y in inset ..< inset + side {
        for x in side / 2 ..< side / 2 + side {
            let pixel = (y * 29 + x) * 4
            for channel in 0 ..< 3 { sums[channel] += Int(bytes[pixel + channel]) + 255 - Int(bytes[pixel + 3]) }
        }
    }
    let total = Double(side * side * 255)
    return ["r": .double(Double(sums[0]) / total), "g": .double(Double(sums[1]) / total), "b": .double(Double(sums[2]) / total)]
}
