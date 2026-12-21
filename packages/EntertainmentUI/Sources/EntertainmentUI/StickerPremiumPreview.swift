import Cocoa
import InlineStickerLayer
import LottiePlayer
import LoomCore
import LoomUI
import TelegramCore
import Postbox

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

    static func dimensionsRecord(_ size: CGSize?) -> Value {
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

final class StickerPackPreviewMedia: LoomHostedLayer {
    let layer = CALayer()
    private let account: Account
    private let file: TelegramMediaFile
    private let playPolicy: LottiePlayPolicy
    private let fetchMode: InlineStickerItemLayer.FetchMode
    private weak var view: NSView?
    private var sticker: InlineStickerItemLayer?
    private var badgeSampleRevision = 0
    private var tint: CGColor?
    private var size: CGSize = .zero

    init(account: Account, file: TelegramMediaFile, playPolicy: LottiePlayPolicy = .loop, fetchMode: InlineStickerItemLayer.FetchMode = .always) {
        self.account = account
        self.file = file
        self.playPolicy = playPolicy
        self.fetchMode = fetchMode
    }

    func hosted(in view: NSView?) {
        self.view = view
        sticker?.superview = view
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0 else { return }
        let color = element.style.foreground.map { theme.colorOrNil($0) ?? theme.colors["text"] ?? CGColor(gray: 0, alpha: 1) }
        if self.size != size || tint != color {
            updateSticker(size: size, color: color)
        }
        sampleEditBadge(name: element.style.image, revision: Int(exactly: element.style.value) ?? 0)
    }

    private func updateSticker(size: CGSize, color: CGColor?) {
        self.size = size
        tint = color
        sticker?.contentDidUpdate = nil
        sticker?.removeFromSuperlayer()
        badgeSampleRevision = 0
        let current = color.map { InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: playPolicy, tint: $0, fetchMode: fetchMode) }
            ?? InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: playPolicy, fetchMode: fetchMode)
        current.superview = view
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
        let send: (CGImage) -> Bool = { [weak self, weak sticker] image in
            guard let sample = stickerEditBadgeSample(image) else { return false }
            DispatchQueue.main.async { [weak self, weak sticker] in
                guard let self, let sticker, self.sticker === sticker, self.badgeSampleRevision == revision,
                      let view = self.view as? LoomView else { return }
                _ = view.runtime.handle("editBadgeSample", [.string(name), .int(revision), sample])
            }
            return true
        }
        if let contents = sticker.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID,
           send(contents as! CGImage) { return }
        sticker.contentDidUpdate = { [weak sticker] image in
            if send(image) { sticker?.contentDidUpdate = nil }
        }
    }
}

func stickerEditBadgeSample(_ image: CGImage) -> Value? {
    let side = 16
    let size = CGFloat(side)
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: size, height: size))
    context.draw(image, in: CGRect(x: -size / 2, y: -size / 2, width: size * 1.8, height: size * 1.8))

    guard let data = context.makeImage()?.dataProvider?.data as Data?, data.count >= side * side * 4 else {
        return nil
    }
    let pixels = [UInt8](data)
    var r = 0
    var g = 0
    var b = 0
    for i in 0 ..< side * side {
        r += Int(pixels[i * 4])
        g += Int(pixels[i * 4 + 1])
        b += Int(pixels[i * 4 + 2])
    }
    let total = Double(side * side * 255)
    return ["r": .double(Double(r) / total), "g": .double(Double(g) / total), "b": .double(Double(b) / total)]
}
