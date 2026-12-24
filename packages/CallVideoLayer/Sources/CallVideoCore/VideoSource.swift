import Foundation
import PlatformServices

public class CallVideoOutput<Texture, Reference> {
    open class DataBuffer {
        public init() {}
    }

    public final class BiPlanarTextureLayout {
        public let y: Texture
        public let uv: Texture

        public init(y: Texture, uv: Texture) {
            self.y = y
            self.uv = uv
        }
    }

    public final class BGRATextureLayout {
        public let bgra: Texture

        public init(bgra: Texture) { self.bgra = bgra }
    }

    public enum TextureLayout {
        case bgra(BGRATextureLayout)
        case biPlanar(BiPlanarTextureLayout)
        case software(PlatformImage)
    }

    public enum Channel { case color, luma, chroma }

    public static func presentation(for frame: CallVideoFrame, hardware: () -> (layout: TextureLayout, references: [Reference])?,
                                    pixels: () -> CallVideoFrame.Pixels?) -> (layout: TextureLayout, references: [Reference])? {
        if let textures = hardware() { return textures }
        guard frame.fitsSoftwareRenderer, let pixels = pixels(), let image = frame.render(pixels) else { return nil }
        return (.software(image), [])
    }

    public static func textures(for frame: CallVideoFrame, make: (CallVideoFrame.Plane, Channel, Int) -> (reference: Reference, texture: Texture)?) -> (layout: TextureLayout, references: [Reference])? {
        switch frame.pixelLayout {
        case let .bgra(plane):
            guard let color = make(plane, .color, 0) else { return nil }
            return (.bgra(.init(bgra: color.texture)), [color.reference])
        case let .biPlanar(y, uv):
            guard let luma = make(y, .luma, 0), let chroma = make(uv, .chroma, 1) else { return nil }
            return (.biPlanar(.init(y: luma.texture, uv: chroma.texture)), [luma.reference, chroma.reference])
        }
    }

    public let frame: CallVideoFrame
    public let textureLayout: TextureLayout
    public let dataBuffer: DataBuffer
    public private(set) var textureReferences: [Reference]

    public init(frame: CallVideoFrame, textureLayout: TextureLayout, dataBuffer: DataBuffer, textureReferences: [Reference]) {
        self.frame = frame
        self.textureLayout = textureLayout
        self.dataBuffer = dataBuffer
        self.textureReferences = textureReferences
    }

    deinit {
        textureReferences.removeAll()
    }
}

public enum CallVideoTuning {
    public static let isOptimized: Bool = !ProcessInfo.processInfo.arguments.contains("-CallVideoLegacy")
}

public final class CallVideoSubscription {
    private final class Token {
        var cancel: (() -> Void)?
        var delivered = false
    }

    private var active: Token?

    public init() {}

    deinit { stop() }

    public func stop() {
        let previous = active
        active = nil
        previous?.cancel?()
    }

    @discardableResult
    public func start<Frame>(_ subscribe: (@escaping (Frame) -> Void) -> () -> Void,
                             receive: @escaping (Frame) -> Void) -> Bool {
        guard active == nil else { return false }
        let token = Token()
        active = token
        let cancel = subscribe { [weak self, weak token] frame in
            guard let token, self?.active === token else { return }
            token.delivered = true
            receive(frame)
        }
        guard active === token else {
            cancel()
            return false
        }
        token.cancel = cancel
        return !token.delivered
    }
}
