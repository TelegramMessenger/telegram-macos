import AVFoundation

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
