import Foundation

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
    }

    enum Channel { case color, luma, chroma }

    static func textures(for frame: CallVideoFrame, make: (CallVideoFrame.Plane, Channel, Int) -> (reference: Reference, texture: Texture)?) -> (layout: TextureLayout, references: [Reference])? {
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
