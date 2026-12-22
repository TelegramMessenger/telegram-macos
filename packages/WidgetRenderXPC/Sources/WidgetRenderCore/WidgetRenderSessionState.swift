import Foundation
import WidgetRenderContract

public struct WidgetRenderStartupGate: Equatable {
    public private(set) var waitsForContent = true
    private var taskDepth = 0
    private var hasOperations = false

    public init() {}

    public mutating func reset() {
        waitsForContent = true
        taskDepth = 0
        hasOperations = false
    }

    public mutating func receive(_ json: String) {
        guard waitsForContent, json.utf8.count <= WidgetRenderLimits.maxMessageBytes else { return }
        switch Self.messageType(json) {
        case "beginTask":
            taskDepth += 1
        case "endTask":
            taskDepth = max(0, taskDepth - 1)
            if taskDepth == 0, hasOperations { waitsForContent = false }
        case "ops":
            hasOperations = true
            if taskDepth == 0 { waitsForContent = false }
        case "query":
            waitsForContent = false
        default:
            break
        }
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

    public private(set) var width: Double
    public private(set) var height: Double
    public private(set) var canvasWidth: Double
    public private(set) var canvasHeight: Double
    public private(set) var scale: Double
    public private(set) var top: Double = 0
    private var viewportTop: Double?
    private var viewportHeight: Double?

    public static func canvasHeight(for height: Double) -> Double {
        return max(step, (height / step).rounded(.up) * step)
    }

    public init(width: Double, height: Double, scale: Double, windowThreshold: Double = WidgetRenderLimits.windowThreshold, margin: Double = WidgetRenderStageLayout.defaultMargin) {
        let clampedWidth = width.isFinite ? min(WidgetRenderLimits.maxWidth, max(1, width)) : 1
        let clampedHeight = height.isFinite ? min(WidgetRenderLimits.maxHeight, max(1, height)) : 1
        let clampedScale = scale.isFinite ? min(4, max(1, scale)) : 1
        self.width = clampedWidth
        self.height = clampedHeight
        self.scale = clampedScale
        self.canvasWidth = clampedWidth
        self.canvasHeight = Self.canvasHeight(for: clampedHeight)
        _ = update(force: true, windowThreshold: windowThreshold, margin: margin)
    }

    public var pixelSize: (width: Int, height: Int) {
        return WidgetSurfaceLayout.pixelSize(width: canvasWidth, height: canvasHeight, scale: scale) ?? (0, 0)
    }

    public func isWindowed(threshold: Double = WidgetRenderLimits.windowThreshold) -> Bool {
        return height > threshold
    }

    public mutating func resize(width: Double, height: Double, scale: Double, windowThreshold: Double = WidgetRenderLimits.windowThreshold, margin: Double = WidgetRenderStageLayout.defaultMargin) -> Bool {
        guard WidgetRenderLimits.acceptsSize(width: width, height: height, scale: scale) else { return false }
        let nextWidth = max(1, width)
        let nextHeight = max(1, height)
        let nextScale = max(1, scale)
        guard nextWidth != self.width || nextHeight != self.height || nextScale != self.scale else {
            return false
        }
        let rescaled = nextScale != self.scale
        self.width = nextWidth
        self.height = nextHeight
        self.scale = nextScale
        return update(force: rescaled, windowThreshold: windowThreshold, margin: margin)
    }

    public mutating func setViewport(top: Double, height: Double, windowThreshold: Double = WidgetRenderLimits.windowThreshold, margin: Double = WidgetRenderStageLayout.defaultMargin) -> Bool {
        guard WidgetRenderLimits.acceptsViewport(top: top, height: height) else { return false }
        let nextTop = max(0, top)
        let nextHeight = max(1, height)
        if let currentTop = viewportTop, let currentHeight = viewportHeight,
           abs(currentTop - nextTop) < 1, abs(currentHeight - nextHeight) < 1 {
            return false
        }
        viewportTop = nextTop
        viewportHeight = nextHeight
        return update(force: false, windowThreshold: windowThreshold, margin: margin)
    }

    private func wantedCanvasHeight(windowThreshold: Double, margin: Double) -> Double {
        guard isWindowed(threshold: windowThreshold) else {
            return Self.canvasHeight(for: height)
        }
        let visible = viewportHeight ?? windowThreshold
        return Self.canvasHeight(for: min(height, visible + 2 * margin))
    }

    private func wantedTop(for targetCanvasHeight: Double, windowThreshold: Double, margin: Double) -> Double {
        guard isWindowed(threshold: windowThreshold), let viewportTop, let viewportHeight else {
            return 0
        }
        let limit = max(0, height - targetCanvasHeight)
        let slack = margin / 4
        let current = min(top, limit)
        let coversAbove = current == 0 || viewportTop >= current + slack
        let coversBelow = current >= limit || viewportTop + viewportHeight <= current + targetCanvasHeight - slack
        if coversAbove && coversBelow {
            return current
        }
        return min(max(0, (viewportTop - margin).rounded(.down)), limit)
    }

    private mutating func update(force: Bool, windowThreshold: Double, margin: Double) -> Bool {
        let wanted = wantedCanvasHeight(windowThreshold: windowThreshold, margin: margin)
        let regrow = force || width != canvasWidth || wanted > canvasHeight || wanted < canvasHeight - 2 * Self.step
        if regrow {
            canvasWidth = width
            canvasHeight = wanted
        }
        top = wantedTop(for: canvasHeight, windowThreshold: windowThreshold, margin: margin)
        return regrow
    }
}

public final class WidgetRenderHelperSession {
    public typealias DrawAdapter = (_ stage: WidgetRenderStageLayout, _ slot: Int) -> (bytesPerRow: Int, pixels: Data)?

    public private(set) var stage: WidgetRenderStageLayout?
    public private(set) var slots = WidgetFrameSlots()
    public private(set) var startup = WidgetRenderStartupGate()
    public private(set) var inputs: [WidgetRemoteInput] = []
    private let draw: DrawAdapter?
    private let slotBusy: (Int) -> Bool

    public init(draw: DrawAdapter? = nil, slotBusy: @escaping (Int) -> Bool = { _ in false }) {
        self.draw = draw
        self.slotBusy = slotBusy
    }

    public func disconnect() {
        stage = nil
        slots.reset(count: 0)
        startup.reset()
        inputs.removeAll()
    }

    public func handle(_ data: Data) -> Data? {
        guard let (id, request) = WidgetRenderWire.decodeRequest(data) else { return nil }
        guard let reply = handle(request),
              let encoded = WidgetRenderWire.encodeReply(reply, operation: request.operation, id: id) else {
            return WidgetRenderWire.encodeRejected(operation: request.operation, id: id)
        }
        return encoded
    }

    public func handle(_ request: WidgetRenderRequest) -> WidgetRenderReply? {
        guard request.isValid else { return nil }
        switch request {
        case let .decodePayload(payload, gzipOnly):
            guard let html = WidgetPayload.decode(payload, gzipOnly: gzipOnly),
                  !html.isEmpty, html.utf8.count <= WidgetRenderLimits.maxPayloadBytes else {
                return nil
            }
            return .payload(html)
        case let .setSize(width, height, scale):
            if var existing = stage {
                let previousPixels = existing.pixelSize
                let regrew = existing.resize(width: width, height: height, scale: scale)
                stage = existing
                let pixels = existing.pixelSize
                guard WidgetSurfaceLayout.acceptable(width: pixels.width, height: pixels.height) else { return nil }
                if regrew || pixels != previousPixels || slots.count == 0 {
                    slots.reset(count: WidgetRenderLimits.initialSlots)
                }
                return .canvas(pixelWidth: pixels.width, pixelHeight: pixels.height, slots: slots.count)
            } else {
                let created = WidgetRenderStageLayout(width: width, height: height, scale: scale)
                let pixels = created.pixelSize
                guard WidgetSurfaceLayout.acceptable(width: pixels.width, height: pixels.height) else { return nil }
                stage = created
                slots.reset(count: WidgetRenderLimits.initialSlots)
                return .canvas(pixelWidth: pixels.width, pixelHeight: pixels.height, slots: slots.count)
            }
        case let .setViewport(top, height):
            guard var existing = stage else { return nil }
            let previousPixels = existing.pixelSize
            let regrew = existing.setViewport(top: top, height: height)
            stage = existing
            let pixels = existing.pixelSize
            guard WidgetSurfaceLayout.acceptable(width: pixels.width, height: pixels.height) else { return nil }
            if regrew || pixels != previousPixels || slots.count == 0 {
                slots.reset(count: WidgetRenderLimits.initialSlots)
            }
            return .canvas(pixelWidth: pixels.width, pixelHeight: pixels.height, slots: slots.count)
        case let .input(event):
            guard stage != nil else { return nil }
            inputs.append(event)
            return .acknowledged
        case let .renderFrame(sizes):
            guard let stage, let draw, slots.count > 0 else { return nil }
            let candidate: Int
            let shouldGrow: Bool
            if let free = slots.free(isInUse: slotBusy) {
                candidate = free
                shouldGrow = false
            } else if slots.canGrow {
                candidate = slots.count
                shouldGrow = true
            } else {
                return nil
            }
            let pixels = stage.pixelSize
            guard let rendered = draw(stage, candidate),
                  WidgetSurfaceLayout.acceptable(width: pixels.width, height: pixels.height, stride: rendered.bytesPerRow, allocation: rendered.pixels.count) else {
                return nil
            }
            if shouldGrow {
                _ = slots.grow()
            }
            let number = slots.send(candidate)
            guard let frame = WidgetRenderFrame(number: number, slot: candidate, width: stage.width, height: stage.height, top: stage.top, scale: stage.scale, sizes: sizes, pixelWidth: pixels.width, pixelHeight: pixels.height, bytesPerRow: rendered.bytesPerRow, pixels: rendered.pixels) else {
                return nil
            }
            return .frame(frame)
        case let .acknowledge(frame):
            return slots.acknowledge(frame) ? .acknowledged : nil
        }
    }
}
