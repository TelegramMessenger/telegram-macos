import Cocoa
import TGUIKit
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramMediaUtils
import TelegramMedia
import TelegramTheme
import TelegramUtils
import LoomUI

final class MarketplaceAttributeImages: LoomImageSource {
    private static let prefix = "marketplaceAttribute:"
    private static let side = NSMakeSize(18, 18)

    private let context: any AccountContextProtocol
    private let fallback: LoomImageSource?
    private var attributes: [String: StarGift.UniqueGift.Attribute] = [:]
    private var files: [String: TelegramMediaFile] = [:]

    init(context: any AccountContextProtocol, fallback: LoomImageSource? = nil) {
        self.context = context
        self.fallback = fallback
    }

    func register(_ attribute: StarGift.UniqueGift.Attribute, id: String) -> String {
        attributes[id] = attribute
        return Self.prefix + id
    }

    func register(_ file: TelegramMediaFile, id: String) -> String {
        files[id] = file
        return Self.prefix + id
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix(Self.prefix) && fallback?.appliesTransforms(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        return loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        let side = size.width > 0 && size.height > 0 ? size : Self.side
        let id = String(name.dropFirst(Self.prefix.count))
        if let file = files[id] {
            return stickerImage(file, isPattern: false, side: side, update: update)
        }
        guard name.hasPrefix(Self.prefix), let attribute = attributes[id] else {
            update(nil, false)
            return nil
        }
        switch attribute {
        case let .backdrop(_, _, innerColor, outerColor, _, _, _):
            update(Self.backdropImage(inner: NSColor(UInt32(innerColor)), outer: NSColor(UInt32(outerColor)), side: side), false)
            return nil
        case let .model(_, file, _, _), let .pattern(_, file, _):
            let isPattern: Bool
            if case .pattern = attribute {
                isPattern = true
            } else {
                isPattern = false
            }
            return stickerImage(file, isPattern: isPattern, side: side, update: update)
        default:
            update(nil, false)
            return nil
        }
    }

    private func stickerImage(_ file: TelegramMediaFile, isPattern: Bool, side: NSSize, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let size = side
        let aspectSize = file.dimensions?.size.aspectFitted(size) ?? size
        let signal = chatMessageAnimatedSticker(postbox: context.account.postbox, file: .standalone(media: file), small: false, scale: System.backingScale, size: aspectSize, fetched: true, thumbAtFrame: 0, isVideo: file.fileName == "webm-preview" || file.isVideoSticker)
        let arguments = TransformImageArguments(corners: .init(), imageSize: size, boundingSize: aspectSize, intrinsicInsets: .init(), emptyColor: isPattern ? .fill(theme.colors.text) : nil)
        let result = signal |> map { data -> TransformImageResult in
            let context = data.execute(arguments, data.data)
            let image = context?.generateImage()
            return TransformImageResult(image, context?.isHighQuality ?? false)
        } |> deliverOnMainQueue
        let disposable = MetaDisposable()
        disposable.set(result.start(next: { result in
            if let image = result.image {
                update(image, false)
            }
        }))
        return LoomImageRequest {
            disposable.dispose()
        }
    }

    private static func backdropImage(inner: NSColor, outer: NSColor, side: NSSize) -> CGImage? {
        generateImage(side, rotatedContext: { size, ctx in
            ctx.clear(size.bounds)
            ctx.round(size, size.height / 2)

            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let colors = [inner.cgColor, outer.cgColor] as CFArray
            let locations: [CGFloat] = [0.0, 1.0]

            if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) {
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2

                ctx.drawRadialGradient(
                    gradient,
                    startCenter: center, startRadius: 0,
                    endCenter: center, endRadius: radius,
                    options: [.drawsAfterEndLocation]
                )
            }
        })
    }
}
