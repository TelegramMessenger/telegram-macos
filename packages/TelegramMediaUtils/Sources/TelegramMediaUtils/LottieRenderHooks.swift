import Foundation

public protocol LottieFrameRenderer: AnyObject {
    func renderFrame(with index: Int32, into buffer: UnsafeMutablePointer<UInt8>, width: Int32, height: Int32, bytesPerRow: Int32)
    func renderFrameIfPossible(with index: Int32, into buffer: UnsafeMutablePointer<UInt8>, width: Int32, height: Int32, bytesPerRow: Int32) -> Bool
    func renderFrameWaiting(with index: Int32, into buffer: UnsafeMutablePointer<UInt8>, width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool
    func endFrame() -> Int32
}

public extension LottieFrameRenderer {
    func renderFrameIfPossible(with index: Int32, into buffer: UnsafeMutablePointer<UInt8>, width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
        renderFrame(with: index, into: buffer, width: width, height: height, bytesPerRow: bytesPerRow)
        return true
    }

    func renderFrameWaiting(with index: Int32, into buffer: UnsafeMutablePointer<UInt8>, width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool {
        return renderFrameIfPossible(with: index, into: buffer, width: width, height: height, bytesPerRow: bytesPerRow)
    }
}

public struct LottieRenderHooks {
    public let makeRenderer: (String) -> LottieFrameRenderer?
    public let makeRendererFromData: (Data, Int32?, Int) -> LottieFrameRenderer?

    public init(makeRenderer: @escaping (String) -> LottieFrameRenderer?, makeRendererFromData: @escaping (Data, Int32?, Int) -> LottieFrameRenderer?) {
        self.makeRenderer = makeRenderer
        self.makeRendererFromData = makeRendererFromData
    }

    private static var installed: LottieRenderHooks?

    public static var shared: LottieRenderHooks {
        guard let hooks = installed else {
            fatalError("LottieRenderHooks.install must be called before lottie rendering is used")
        }
        return hooks
    }

    public static func install(_ hooks: LottieRenderHooks) {
        installed = hooks
    }
}
