import Colors
import ContentDigest
import Foundation
import LottieRenderCore
import LottieRenderXPC
import PlatformServices

func frameSourceColor(_ color: PlatformColor) -> FrameSourceColor {
    let rgb = color.sRGB
    return FrameSourceColor(red: Double(rgb.redComponent), green: Double(rgb.greenComponent), blue: Double(rgb.blueComponent))
}

public enum LottieRemoteHooks {
    public static func install(log: ((String) -> Void)? = nil) {
        if FrameSourceMediaHooks.backend == nil { FrameSourceMediaHooks.install(IsolatedMediaFrameBackend()) }
        LottieRenderPool.install(log: log)
        installDefaultLottieRenderer { data, color, fitzModifier in
            makeRenderer(data, color: color, fitzModifier: fitzModifier)
        }
    }

    public static func makeRenderer(
        _ data: Data,
        color: PlatformColor? = nil,
        fitzModifier: Int32? = nil,
        maximumOutputSize: Int = 8 * 1024 * 1024
    ) -> (any LottieRendererBridge)? {
        guard !data.isEmpty, maximumOutputSize > 0, let source = FrameSource.shared else { return nil }
        let id = "sha256/" + SHA256Digest.hexadecimal(SHA256Digest.hash(data))
        let desc = FrameSourceDescriptor(contentId: id, fitzModifier: fitzModifier, baseColor: color.map(frameSourceColor))
        return LottieFrameSourceSession(source: source, descriptor: desc, data: data, maximumOutputSize: maximumOutputSize)
    }
}

extension LottieFrameSourceSession: LottieRendererBridge {
    public func renderFrameIfPossible(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
        render(frame: index, pixels: &pixels, width: width, height: height, bytesPerRow: bytesPerRow, timeout: 5)
    }

    public func renderFrameWaiting(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool {
        renderWaiting(frame: index, pixels: &pixels, width: width, height: height, bytesPerRow: bytesPerRow, timeout: timeout)
    }
}
