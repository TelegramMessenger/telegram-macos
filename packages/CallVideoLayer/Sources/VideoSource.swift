import Foundation
import MetalKit
import CoreVideo
import SwiftSignalKit


public final class VideoSourceOutput {
    open class DataBuffer {
        public init() {
        }
    }
    
    public final class BiPlanarTextureLayout {
        public let y: MTLTexture
        public let uv: MTLTexture
        
        public init(y: MTLTexture, uv: MTLTexture) {
            self.y = y
            self.uv = uv
        }
    }
    
    public final class BGRATextureLayout {
        public let bgra: MTLTexture
        
        public init(bgra: MTLTexture) {
            self.bgra = bgra
        }
    }
    
    public enum TextureLayout {
        case bgra(BGRATextureLayout)
        case biPlanar(BiPlanarTextureLayout)
    }
    
    public final class NativeDataBuffer: DataBuffer {
        private let pixelBufferValue: CVPixelBuffer
        
        public init(pixelBuffer: CVPixelBuffer) {
            self.pixelBufferValue = pixelBuffer
        }
    }
    
    public let frame: CallVideoFrame
    public let textureLayout: TextureLayout
    public let dataBuffer: DataBuffer
    public private(set) var textureReferences: [CVMetalTexture]
    private let textureCache: CVMetalTextureCache?
    
    public init(frame: CallVideoFrame, textureLayout: TextureLayout, dataBuffer: DataBuffer, textureReferences: [CVMetalTexture] = [], textureCache: CVMetalTextureCache? = nil) {
        self.frame = frame
        self.textureLayout = textureLayout
        self.dataBuffer = dataBuffer
        self.textureReferences = textureReferences
        self.textureCache = textureCache
    }
    
    deinit {
        self.textureReferences.removeAll()
    }
}

public protocol VideoSource: AnyObject {
    typealias Output = VideoSourceOutput
    
    var currentOutput: Output? { get }
    
    func addOnUpdated(_ f: @escaping () -> Void) -> Disposable
}

public enum CallVideoTuning {
    public static let isOptimized: Bool = !ProcessInfo.processInfo.arguments.contains("-CallVideoLegacy")
}
