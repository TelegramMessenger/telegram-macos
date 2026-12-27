import BoundedInflateNative
import Foundation
import LottieRenderCore
import LottieRenderHelper
import TelegramRust
import TLottieNative

package final class PortableLottieAnimation: LottieAnimationRendering {
    private let json: [UInt8]
    private let size: tlottie_native_size
    private let drawing: LottieMemoryGate.Drawing
    private let gate: LottieMemoryGate?
    private var colors: [LottieColorValue] = []
    private var hasNewColors = false

    package init?(json: String, gate: LottieMemoryGate? = nil) {
        self.json = Array(json.utf8)
        self.gate = gate
        guard gate?.opens(self.json.count) != false, let animation = Self.open(self.json) else { return nil }
        size = tlottie_native_measure(animation)
        drawing = LottieMemoryGate.Drawing(animation, fileBytes: self.json.count)
        gate?.add(drawing)
    }

    deinit { gate?.remove(drawing) }

    private static func open(_ json: [UInt8]) -> OpaquePointer? { tlottie_native_open(json, json.count) }

    package var lottieTiming: (start: Int32, end: Int32, fps: Int32) { (0, size.frames, size.rate) }

    package func setColor(_ color: LottieColorValue) {
        colors.removeAll { $0.keyPath == color.keyPath }
        colors.append(color)
        hasNewColors = true
    }

    package func draw(_ batch: LottieFrameBatch, onto surface: AnyObject) -> Bool { false }

    package func renderedFrame(_ index: Int32, width: Int32, height: Int32, bytesPerRow: Int32) -> Data? {
        guard LottieRenderLimits.isValidFrame(width: width, height: height, bytesPerRow: bytesPerRow) else { return nil }
        guard gate?.use(drawing, frame: LottieRenderLimits.byteCount(height: height, bytesPerRow: bytesPerRow)) ?? true,
              let animation = opened() else { return nil }
        var pixels = [UInt8](repeating: 0, count: LottieRenderLimits.byteCount(height: height, bytesPerRow: bytesPerRow))
        return tlottie_native_draw(animation, index, &pixels, width, height, bytesPerRow) ? Data(pixels) : nil
    }

    private func opened() -> OpaquePointer? {
        guard hasNewColors || drawing.animation == nil else { return drawing.animation }
        drawing.replace(with: nil)
        guard let next = Self.open(colors.isEmpty ? json : painted()) else { return nil }
        hasNewColors = false
        drawing.replace(with: next)
        return drawing.animation
    }

    private func painted() -> [UInt8] {
        var input: [UInt8] = []
        func add(_ value: UInt64) { input += stride(from: 0, to: 64, by: 8).map { UInt8(truncatingIfNeeded: value >> $0) } }
        add(UInt64(colors.count))
        for color in colors {
            for component in [color.red, color.green, color.blue] { add(Double(component).bitPattern) }
            add(UInt64(color.keyPath.utf8.count))
            input += color.keyPath.utf8
        }
        input += json
        return telegram_sticker_key_paths(0, input, input.count).bytes ?? json
    }
}

extension LottieHelperCore {
    package static func portable(gate: LottieMemoryGate? = nil) -> LottieHelperCore {
        LottieHelperCore(load: { [weak gate] in PortableLottieAnimation(json: $0, gate: gate) }, inflateGzip: { [weak gate] in
            guard let json = NativeBoundedInflate.decompress($0, format: .gzip, maximumOutputSize: $1), gate?.opens(json.count) != false else { return nil }
            return json
        })
    }
}
