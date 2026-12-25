import Colors
import Foundation
import LottieRenderXPC
import PlatformServices
#if os(macOS)
import PlatformMac
#endif

public enum LottieRemoteHooks {
    public static func install(log: ((String) -> Void)? = nil) {
        LottieRenderPool.install(log: log)
        makeLottieRenderer = { data, color, fitzModifier in makeRenderer(data, color: color, fitzModifier: fitzModifier) }
    }

    public static func makeRenderer(_ data: Data, color: PlatformColor? = nil, fitzModifier: Int32? = nil, maximumOutputSize: Int = 8 * 1024 * 1024) -> LottieRemoteRenderer? {
        let tint = color.map { $0.sRGB }.map { [Double($0.redComponent), Double($0.greenComponent), Double($0.blueComponent)] }
        let options = LottieRenderOptions(fitzModifier: fitzModifier, color: tint, maximumOutputSize: maximumOutputSize)
        return LottieRenderPool.shared?.makeRenderer(data: data, options: options)
    }
}

extension LottieRemoteRenderer: LottieRendererBridge {
    public func setColor(_ color: PlatformColor, forKeyPath keyPath: String) {
        #if os(macOS)
        guard let rgb = color.deviceRGB else { return }
        #else
        let rgb = color.sRGB
        #endif
        setColor(keyPath: keyPath, red: Double(rgb.redComponent), green: Double(rgb.greenComponent), blue: Double(rgb.blueComponent))
    }
}
