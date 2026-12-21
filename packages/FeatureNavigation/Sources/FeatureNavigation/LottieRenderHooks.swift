import Foundation

public protocol LottieFrameRenderer: AnyObject {
    func renderFrameIfPossible(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool
    func renderFrameWaiting(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool
    func endFrame() -> Int32
}

public extension LottieFrameRenderer {
    func renderFrameWaiting(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool {
        return renderFrameIfPossible(with: index, pixels: &pixels, width: width, height: height, bytesPerRow: bytesPerRow)
    }
}

public enum LottieFramePixels {
    public static func fit(_ pixels: [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
        guard width > 0, height > 0, Int(bytesPerRow) >= Int(width) * 4 else {
            return false
        }
        let (length, overflow) = Int(bytesPerRow).multipliedReportingOverflow(by: Int(height))
        return !overflow && pixels.count >= length
    }
}

public struct LottieRenderHooks {
    public let makeRendererFromData: (Data, Int32?, Int) -> LottieFrameRenderer?

    public init(makeRendererFromData: @escaping (Data, Int32?, Int) -> LottieFrameRenderer?) {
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
