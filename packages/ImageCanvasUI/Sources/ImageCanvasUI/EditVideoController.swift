import Cocoa
import AVFoundation
import TGUIKit

public enum EditVideoIcons {
    public static var edit: NSImage {
        return NSImage(resource: .iconEditVideoCrop)
    }
}

public struct EditedVideoData: Equatable {
    public let originalUrl: URL
    public var trimStart: Double
    public var trimEnd: Double
    public var isMuted: Bool
    public var tools: [EditVideoTool: Int]
    public var tint: EditVideoTint
    public var orientation: EditVideoOrientation
    public var crop: CGRect?
    public var paintings: [EditImageDrawTouch]
    public var entities: [EditImageCanvasEntity]
    public var quality: EditVideoQuality?

    public init(originalUrl: URL, trimStart: Double, trimEnd: Double, isMuted: Bool = false, tools: [EditVideoTool: Int] = [:], tint: EditVideoTint = EditVideoTint(), orientation: EditVideoOrientation = .up, crop: CGRect? = nil, paintings: [EditImageDrawTouch] = [], entities: [EditImageCanvasEntity] = [], quality: EditVideoQuality? = nil) {
        self.originalUrl = originalUrl
        self.trimStart = trimStart
        self.trimEnd = trimEnd
        self.isMuted = isMuted
        self.tools = tools
        self.tint = tint
        self.orientation = orientation
        self.crop = crop
        self.paintings = paintings
        self.entities = entities
        self.quality = quality
    }

    public var hasCrop: Bool {
        return orientation != .up || crop != nil
    }

    public var hasPaint: Bool {
        return !paintings.isEmpty || !entities.isEmpty
    }

    public var hasTools: Bool {
        return tools.values.contains(where: { $0 != 0 }) || !tint.isDefault
    }

    public func isTrimmed(duration: Double) -> Bool {
        return trimStart > EditVideoExport.epsilon || trimEnd < duration - EditVideoExport.epsilon
    }

    public func hasChanges(duration: Double) -> Bool {
        return isTrimmed(duration: duration) || isMuted || hasCrop || hasPaint || hasTools || quality != nil
    }
}

final class EditVideoPlayerView: View {
    let playerLayer = AVPlayerLayer()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        playerLayer.videoGravity = .resizeAspect
        layer?.addSublayer(playerLayer)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}

func editedVideoFrameData(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.jpeg" as CFString, 1, nil) else {
        return nil
    }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
        return nil
    }
    return data as Data
}

let editVideoPlayButtonImage: CGImage = generateImage(NSMakeSize(60, 60), rotatedContext: { size, context in
    context.clear(size.bounds)
    context.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
    context.fillEllipse(in: size.bounds)
    context.setFillColor(NSColor.white.cgColor)
    context.move(to: CGPoint(x: 24, y: 18))
    context.addLine(to: CGPoint(x: 24, y: 42))
    context.addLine(to: CGPoint(x: 43, y: 30))
    context.closePath()
    context.fillPath()
})!

func editVideoQualityIcon(_ text: String, color: NSColor) -> CGImage {
    return generateImage(NSMakeSize(30, 30), contextGenerator: { size, context in
        context.clear(size.bounds)
        let rect = NSMakeRect(1, 4, 28, 22).insetBy(dx: 1, dy: 1)
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(2.0 - 1.0 / System.backingScale)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil))
        context.strokePath()
        let font = NSFont.themed(11, weight: .bold)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.textPosition = CGPoint(x: rect.midX - bounds.width / 2.0 - bounds.minX, y: rect.midY - bounds.height / 2.0 - bounds.minY)
        CTLineDraw(line, context)
    })!
}
