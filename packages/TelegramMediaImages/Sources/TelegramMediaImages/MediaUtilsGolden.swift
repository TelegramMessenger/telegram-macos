#if DEBUG
import Cocoa
import ImageIO
import CommonCrypto
import TGUIKit

public enum MediaUtilsGoldenLab {
    public static var drawBuiltinWallpaper: ((TransformImageArguments, ImageRenderData, CGFloat) -> DrawingContext?)?
    private static var didStart = false

    @discardableResult
    public static func startIfRequested(outputDirectory: URL) -> Bool {
        let arguments = ProcessInfo.processInfo.arguments
        guard !didStart, let index = arguments.firstIndex(of: "-MediaUtilsGolden"), index + 1 < arguments.count else {
            return false
        }
        didStart = true
        let label = arguments[index + 1]
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 2) {
            if arguments.contains("-MediaUtilsGoldenDump") {
                let directory = outputDirectory.appendingPathComponent("media-utils-dump-\(label)")
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                MediaUtilsGolden.dumpDirectory = directory
            }
            let (lines, timings) = MediaUtilsGolden.run()
            try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            try? timings.joined(separator: "\n").appending("\n").write(to: outputDirectory.appendingPathComponent("media-utils-perf-\(label).txt"), atomically: true, encoding: .utf8)
            let url = outputDirectory.appendingPathComponent("media-utils-golden-\(label).txt")
            try? lines.joined(separator: "\n").appending("\n").write(to: url, atomically: true, encoding: .utf8)
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
        return true
    }
}

enum MediaUtilsGolden {
    private struct Inputs {
        let thumbnail: Data
        let landscape: Data
        let partialLandscape: Data
        let portrait: Data
        let transparent: Data
        let oriented: Data
    }

    private static func makeImage(width: Int, height: Int, alpha: Bool) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        if alpha {
            context.clear(rect)
        } else {
            let gradient = CGGradient(colorsSpace: space, colors: [CGColor(red: 0.9, green: 0.2, blue: 0.1, alpha: 1), CGColor(red: 0.1, green: 0.3, blue: 0.9, alpha: 1)] as CFArray, locations: [0, 1])!
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        }
        context.setFillColor(CGColor(red: 0.2, green: 0.8, blue: 0.3, alpha: alpha ? 0.8 : 1))
        context.fillEllipse(in: rect.insetBy(dx: CGFloat(width) * 0.2, dy: CGFloat(height) * 0.2))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: width / 10, y: height / 10, width: max(1, width / 8), height: max(1, height / 8)))
        return context.makeImage()!
    }

    private static func encode(_ image: CGImage, type: String, quality: Double = 0.9, orientation: Int? = nil) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data as CFMutableData, type as CFString, 1, nil)!
        var properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        if let orientation {
            properties[kCGImagePropertyOrientation] = orientation
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    private static func inputs() -> Inputs {
        let landscape = encode(makeImage(width: 640, height: 480, alpha: false), type: "public.jpeg")
        return Inputs(
            thumbnail: encode(makeImage(width: 40, height: 30, alpha: false), type: "public.jpeg", quality: 0.6),
            landscape: landscape,
            partialLandscape: landscape.prefix(landscape.count * 6 / 10),
            portrait: encode(makeImage(width: 300, height: 600, alpha: false), type: "public.png"),
            transparent: encode(makeImage(width: 256, height: 256, alpha: true), type: "public.png"),
            oriented: encode(makeImage(width: 480, height: 640, alpha: false), type: "public.jpeg", orientation: 6)
        )
    }

    private static func dataCases(_ inputs: Inputs) -> [(String, ImageRenderData)] {
        return [
            ("thumb", ImageRenderData(inputs.thumbnail, nil, false)),
            ("thumb+full", ImageRenderData(inputs.thumbnail, inputs.landscape, true)),
            ("thumb+partial", ImageRenderData(inputs.thumbnail, inputs.partialLandscape, false)),
            ("alpha", ImageRenderData(nil, inputs.transparent, true)),
            ("portrait", ImageRenderData(inputs.thumbnail, inputs.portrait, true)),
            ("empty", ImageRenderData(nil, nil, false)),
            ("thumb+alpha", ImageRenderData(inputs.thumbnail, inputs.transparent, true)),
            ("oriented", ImageRenderData(inputs.thumbnail, inputs.oriented, true))
        ]
    }

    private static func argumentCases() -> [(String, TransformImageArguments)] {
        let zero = NSEdgeInsets()
        return [
            ("r8", TransformImageArguments(corners: ImageCorners(radius: 8), imageSize: NSMakeSize(640, 480), boundingSize: NSMakeSize(320, 240), intrinsicInsets: zero)),
            ("blur", TransformImageArguments(corners: ImageCorners(), imageSize: NSMakeSize(640, 480), boundingSize: NSMakeSize(200, 200), intrinsicInsets: zero, resizeMode: .blurBackground)),
            ("fill", TransformImageArguments(corners: ImageCorners(radius: 4), imageSize: NSMakeSize(300, 600), boundingSize: NSMakeSize(150, 150), intrinsicInsets: zero, resizeMode: .fill(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)), emptyColor: .color(NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)))),
            ("tail", TransformImageArguments(corners: ImageCorners(topLeft: .Corner(4), topRight: .Tail(6), bottomLeft: .Corner(10), bottomRight: .Corner(2)), imageSize: NSMakeSize(64, 64), boundingSize: NSMakeSize(40, 40), intrinsicInsets: zero)),
            ("insets", TransformImageArguments(corners: ImageCorners(radius: 12), imageSize: NSMakeSize(720, 400), boundingSize: NSMakeSize(360, 200), intrinsicInsets: NSEdgeInsets(top: 2, left: 3, bottom: 4, right: 5), emptyColor: .gradient(colors: [NSColor(srgbRed: 0.5, green: 0.2, blue: 0.8, alpha: 1), NSColor(srgbRed: 0.1, green: 0.6, blue: 0.4, alpha: 1)], intensity: 0.5, rotation: 45))),
            ("same", TransformImageArguments(corners: ImageCorners(radius: 6), imageSize: NSMakeSize(320, 240), boundingSize: NSMakeSize(320, 240), intrinsicInsets: zero)),
            ("small", TransformImageArguments(corners: ImageCorners(radius: 6), imageSize: NSMakeSize(200, 150), boundingSize: NSMakeSize(320, 240), intrinsicInsets: zero)),
            ("transparent", TransformImageArguments(corners: ImageCorners(), imageSize: NSMakeSize(640, 480), boundingSize: NSMakeSize(240, 240), intrinsicInsets: zero, resizeMode: .fillTransparent)),
            ("imageColor", TransformImageArguments(corners: ImageCorners(radius: 3), imageSize: NSMakeSize(640, 480), boundingSize: NSMakeSize(240, 240), intrinsicInsets: zero, resizeMode: .imageColor(NSColor(srgbRed: 0.2, green: 0.7, blue: 0.4, alpha: 1)))),
            ("tails", TransformImageArguments(corners: ImageCorners(topLeft: .Corner(14), topRight: .Corner(14), bottomLeft: .Tail(14), bottomRight: .Tail(14)), imageSize: NSMakeSize(320, 240), boundingSize: NSMakeSize(320, 240), intrinsicInsets: zero))
        ]
    }

    static var dumpDirectory: URL?

    private static func fingerprint(_ context: DrawingContext?, name: String = "") -> String {
        guard let image = context?.generateImage() else {
            return "nil"
        }
        let width = image.width
        let height = image.height
        guard let canonical = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let bytes = canonical.data else {
            return "\(width)x\(height) unreadable"
        }
        canonical.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        if let directory = dumpDirectory, let png = canonical.makeImage(), let destination = CGImageDestinationCreateWithURL(directory.appendingPathComponent(name + ".png") as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, png, nil)
            CGImageDestinationFinalize(destination)
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = CC_SHA256(bytes, CC_LONG(width * height * 4), &digest)
        return "\(width)x\(height) \(digest.prefix(8).map { String(format: "%02x", $0) }.joined())"
    }

    static func run() -> (lines: [String], timings: [String]) {
        let inputs = inputs()
        let datas = dataCases(inputs)
        let argumentsList = argumentCases()
        var lines: [String] = []
        var timings: [String] = []
        let only = ProcessInfo.processInfo.arguments.firstIndex(of: "-MediaUtilsGoldenOnly").flatMap { index -> Set<String>? in
            let arguments = ProcessInfo.processInfo.arguments
            return index + 1 < arguments.count ? Set(arguments[index + 1].split(separator: ",").map(String.init)) : nil
        }
        func record(_ name: String, _ body: (TransformImageArguments, ImageRenderData, CGFloat) -> DrawingContext?) {
            if let only, !only.contains(name) {
                return
            }
            for (dataName, data) in datas {
                for (argumentsName, arguments) in argumentsList {
                    for scale in [1.0, 2.0] as [CGFloat] {
                        let caseName = "\(name) \(dataName) \(argumentsName) @\(Int(scale))x"
                        lines.append("\(caseName) \(fingerprint(body(arguments, data, scale), name: caseName.replacingOccurrences(of: " ", with: "_")))")
                    }
                }
            }
            var best = Double.infinity
            let arguments = ProcessInfo.processInfo.arguments
            let reps = arguments.firstIndex(of: "-MediaUtilsGoldenReps").flatMap { $0 + 1 < arguments.count ? Int(arguments[$0 + 1]) : nil } ?? 5
            for _ in 0 ..< reps {
                let start = CACurrentMediaTime()
                for (_, data) in datas {
                    for (_, arguments) in argumentsList {
                        for scale in [1.0, 2.0] as [CGFloat] {
                            _ = body(arguments, data, scale)
                        }
                    }
                }
                best = min(best, CACurrentMediaTime() - start)
            }
            timings.append(String(format: "%@ %.2f", name, best * 1000))
        }
        record("chatMessagePhoto") { drawChatMessagePhoto(arguments: $0, data: $1, scale: $2) }
        record("chatMessageWebFilePhoto") { drawChatMessageWebFilePhoto(arguments: $0, data: $1, scale: $2, useActualDimensions: false) }
        record("chatMessageWebFilePhoto.actual") { drawChatMessageWebFilePhoto(arguments: $0, data: $1, scale: $2, useActualDimensions: true) }
        record("chatMessageSlotSticker") { drawPrerenderedSticker(arguments: $0, data: $1, scale: $2) }
        record("chatMessageDiceSticker") { drawPrerenderedSticker(arguments: $0, data: $1, scale: $2) }
        record("chatMessageStickerPackThumbnail") { drawChatMessageStickerPackThumbnail(arguments: $0, data: $1, scale: $2, fullSizeData: $1.fullSizeData) }
        record("chatWebpageSnippetPhoto") { drawChatWebpageSnippetPhoto(arguments: $0, data: $1, scale: $2, applyOrientation: false) }
        record("chatWebpageSnippetPhoto.oriented") { drawChatWebpageSnippetPhoto(arguments: $0, data: $1, scale: $2, applyOrientation: true) }
        record("chatSecretMessageVideo") { drawChatSecretMessageVideo(arguments: $0, data: $1, scale: $2) }
        record("mediaGridMessagePhoto") { drawMediaGridMessagePhoto(arguments: $0, data: $1, scale: $2) }
        record("chatMessageVideoThumbnail") { drawChatMessageVideoThumbnail(arguments: $0, data: $1, scale: $2) }
        record("mediaGridMessageVideo") { drawMediaGridMessageVideo(arguments: $0, data: $1, scale: $2) }
        record("chatSecretPhoto") { drawChatSecretPhoto(arguments: $0, data: $1, scale: $2, onlyThumbnail: false) }
        record("chatSecretPhoto.thumbnail") { drawChatSecretPhoto(arguments: $0, data: $1, scale: $2, onlyThumbnail: true) }
        record("chatMessageImageFile") { drawChatMessageImageFile(arguments: $0, data: $1, scale: $2) }
        record("chatMessagePhotoThumbnail") { drawChatMessagePhotoThumbnail(arguments: $0, data: $1, scale: $2) }
        record("settingsBuiltinWallpaperImage") { MediaUtilsGoldenLab.drawBuiltinWallpaper?($0, $1, $2) }
        record("instantPageImageFile") { drawInstantPageImageFile(arguments: $0, data: $1, scale: $2) }
        record("chatMapSnapshotImage") { arguments, data, _ in drawChatMapSnapshotImage(arguments: arguments, data: data) }
        return (lines, timings)
    }
}
#endif
