import Foundation
import LottieRenderCore
@testable import PlatformServices

final class LocalLottie {
    private let helper = LottieHelper()
    private var colors: [LottieColorValue] = []
    private let animation: LottieIsolatedAnimation

    init?(json: String, options: LottieRenderOptions = LottieRenderOptions()) {
        guard let encoded = try? JSONEncoder().encode(options),
              let reply = Self.answer(helper, .open(input: Data(json.utf8), options: encoded)).flatMap({ LottieIsolatedAnimation($0) }) else { return nil }
        animation = reply
    }

    var lottieTiming: (start: Int32, end: Int32, fps: Int32) { (animation.start, animation.end, animation.fps) }

    func setColor(_ color: LottieColorValue) {
        colors.removeAll { $0.keyPath == color.keyPath }
        colors.append(color)
    }

    func renderedFrame(_ index: Int32, width: Int32, height: Int32, bytesPerRow: Int32) -> Data? {
        guard let batch = LottieFrameBatch(frame: index, count: 1, step: 1, width: width, height: height, bytesPerRow: bytesPerRow) else { return nil }
        return Self.answer(helper, .render(id: animation.id, batch: batch, colors: colors)).map { $0.prefix(batch.byteCount) }
    }

    private static func answer(_ helper: LottieHelper, _ payload: LottiePayload) -> Data? {
        try? helper.answer(IsolatedHelperRequest(id: 1, operation: payload.operation.id, payload: payload.encode(), timeLimit: 8)).get()
    }
}
