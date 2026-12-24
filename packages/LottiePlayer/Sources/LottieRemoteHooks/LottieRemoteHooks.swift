import Colors
import Foundation
import LottiePlayer
import LottieRenderXPC
import PlatformServices

public enum LottieRemoteHooks {
    public static let maximumOutputSize = 8 * 1024 * 1024

    public static func install(log: ((String) -> Void)? = nil) {
        LottieRenderPool.install(log: log)
        makeLottieRenderer = { data, color, fitzModifier in
            makeRenderer(data, color: color, fitzModifier: fitzModifier).map(RemoteLottieBridge.init)
        }
    }

    public static func makeRenderer(_ data: Data, color: PlatformColor? = nil, fitzModifier: Int32? = nil, maximumOutputSize: Int = LottieRemoteHooks.maximumOutputSize) -> LottieRemoteRenderer? {
        let tint = color.map { $0.sRGB }.map { [Double($0.redComponent), Double($0.greenComponent), Double($0.blueComponent)] }
        let options = LottieRenderOptions(fitzModifier: fitzModifier, color: tint, maximumOutputSize: maximumOutputSize)
        return LottieRenderPool.shared?.makeRenderer(data: data, options: options)
    }
}

private final class RemoteLottieBridge: LottieRendererBridge {
    private let renderer: LottieRemoteRenderer

    init(_ renderer: LottieRemoteRenderer) { self.renderer = renderer }

    var hasTerminalFailure: Bool { renderer.hasTerminalFailure }
    var terminalFailureCheck: () -> Bool { renderer.terminalFailureCheck }
    func startFrame() -> Int32 { renderer.startFrame() }
    func endFrame() -> Int32 { renderer.endFrame() }
    func fps() -> Int32 { renderer.fps() }

    func setColor(_ color: PlatformColor, forKeyPath keyPath: String) {
        let rgb = color.sRGB
        renderer.setColor(keyPath: keyPath, red: Double(rgb.redComponent), green: Double(rgb.greenComponent), blue: Double(rgb.blueComponent))
    }

    func renderFrameIfPossible(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
        renderer.renderFrameIfPossible(with: index, pixels: &pixels, width: width, height: height, bytesPerRow: bytesPerRow)
    }

    func renderFrameWaiting(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool {
        renderer.renderFrameWaiting(with: index, pixels: &pixels, width: width, height: height, bytesPerRow: bytesPerRow, timeout: timeout)
    }
}
