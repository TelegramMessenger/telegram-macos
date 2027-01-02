import Foundation
@_spi(WidgetRenderCore) import WidgetRenderContract

public struct WidgetRenderStartupGate: Equatable {
    private static let initialState: [UInt8] = [1, 0, 0, 0, 0, 0, 0, 0, 0, 0]

    private var state = WidgetRenderStartupGate.initialState
    public var waitsForContent: Bool { state[0] != 0 }

    public init() {}
    public mutating func reset() { state = Self.initialState }

    public mutating func receive(_ json: String) {
        let count = json.utf8.count
        guard waitsForContent, count <= WidgetRenderLimits.maxMessageBytes else { return }
        let kind = Self.messageType(json).flatMap { $0.utf8.count <= 16 ? Array($0.utf8) : nil } ?? []
        _ = WidgetRustRule.step(.startupGateReceive, &state, [WidgetRustRule.u(count)], tail: kind)
    }

    public static func messageType(_ json: String) -> String? {
        for type in ["beginTask", "endTask", "ops", "query"] {
            if json.hasPrefix("{\"type\":\"\(type)\"") { return type }
        }
        return ((try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any])?["type"] as? String
    }
}

public struct WidgetRenderStageLayout: Equatable {
    public static let step: Double = 128
    public static let defaultMargin: Double = 512

    private var state: [UInt8]

    public var width: Double { WidgetRustRule.f64(state, at: 0) }
    public var height: Double { WidgetRustRule.f64(state, at: 8) }
    public var canvasWidth: Double { WidgetRustRule.f64(state, at: 16) }
    public var canvasHeight: Double { WidgetRustRule.f64(state, at: 24) }
    public var scale: Double { WidgetRustRule.f64(state, at: 32) }
    public var top: Double { WidgetRustRule.f64(state, at: 40) }
    public var pixelSize: (width: Int, height: Int) { WidgetSurfaceLayout.pixelSize(width: canvasWidth, height: canvasHeight, scale: scale) ?? (0, 0) }

    public static func canvasHeight(for height: Double) -> Double {
        guard let values = WidgetRustRule.f64s(.stageCanvasHeight, WidgetRustRule.words([height.bitPattern]), count: 1) else { preconditionFailure() }
        return values[0]
    }

    public init(width: Double, height: Double, scale: Double, windowThreshold: Double = WidgetRenderLimits.windowThreshold, margin: Double = WidgetRenderStageLayout.defaultMargin) {
        let args = [width, height, scale, windowThreshold, margin].map(\.bitPattern)
        guard let initial = WidgetRustRule.call(.stageLayoutInit, WidgetRustRule.words(args), 65) else { preconditionFailure() }
        state = initial
    }

    public func isWindowed(threshold: Double = WidgetRenderLimits.windowThreshold) -> Bool { height > threshold }

    public mutating func resize(width: Double, height: Double, scale: Double, windowThreshold: Double = WidgetRenderLimits.windowThreshold, margin: Double = WidgetRenderStageLayout.defaultMargin) -> Bool {
        WidgetRustRule.decide(.stageLayoutResize, &state, [width, height, scale, windowThreshold, margin].map(\.bitPattern)) == true
    }

    public mutating func setViewport(top: Double, height: Double, windowThreshold: Double = WidgetRenderLimits.windowThreshold, margin: Double = WidgetRenderStageLayout.defaultMargin) -> Bool {
        WidgetRustRule.decide(.stageLayoutViewport, &state, [top, height, windowThreshold, margin].map(\.bitPattern)) == true
    }
}
