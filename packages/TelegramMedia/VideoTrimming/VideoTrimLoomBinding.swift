#if !canImport(CoreGraphics)
import Colors
#endif
import Foundation
import LoomApp; import LoomCore
import LoomUI
import PlatformServices

public extension VideoTrimTimeline {
    func setThumbnails(_ images: [LoomPixelImage], width: CGFloat? = nil) {
        applyThumbnails(images.compactMap { Platform.current.image($0) }, width: width, replacing: true)
    }
}

public final class VideoTrimLoomBinding: LoomImageSource {
    public static let imagePrefix = "videoTrim:"

    private var timelines: [String: VideoTrimTimeline] = [:]

    public init(timelines: [VideoTrimTimeline]) {
        for timeline in timelines {
            self.timelines[timeline.id] = timeline
        }
    }

    public func install(on libraries: LoomLibraries) {
        libraries.implementSource("videoTrim.state") { [self] args, _, update in
            guard let timeline = lookup(args) else {
                return {}
            }
            if args.count > 1, let width = args[1].asDouble, width.isFinite {
                let height = args.count > 2 ? args[2].asDouble.map { CGFloat($0) } : nil
                timeline.setLayout(width: CGFloat(width), height: height, adjoining: args.count > 3 ? VideoTrimLoomBinding.rect(args[3]) : nil)
            }
            let disposable = timeline.state.start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("videoTrim.pointer") { [self] args, _ in
            guard args.count >= 3, let timeline = lookup(args), let phase = args[1].asString, let value = args[2].asDouble, value.isFinite else {
                return
            }
            switch phase {
            case "press":
                timeline.press(x: CGFloat(value))
            case "drag":
                timeline.move(dx: CGFloat(value))
            case "release":
                timeline.release(x: CGFloat(value))
            default:
                break
            }
        }
        libraries.implementAction("videoTrim.key") { [self] args, _ in
            guard args.count >= 2, let timeline = lookup(args) else {
                return
            }
            switch args[1].text {
            case "left":
                timeline.step(forward: false)
            case "right":
                timeline.step(forward: true)
            case "return", "space":
                timeline.activate()
            default:
                break
            }
        }
        libraries.implementAction("videoTrim.select") { [self] args, _ in
            lookup(args)?.activate()
        }
    }

    public func handles(_ name: String) -> Bool {
        return name.hasPrefix(VideoTrimLoomBinding.imagePrefix)
    }

    public func appliesTransforms(_ name: String) -> Bool {
        return handles(name)
    }

    static func rect(_ value: Value) -> CGRect? {
        guard let list = value.asList, list.count == 4 else {
            return nil
        }
        let numbers = list.compactMap { $0.asDouble }
        guard numbers.count == 4, numbers.allSatisfy({ $0.isFinite }) else {
            return nil
        }
        return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    }

    static func centerCropped(_ image: LoomPixelImage, to size: CGSize) -> LoomPixelImage {
        guard size.width > 0, size.height > 0, image.width > 0, image.height > 0 else {
            return image
        }
        let imageWidth = CGFloat(image.width)
        let imageHeight = CGFloat(image.height)
        let aspect = size.width / size.height
        var rect = CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight)
        if imageWidth / imageHeight > aspect {
            rect.size.width = max(1, floor(imageHeight * aspect))
            rect.origin.x = floor((imageWidth - rect.width) / 2)
        } else {
            rect.size.height = max(1, floor(imageWidth / aspect))
            rect.origin.y = floor((imageHeight - rect.height) / 2)
        }
        if rect.width == imageWidth, rect.height == imageHeight {
            return image
        }
        return image.cropping(to: rect) ?? image
    }

    public func loadImage(_ name: String, size: CGSize, scale _: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        let parts = name.dropFirst(VideoTrimLoomBinding.imagePrefix.count).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, let timeline = timelines[String(parts[0])], let generation = Int(parts[1]), let index = Int(parts[2]) else {
            update(nil, false)
            return nil
        }
        let cancel = timeline.observeThumbnail(generation: generation, index: index) { image in
            update(image.flatMap(VideoTrimLoomBinding.native).map { VideoTrimLoomBinding.centerCropped($0, to: size) }, false)
        }
        return LoomImageRequest(cancel: cancel)
    }

    private static func native(_ image: PlatformImage) -> LoomPixelImage? {
        #if canImport(CoreGraphics)
        return Platform.current.nativeImage(image, as: LoomPixelImage.self)
        #else
        return image.cgImage
        #endif
    }

    private func lookup(_ args: [Value]) -> VideoTrimTimeline? {
        guard let id = args.first?.asString else {
            return nil
        }
        return timelines[id]
    }
}
