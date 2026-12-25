import Foundation
import LoomUI
import PlatformServices

public struct ChatLoomDrawnTextFold {
    public let index: Int
    public let size: CGSize
    public let isRevealed: Bool
    public let canReveal: Bool
    public let wrapped: Bool
    public let fadeOrigin: CGFloat?
    public let layered: Bool
    public var blockID: String?
    public var reveal: ChatLoomDrawnTextReveal?
    public var thinking = false
    public var ink: PlatformColor?

    public init(index: Int, size: CGSize, isRevealed: Bool, canReveal: Bool, wrapped: Bool, fadeOrigin: CGFloat?, layered: Bool = false) {
        self.index = index
        self.layered = layered
        self.size = size
        self.isRevealed = isRevealed
        self.canReveal = canReveal
        self.wrapped = wrapped
        self.fadeOrigin = fadeOrigin
    }

    public static let maskInset: CGFloat = 5

    public var collapsed: Bool { !isRevealed }

    public var hidesGlyphs: Bool { canReveal && collapsed && fadeOrigin == nil }

    public var fadeFrame: CGRect {
        CGRect(x: 0, y: 0, width: size.width, height: max(0, size.height - Self.maskInset))
    }

    public var isClipped: Bool { wrapped || canReveal }
}

public struct ChatLoomDrawnTextReveal: Equatable {
    public let from: Int
    public let to: Int
    public let duration: Double
    public let restart: Int

    public init(
        from: Int,
        to: Int,
        duration: Double,
        restart: Int
    ) {
        self.from = from
        self.to = to
        self.duration = duration
        self.restart = restart
    }
}
