import Foundation

public struct EditedVideoData: Equatable {
    public let originalUrl: URL
    public var trimStart: Double
    public var trimEnd: Double
    public var isMuted = false
    public var tools: [EditVideoTool: Int] = [:]
    public var tint = EditVideoTint()
    public var orientation = EditVideoOrientation.up
    public var crop: CGRect?
    public var paintings: [EditImageDrawTouch] = []
    public var entities: [EditImageCanvasEntity] = []
    public var quality: EditVideoQuality?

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
