import Foundation
import PlatformServices

final class StageTestObservation: PlatformObservation {
    func cancel() {}
}

final class StageTestWindow: PlatformWindow {
    let frame = CGRect.zero
    let isKeyWindow = false
    let canBecomeKey = false
    let windowNumber = 7
    let backingScaleFactor: CGFloat = 2
    let visibleScreenFrame: CGRect? = nil
    let contentHost: PlatformHost? = nil
    let pointerLocation = CGPoint.zero
    let isExposed = true
    func hasFocus(in host: PlatformHost) -> Bool { false }
    func orderFrontRegardless() {}
    func setCaptureExclusion(_ rect: CGRect?) -> Bool { false }
    func convertToScreen(_ rect: CGRect) -> CGRect { rect }
    func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
    func host(at point: CGPoint) -> PlatformHost? { nil }
}

final class StageTestEvent: PlatformInputEvent {
    let pointer: PlatformStagePointer?
    let scroll: PlatformStageScroll?

    init(pointer: PlatformStagePointer? = nil, scroll: PlatformStageScroll? = nil) {
        (self.pointer, self.scroll) = (pointer, scroll)
    }

    var kind: PlatformEventKind { pointer?.kind ?? .scroll }
    var modifiers: PlatformModifierFlags { pointer?.modifiers ?? [] }
    var locationInWindow: CGPoint { pointer?.location ?? scroll?.location ?? .zero }
    var clickCount: Int { pointer?.clickCount ?? 0 }
    var timestamp: TimeInterval { 0 }
    var hostWindow: PlatformWindow? { nil }
    var stage: Int { 0 }
    var isARepeat: Bool { false }
    var characters: String? { nil }
    var charactersIgnoringModifiers: String? { nil }
    var scrollingDeltaX: CGFloat { 0 }
    var scrollingDeltaY: CGFloat { 0 }
    var hasPreciseScrollingDeltas: Bool { false }
    var keyPress: UInt16? { nil }
    var scrollPhase: PlatformScrollPhase { .none }
    var momentumScrollPhase: PlatformScrollPhase { .none }
    var deltaX: CGFloat { 0 }
    var deltaY: CGFloat { 0 }
}

final class StageTestHost: PlatformHost {
    let name: String
    let children: [StageTestHost]
    var delivered: [StageTestEvent] = []
    var onDeliver: (() -> Void)?
    var frame = CGRect.zero
    var isHidden = false
    var alphaValue: CGFloat = 1

    init(_ name: String, _ children: [StageTestHost] = []) {
        (self.name, self.children) = (name, children)
    }

    var bounds: CGRect { frame }
    var exposedBounds: CGRect { frame }
    var isConcealed: Bool { false }
    var isFlipped: Bool { true }
    var hostWindow: PlatformWindow? { nil }
    var parentHost: PlatformHost? { nil }
    var subhosts: [PlatformHost] { children }
    func isWithin(_ ancestor: PlatformHost) -> Bool { false }
    func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint { point }
    func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint { point }
    func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect { rect }
    func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { rect }
    func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {}
    func removeFromSuperview() {}
    func host(at point: CGPoint) -> PlatformHost? { self }
    func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation { StageTestObservation() }
    func observeHostWindow(_ changed: @escaping (PlatformWindow?) -> Void) -> PlatformObservation { StageTestObservation() }

    func deliver(_ event: PlatformInputEvent) {
        (event as? StageTestEvent).map { delivered.append($0) }
        onDeliver?()
    }
}

final class StageTestStage: PlatformWidgetStage {
    let window: PlatformWindow = StageTestWindow()
    let content: PlatformHost
    let contentFrame = CGRect.zero
    let rootLayer: AnyObject? = nil
    var target: StageTestHost?
    var hits: [CGPoint] = []

    init(_ content: StageTestHost, target: StageTestHost? = nil) {
        (self.content, self.target) = (content, target)
    }

    func applyCanvas(size: CGSize, scale: CGFloat) {}
    func setContentFrame(_ frame: CGRect) {}
    func windowPoint(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x + 100, y: 50 - point.y) }
    func close() {}

    func hit(_ point: CGPoint) -> PlatformHost? {
        hits.append(point)
        return target
    }

    func event(_ pointer: PlatformStagePointer) -> PlatformInputEvent? { StageTestEvent(pointer: pointer) }
    func event(_ scroll: PlatformStageScroll) -> PlatformInputEvent? { StageTestEvent(scroll: scroll) }
}

final class StageTestSurface: PlatformSurface {
    var frame: CGRect
    var parentSurface: PlatformSurface?
    var isShown: Bool { true }
    var shownOpacity: Float { 1 }
    var fillAlpha: CGFloat { 0 }
    var hasContents: Bool { false }
    var isMoving: Bool { false }
    var childSurfaces: [PlatformSurface] { [] }

    init(_ frame: CGRect, parent: PlatformSurface? = nil) {
        (self.frame, parentSurface) = (frame, parent)
    }
}

class StageTestFrame: PlatformFrameSurface {
    var width: Int
    var height: Int
    var bytesPerRow: Int
    var pixelFormat: UInt32 = 0x42475241
    var bytesPerElement = 4
    var planeCount = 0
    var isInUse = false
    var reads = 0
    var changes: [String] = []
    var allocationSize: Int {
        reads += 1
        return bytesPerRow * height
    }

    required init(_ width: Int, _ height: Int) { (self.width, self.height, bytesPerRow) = (width, height, width * 4) }

    func removeAllAttachments() { changes.append("clear") }
    func tagSRGB() { changes.append("sRGB") }
    func copyBytes(offset: Int, count: Int) -> Data? { nil }
    func readOnlyBytes(count: Int) -> Data? { nil }
    func zeroBytes(offset: Int, count: Int) -> Bool { false }
    func writeBytes(_ data: Data, range: Range<Int>, at offset: Int) -> Bool { false }
    func writeRows(_ data: Data, from sourceOffset: Int, sourceRow: Int, rowBytes: Int, rows: Int, at offset: Int, targetRow: Int) -> Bool { false }
    func planes<Plane>(_ make: (_ width: Int, _ height: Int, _ bytesPerRow: Int, _ bytesPerElement: Int, _ offset: Int) -> Plane) -> [Plane]? { nil }
}
