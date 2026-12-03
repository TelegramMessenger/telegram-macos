import Cocoa
import Localization
import LoomUI
import MessageTextUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

final class NewsRowImages: LoomImageSource {
    static let prefix = "newsmedia:"

    struct Spec {
        let account: Account
        let message: Message
        let media: Media
        let square: CGSize

        var isProtected: Bool {
            message.isCopyProtected() || message.paidContent != nil
        }

        var dimensions: CGSize {
            if let image = media as? TelegramMediaImage, let largest = largestImageRepresentation(image.representations) {
                return largest.dimensions.size
            }
            if let file = media as? TelegramMediaFile, let value = file.dimensions {
                return value.size
            }
            return NSMakeSize(100, 100)
        }

        var drawsWholePicture: Bool {
            guard NewsPictureGeometry.drawingSize(dimensions: dimensions, square: square) != nil else { return false }
            return !isProtected && !message.containsSecretMedia && !message.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute })
        }

        var drawingSize: CGSize {
            drawsWholePicture ? NewsPictureGeometry.drawingSize(dimensions: dimensions, square: square) ?? square : square
        }

        var duration: String {
            guard let file = media as? TelegramMediaFile, !file.isAnimated, let duration = file.duration, duration > 0 else { return "" }
            return stringForDuration(Int32(duration))
        }

        var accessibilityLabel: String {
            if let file = media as? TelegramMediaFile, file.isVideo {
                return file.isAnimated ? L.chat.listGIF : L.voiceOver.commonVideo
            }
            return L.voiceOver.commonPhoto
        }
    }

    private final class Load {
        let disposable = MetaDisposable()
        var generation = 0

        deinit {
            disposable.dispose()
        }
    }

    static func identity(message: Message, media: Media) -> String {
        "\(message.id.peerId.toInt64())_\(message.id.id)_\(media.id?.id ?? 0)"
    }

    static func name(message: Message, media: Media, size: CGSize) -> String {
        prefix + identity(message: message, media: media) + "/" + "\(Double(size.width))x\(Double(size.height))"
    }

    private static func isSizeComponent(_ part: Substring) -> Bool {
        let sides = part.split(separator: "x", omittingEmptySubsequences: false)
        return sides.count == 2 && sides.allSatisfy { Double($0) != nil }
    }

    private let fallback: LoomImageSource?
    private let lock = NSLock()
    private var specs: [String: Spec] = [:]
    private var namesByRow: [Int: Set<String>] = [:]
    private var owners: [String: Int] = [:]

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func replace(row: Int, specs next: [String: Spec]) {
        lock.lock()
        defer { lock.unlock() }
        let previous = namesByRow[row] ?? []
        for stale in previous.subtracting(next.keys) {
            release(stale)
        }
        for (name, spec) in next {
            specs[name] = spec
            if !previous.contains(name) {
                owners[name, default: 0] += 1
            }
        }
        namesByRow[row] = next.isEmpty ? nil : Set(next.keys)
    }

    func retain(rows live: Set<Int>, scope: Int) {
        lock.lock()
        defer { lock.unlock() }
        for (row, names) in namesByRow where NewsFeedRows.scope(of: row) == scope && !live.contains(row) {
            for name in names {
                release(name)
            }
            namesByRow[row] = nil
        }
    }

    private func release(_ name: String) {
        guard let count = owners[name] else {
            specs[name] = nil
            return
        }
        if count <= 1 {
            owners[name] = nil
            specs[name] = nil
        } else {
            owners[name] = count - 1
        }
    }

    private func spec(_ name: String) -> Spec? {
        lock.lock()
        defer { lock.unlock() }
        return specs[name]
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) || fallback?.handles(name) == true
    }

    func contentIdentity(_ name: String) -> String {
        guard name.hasPrefix(Self.prefix) else { return fallback?.contentIdentity(name) ?? name }
        return name.split(separator: "/", omittingEmptySubsequences: false)
            .filter { !Self.isSizeComponent($0) }
            .joined(separator: "/")
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix(Self.prefix) && fallback?.appliesTransforms(name) == true
    }

    func drawsRowThumbInWindowSpace(_ name: String) -> Bool {
        !name.hasPrefix(Self.prefix) && fallback?.drawsRowThumbInWindowSpace(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        name.hasPrefix(Self.prefix) ? nil : fallback?.imageSize(name, scale: scale)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else {
            guard let fallback else { return nil }
            return fallback.appliesTransforms(name)
                ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update)
                : fallback.loadImage(name, size: size, scale: scale, update: update)
        }
        return loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        guard let spec = spec(name) else {
            update(nil, false)
            return nil
        }
        let media = spec.media
        let drawing = spec.drawingSize
        let arguments = TransformImageArguments(corners: ImageCorners(radius: 0), imageSize: spec.dimensions.aspectFilled(drawing), boundingSize: drawing, intrinsicInsets: NSEdgeInsets())
        var cached: TransformImageResult?
        _ = cachedMedia(media: media, arguments: arguments, scale: scale, positionFlags: nil).start(next: { cached = $0 })
        var presented = false
        if let result = cached, let image = result.image {
            update(image, false)
            presented = true
            if result.highQuality {
                return LoomImageRequest {}
            }
        }
        let signal: Signal<ImageDataTransformation, NoError>
        if let image = media as? TelegramMediaImage {
            signal = mediaGridMessagePhoto(account: spec.account, imageReference: .message(message: MessageReference(spec.message), media: image), scale: scale, autoFetchFullSize: true)
        } else if let file = media as? TelegramMediaFile {
            signal = mediaGridMessageVideo(account: spec.account, fileReference: .message(message: MessageReference(spec.message), media: file), scale: scale)
        } else {
            update(nil, false)
            return nil
        }
        let load = Load()
        load.generation += 1
        let generation = load.generation
        load.disposable.set((signal |> mapToSignal { (data: ImageDataTransformation) -> Signal<TransformImageResult?, NoError> in Self.render(data, arguments: arguments) } |> deliverOnMainQueue).start(next: { [weak load] result in
            guard let load, load.generation == generation, let result, let image = result.image else { return }
            update(image, presented)
            presented = true
            cacheMedia(result, media: media, arguments: arguments, scale: scale, positionFlags: nil)
        }))
        return LoomImageRequest {
            load.generation += 1
            load.disposable.dispose()
        }
    }

    private static func render(_ data: ImageDataTransformation, arguments: TransformImageArguments) -> Signal<TransformImageResult?, NoError> {
        Signal { subscriber in
            let cancelled = Atomic(value: false)
            let draw = {
                Queue.concurrentDefaultQueue().async {
                    guard !cancelled.with({ $0 }) else { return }
                    var result: TransformImageResult?
                    if let context = data.execute(arguments, data.data) {
                        context.isContent = true
                        result = TransformImageResult(context.generateDisplayImage(), context.isHighQuality)
                    }
                    subscriber.putNext(result)
                    subscriber.putCompletion()
                }
            }
            if let prepare = data.prepare {
                prepare(arguments, data.data, draw)
            } else {
                draw()
            }
            return ActionDisposable {
                _ = cancelled.swap(true)
            }
        }
    }
}
