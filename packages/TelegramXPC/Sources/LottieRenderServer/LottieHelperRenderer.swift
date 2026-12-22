import BoundedInflateNative
import Foundation
import LottieRenderHelper
import TLottie

extension TLottieBridge: LottieAnimationRendering {
    package var lottieTiming: (start: Int32, end: Int32, fps: Int32) { (startFrame(), endFrame(), fps()) }

    package func setColor(keyPath: String, red: Double, green: Double, blue: Double) {
        setColor(NSColor(deviceRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: 1), forKeyPath: keyPath)
    }

    package func renderedFrame(_ index: Int32, width: Int32, height: Int32, bytesPerRow: Int32) -> Data? {
        frameData(index: index, width: width, height: height, bytesPerRow: bytesPerRow)
    }
}

extension LottieHelperCore {
    package static func tlottie() -> LottieHelperCore {
        LottieHelperCore(load: { TLottieBridge(json: $0) }, inflateGzip: {
            NativeBoundedInflate.decompress($0, format: .gzip, maximumOutputSize: $1)
        })
    }
}

