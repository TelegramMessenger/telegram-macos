import BoundedInflateNative
import Foundation
import IOSurface
import IsolatedXPC
import LottieRenderBootstrap
import LottieRenderCore
import LottieRenderHelper
import PlatformServices
import TLottie

public enum LottieRenderService {
    public static func run() -> Never {
        let core = LottieHelperCore.tlottie()
        XPCIsolatedHelper.run(.lottieRender, prepare: warmUp, willServe: { _ = lottie_render_bootstrap_drop() }) { request, isCancelled in
            #if DEBUG
            if LottieOperation(request.operation) == .bootstrapStatus { return .success(bootstrapStatus()) }
            #endif
            return core.answer(request, isCancelled: isCancelled)
        }
    }

    private static func warmUp() {
        if let surface = IOSurface(properties: [.width: 16, .height: 1, .bytesPerElement: 4]), surface.lock(options: [], seed: nil) == kIOReturnSuccess {
            surface.unlock(options: [], seed: nil)
        }
        lottie_render_bootstrap_prepare("LottieRenderService")
    }

    #if DEBUG
    private static func bootstrapStatus() -> Data {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = lottie_render_bootstrap_report(&buffer, buffer.count)
        return Data(buffer.prefix(length).map { UInt8(bitPattern: $0) })
    }
    #endif
}

extension LottieHelperCore {
    static func tlottie() -> LottieHelperCore {
        LottieHelperCore(load: { TLottieBridge(json: $0) }, inflateGzip: {
            NativeBoundedInflate.decompress($0, format: .gzip, maximumOutputSize: $1)
        })
    }
}

extension TLottieBridge: LottieAnimationRendering {
    package var lottieTiming: (start: Int32, end: Int32, fps: Int32) { (startFrame(), endFrame(), fps()) }

    package func setColor(_ color: LottieColorValue) {
        setColor(red: color.red, green: color.green, blue: color.blue, forKeyPath: color.keyPath)
    }

    package func renderedFrame(_ index: Int32, width: Int32, height: Int32, bytesPerRow: Int32) -> Data? {
        frameData(index: index, width: width, height: height, bytesPerRow: bytesPerRow)
    }

    package func draw(_ batch: LottieFrameBatch, onto surface: AnyObject) -> Bool {
        guard let surface = surface as? IOSurface, surface.allocationSize >= batch.byteCount, surface.allocationSize <= LottieRenderLimits.maximumSurfaceBytes,
              surface.lock(options: [], seed: nil) == kIOReturnSuccess else { return false }
        defer { surface.unlock(options: [], seed: nil) }
        return batch.render(start: startFrame(), end: endFrame()) { index, offset in
            renderFrame(index: index, surface: surface as IOSurfaceRef, offset: offset, width: batch.width, height: batch.height, bytesPerRow: batch.bytesPerRow)
        }
    }
}
