import Foundation
import LoomUI
import LottieFrameStorage
import LottieRenderXPC
import PlatformServices
import SwiftSignalKit

final class WebmFrameSourceRenderer: RenderContainer {
    private let animation: LottieAnimation
    private let session: LottieFrameSourceSession
    private let detectedEnd = Atomic<Int32?>(value: nil)
    private let terminalFailure = Atomic<Bool>(value: false)

    init(animation: LottieAnimation, session: LottieFrameSourceSession) {
        (self.animation, self.session) = (animation, session)
        let initial = session.endFrame()
        if initial > 0 { _ = detectedEnd.swap(initial) }
    }

    var hasTerminalFailure: Bool { terminalFailure.with { $0 } || session.hasTerminalFailure }
    var fps: Int { max(1, min(30, Int(session.fps()))) }
    var mainFps: Int { 1 }
    var startFrame: Int32 { 0 }
    var endFrame: Int32 { detectedEnd.with { $0 } ?? (session.endFrame() > 0 ? session.endFrame() : 180) }

    func markFinished() { if animation.liveTime > 0 { session.park() } }
    func renderWaiting(at frame: Int32, timeout: TimeInterval) -> RenderedFrame? {
        if case let .value(rendered) = renderFrame(at: frame, timeout: timeout) { return rendered }
        return nil
    }
    func render(at frameIndex: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame? { renderWaiting(at: frameIndex, timeout: 5) }
    func renderResult(at frameIndex: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderFrameResult { renderFrame(at: frameIndex, timeout: 5) }

    private func renderFrame(at frameIndex: Int32, timeout: TimeInterval) -> RenderFrameResult {
        guard !hasTerminalFailure else { return .failed }
        if let end = detectedEnd.with({ $0 }), frameIndex >= end { return .end }
        let width = Int(animation.size.width) * animation.backingScale, height = Int(animation.size.height) * animation.backingScale
        let bytesPerRow = LoomBitmap.rowBytes(width), bufferSize = height * bytesPerRow
        guard width > 0, height > 0, bufferSize > 0,
              var pixels = LottieFrameBufferPool.shared.take(bufferSize), pixels.count >= bufferSize else { return .failed }
        defer { LottieFrameBufferPool.shared.give(pixels, size: bufferSize) }
        switch session.renderWebm(frame: frameIndex, pixels: &pixels, width: Int32(width), height: Int32(height), bytesPerRow: Int32(bytesPerRow), timeout: timeout) {
        case let .frame(isLast, total):
            if let found = total.flatMap({ $0 > 0 ? Int32($0) : nil }) ?? (isLast ? frameIndex + 1 : nil) { _ = detectedEnd.modify { $0 ?? found } }
            return .value(RenderedPixelFrame(key: animation.key, frame: frameIndex, fps: fps, size: animation.size, pixels: pixels, backingScale: animation.backingScale))
        case let .end(total):
            if let found = total.flatMap({ $0 > 0 ? Int32($0) : nil }) ?? (frameIndex > 0 ? frameIndex : nil) {
                _ = detectedEnd.modify { min($0 ?? found, found) }
            }
            return .end
        case .failed:
            _ = terminalFailure.swap(true)
            return .failed
        }
    }
}
