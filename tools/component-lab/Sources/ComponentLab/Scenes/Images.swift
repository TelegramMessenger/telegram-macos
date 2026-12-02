import AVFoundation
import AppKit
import ColorPalette
import ImageIO
import LoomCore
import LoomUI
import SwiftSignalKit
import TGUIKit

enum ImagesScene: LabScene {
    static let name = "images"
    static let summary = "TGUIKit ImageView / TransformImageView / AnimatedGradientBackgroundView vs Loom Image, LoomImagePipeline and gradient(type: \"wallpaper\") (K-002)"

    static let size = NSSize(width: 240, height: 120)
    static let pipeline: LoomImagePipeline = {
        let p = LoomImagePipeline()
        p.register("photo:") { _, _, _, deliver in
            LoomImagePipeline.background { deliver(decode(photoData), true) }
            return nil
        }
        return p
    }()

    static let bakedPipeline: LoomImagePipeline = {
        let p = LoomImagePipeline()
        p.register("photo:", baking: { _, size, scale, options, deliver in
            LoomImagePipeline.background {
                let corners = ImageCorners(topLeft: .Corner(options.topLeft), topRight: .Corner(options.topRight), bottomLeft: .Corner(options.bottomLeft), bottomRight: .Corner(options.bottomRight))
                let arguments = TransformImageArguments(corners: corners, imageSize: NSSize(width: 180, height: 120), boundingSize: size, intrinsicInsets: NSEdgeInsets(), scale: scale)
                deliver(legacyRender(arguments, ImageRenderData(nil, photoData, true))?.generateImage(), true)
            }
            return nil
        })
        return p
    }()

    static let progressivePipeline: LoomImagePipeline = {
        let p = LoomImagePipeline()
        p.register("photo:") { _, _, _, deliver in
            LoomImagePipeline.background { deliver(decode(thumbData), false) }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.05) {
                LoomImagePipeline.background { deliver(decode(photoData), true) }
            }
            return nil
        }
        return p
    }()

    static let thumbData: Data = {
        guard let image = decode(photoData), let ctx = CGContext(data: nil, width: 36, height: 24, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return Data() }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 36, height: 24))
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        CGImageDestinationFinalize(dest)
        return data as Data
    }()

    static let photoData: Data = {
        let w = 360, h = 240
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let colors = [CGColor(srgbRed: 0.18, green: 0.45, blue: 0.85, alpha: 1), CGColor(srgbRed: 0.95, green: 0.62, blue: 0.25, alpha: 1)] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: w, y: h), options: [])
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.85))
        for i in 0 ..< 6 { ctx.fillEllipse(in: CGRect(x: 20 + i * 55, y: 40 + (i % 2) * 90, width: 50, height: 50)) }
        let image = ctx.makeImage()!
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        CGImageDestinationFinalize(dest)
        return data as Data
    }()

    static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
    }

    static func cornerContext(kind: Int, radius: Int, scale: CGFloat) -> DrawingContext {
        let context = DrawingContext(size: CGSize(width: CGFloat(radius), height: CGFloat(radius)), scale: scale, clear: true)
        context.withContext { c in
            c.setBlendMode(.copy)
            c.setFillColor(NSColor.black.cgColor)
            let r = CGFloat(radius), d = CGFloat(radius << 1)
            let rect: CGRect
            switch kind {
            case 0: rect = CGRect(x: 0, y: -r, width: d, height: d)
            case 1: rect = CGRect(x: -r, y: -r, width: d, height: d)
            case 2: rect = CGRect(x: 0, y: 0, width: d, height: d)
            default: rect = CGRect(x: -r, y: 0, width: d, height: d)
            }
            c.fillEllipse(in: rect)
        }
        return context
    }

    static func legacyRender(_ arguments: TransformImageArguments, _ data: ImageRenderData) -> DrawingContext? {
        guard let full = data.fullSizeData ?? data.thumbnailData, let image = decode(full) else { return nil }
        let context = DrawingContext(size: arguments.drawingSize, scale: arguments.scale, clear: true)
        let rect = arguments.drawingRect
        let k = max(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
        let fitted = CGSize(width: CGFloat(image.width) * k, height: CGFloat(image.height) * k)
        let fittedRect = CGRect(x: rect.minX + (rect.width - fitted.width) / 2, y: rect.minY + (rect.height - fitted.height) / 2, width: fitted.width, height: fitted.height)
        context.withContext { c in
            c.setBlendMode(.copy)
            c.interpolationQuality = .medium
            c.draw(image, in: fittedRect)
        }
        let corners = arguments.corners
        let list: [(Int, CGFloat, CGPoint)] = [
            (0, corners.topLeft.corner, CGPoint(x: rect.minX, y: rect.minY)),
            (1, corners.topRight.corner, CGPoint(x: rect.maxX - corners.topRight.corner, y: rect.minY)),
            (2, corners.bottomLeft.corner, CGPoint(x: rect.minX, y: rect.maxY - corners.bottomLeft.corner)),
            (3, corners.bottomRight.corner, CGPoint(x: rect.maxX - corners.bottomRight.corner, y: rect.maxY - corners.bottomRight.corner)),
        ]
        for (kind, radius, at) in list where radius > .ulpOfOne {
            context.blt(cornerContext(kind: kind, radius: Int(radius), scale: arguments.scale), at: at)
        }
        return context
    }

    static func transformView(corners: ImageCorners, frame: NSRect, animate: Bool = false) -> TransformImageView {
        let v = TransformImageView(frame: frame)
        let data = ImageRenderData(nil, photoData, true)
        v.setSignal(.single(ImageDataTransformation(data: data, execute: { legacyRender($0, $1) })), animate: animate)
        v.set(arguments: TransformImageArguments(corners: corners, imageSize: NSSize(width: 180, height: 120), boundingSize: frame.size, intrinsicInsets: NSEdgeInsets()))
        return v
    }

    static func progressiveView(frame: NSRect) -> TransformImageView {
        let v = TransformImageView(frame: frame)
        let thumb = ImageDataTransformation(data: ImageRenderData(thumbData, nil, false), execute: { legacyRender($0, $1) })
        let full = ImageDataTransformation(data: ImageRenderData(thumbData, photoData, true), execute: { legacyRender($0, $1) })
        v.setSignal(Signal<ImageDataTransformation, NoError>.single(thumb) |> then(Signal<ImageDataTransformation, NoError>.single(full) |> delay(0.05, queue: Queue.concurrentDefaultQueue())))
        v.set(arguments: TransformImageArguments(corners: ImageCorners(radius: 8), imageSize: NSSize(width: 180, height: 120), boundingSize: frame.size, intrinsicInsets: NSEdgeInsets()))
        return v
    }

    static func canvas(_ views: [NSView]) -> NSView {
        let c = LabCanvas(frame: NSRect(origin: .zero, size: size))
        views.forEach { c.addSubview($0) }
        return c
    }

    static func imageView(_ env: LabEnv, _ name: String?, frame: NSRect?, gravity: CALayerContentsGravity? = nil, animates: Bool = false) -> ImageView {
        let v = ImageView()
        if let gravity { v.contentGravity = gravity }
        v.animates = animates
        v.image = name.flatMap { env.images.image($0) }
        if let frame { v.frame = frame } else { v.sizeToFit(); v.setFrameOrigin(NSPoint(x: 20, y: 20)) }
        return v
    }

    static func first<T: NSView>(_ root: NSView, _ type: T.Type) -> T? {
        if let v = root as? T { return v }
        for s in root.subviews { if let v = first(s, type) { return v } }
        return nil
    }

    static func wrap(_ body: String) -> String {
        "ZStack(alignment: .topLeading) { HStack(spacing: 0) { \(body) }.padding(leading: 20, top: 20) }.frame(width: 240, height: 120).background(.card)"
    }

    static let wallpaperColors = "[\"#7FA381\", \"#FFF5C5\", \"#336F55\", \"#FBE37D\"]"

    static func variants() -> [LabVariant] {
        var out: [LabVariant] = []
        let frame = NSRect(x: 20, y: 20, width: 80, height: 40)
        out.append(LabVariant(name: "icon", size: size, legacy: { canvas([imageView($0, "lab.plus.accent", frame: nil)]) }, loom: wrap("Image(\"lab.plus.accent\")")))
        out.append(LabVariant(name: "fit", size: size, legacy: { canvas([imageView($0, "lab.plus.accent", frame: frame, gravity: .resizeAspect)]) }, loom: wrap("Image(\"lab.plus.accent\").frame(width: 80, height: 40).contentMode(\"fit\")")))
        out.append(LabVariant(name: "fill", size: size, legacy: { canvas([imageView($0, "lab.plus.accent", frame: frame, gravity: .resizeAspectFill)]) }, loom: wrap("Image(\"lab.plus.accent\").frame(width: 80, height: 40).contentMode(\"fill\")")))
        out.append(LabVariant(name: "stretch", size: size, legacy: { canvas([imageView($0, "lab.plus.accent", frame: frame, gravity: .resize)]) }, loom: wrap("Image(\"lab.plus.accent\").frame(width: 80, height: 40).contentMode(\"stretch\")")))
        out.append(LabVariant(name: "center", size: size, legacy: { canvas([imageView($0, "lab.plus.accent", frame: NSRect(x: 20, y: 20, width: 16, height: 16), gravity: .center)]) }, loom: wrap("Image(\"lab.plus.accent\").frame(width: 16, height: 16).contentMode(\"center\")")))
        out.append(LabVariant(name: "crossfade", size: size, legacy: { canvas([imageView($0, "lab.plus.accent", frame: nil, animates: true)]) }, loom: wrap("Image(icon).crossfade()"), decls: "state icon = \"lab.plus.accent\"", animate: .update,
                              perfLegacyUpdate: { root in if let v = first(root, ImageView.self) { v.image = LabImages.draw("lab.close.accent", palette: v.layer?.contents == nil ? dayClassicPalette : dayClassicPalette) } }, perfLoomUpdate: ["icon": .string("lab.close.accent")]))
        out.append(LabVariant(name: "fadein", size: size, legacy: { canvas([imageView($0, nil, frame: NSRect(x: 20, y: 20, width: 24, height: 24), animates: true)]) }, loom: wrap("Image(icon).frame(width: 24, height: 24).crossfade()"), decls: "state icon = \"\"", animate: .update,
                              perfLegacyUpdate: { root in if let v = first(root, ImageView.self) { v.image = LabImages.draw("lab.plus.accent", palette: dayClassicPalette) } }, perfLoomUpdate: ["icon": .string("lab.plus.accent")]))
        let photoFrame = NSRect(x: 20, y: 20, width: 120, height: 80)
        out.append(LabVariant(name: "photo", size: size, legacy: { _ in canvas([transformView(corners: ImageCorners(radius: 8), frame: photoFrame)]) }, loom: wrap("Image(\"photo:\\(i)\").frame(width: 120, height: 80).cornerRadius(8)"), decls: "state i = 0", loomImages: pipeline))
        out.append(LabVariant(name: "photo-baked", size: size, legacy: { _ in canvas([transformView(corners: ImageCorners(radius: 8), frame: photoFrame)]) }, loom: wrap("Image(\"photo:\\(i)\").frame(width: 120, height: 80).cornerRadius(8)"), decls: "state i = 0", loomImages: bakedPipeline))
        out.append(LabVariant(name: "photo-progressive", size: size, legacy: { _ in canvas([progressiveView(frame: photoFrame)]) }, loom: wrap("Image(\"photo:\\(i)\").frame(width: 120, height: 80).cornerRadius(8)"), decls: "state i = 0", loomImages: progressivePipeline))
        out.append(LabVariant(name: "photo-bubble", size: size, legacy: { _ in canvas([transformView(corners: ImageCorners(topLeft: .Corner(14), topRight: .Corner(14), bottomLeft: .Corner(4), bottomRight: .Corner(14)), frame: photoFrame)]) }, loom: wrap("Image(\"photo:0\").frame(width: 120, height: 80).cornerRadius(14).cornerRadius(bottomLeading: 4)"), loomImages: pipeline))
        out.append(LabVariant(name: "photo-square", size: size, legacy: { _ in canvas([transformView(corners: ImageCorners(), frame: NSRect(x: 20, y: 20, width: 80, height: 80))]) }, loom: wrap("Image(\"photo:0\").frame(width: 80, height: 80)"), loomImages: pipeline))
        func protectedView() -> TransformImageView {
            let v = transformView(corners: ImageCorners(radius: 8), frame: photoFrame)
            v.preventsCapture = true
            return v
        }
        let capturable: (NSView) -> Void = { view in
            func visit(_ l: CALayer) {
                if let m = l as? AVSampleBufferDisplayLayer, #available(macOS 10.15, *) { m.preventsCapture = false }
                l.mask.map(visit)
                l.sublayers?.forEach(visit)
            }
            view.layer.map(visit)
        }
        out.append(LabVariant(name: "protected", size: size, legacy: { _ in canvas([protectedView()]) }, loom: wrap("Image(\"photo:0\").frame(width: 120, height: 80).cornerRadius(8).preventsCapture()"), loomImages: pipeline))
        out.append(LabVariant(name: "protected-visible", size: size, legacy: { _ in canvas([transformView(corners: ImageCorners(radius: 8), frame: photoFrame)]) }, loom: wrap("Image(\"photo:0\").frame(width: 120, height: 80).cornerRadius(8).preventsCapture()"), inputs: [.act(legacy: { _ in }, loom: capturable)], loomImages: pipeline))
        out.append(LabVariant(name: "protected-off", size: size, legacy: { _ in canvas([protectedView()]) }, loom: wrap("Image(\"photo:0\").frame(width: 120, height: 80).cornerRadius(8).preventsCapture(p)"), decls: "state p = true", inputs: [.change], legacyChange: { root in first(root, TransformImageView.self)?.preventsCapture = false }, loomChange: ["p": .bool(false)], loomImages: pipeline))
        out.append(LabVariant(name: "protected-on", size: size, legacy: { _ in canvas([transformView(corners: ImageCorners(radius: 8), frame: photoFrame)]) }, loom: wrap("Image(\"photo:0\").frame(width: 120, height: 80).cornerRadius(8).preventsCapture(p)"), decls: "state p = false", inputs: [.change],
           perfLegacyUpdate: { root in first(root, TransformImageView.self)?.preventsCapture = true }, perfLegacyRevert: { root in first(root, TransformImageView.self)?.preventsCapture = false }, perfLoomUpdate: ["p": .bool(true)],
           legacyChange: { root in first(root, TransformImageView.self)?.preventsCapture = true }, loomChange: ["p": .bool(true)], loomImages: pipeline))
        out.append(LabVariant(name: "wallpaper", size: size, legacy: { _ in
            let v = AnimatedGradientBackgroundView()
            v.frame = NSRect(origin: .zero, size: size)
            return canvas([v])
        }, loom: "Rect().frame(width: 240, height: 120).gradient(colors: \(wallpaperColors), type: \"wallpaper\", phase: phase)", decls: "state phase = 0"))
        out.append(LabVariant(name: "wallpaper-morph", size: size, legacy: { _ in
            let v = AnimatedGradientBackgroundView()
            v.frame = NSRect(origin: .zero, size: size)
            return canvas([v])
        }, loom: "Rect().frame(width: 240, height: 120).gradient(colors: \(wallpaperColors), type: \"wallpaper\", phase: phase)", decls: "state phase = 0", animate: .update,
           perfLegacyUpdate: { root in first(root, AnimatedGradientBackgroundView.self)?.animateEvent(transition: .animated(duration: 0.5, curve: .spring)) }, perfLoomUpdate: ["phase": .int(7)]))
        return out
    }
}
