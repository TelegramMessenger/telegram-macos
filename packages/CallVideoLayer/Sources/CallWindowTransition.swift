import Foundation
import InputDataUI
import LoomAppKit
import LoomCore
import LoomUI
import PlatformServices

protocol CallWindowFlight: AnyObject {
    func show(aboveWindow: Bool)
    func carry(into id: String, landed: @escaping () -> Void)
    func releaseContent()
    func mirror(_ id: String, onto target: LoomKeyframeTarget)
    func finish()
    func close()
}

protocol CallWindowStage: AnyObject {
    associatedtype Flight: CallWindowFlight
    var frame: CGRect { get }
    var contentFrame: CGRect { get }
    var background: PlatformColor { get }
    var isShown: Bool { get }
    var holdsContent: Bool { get }
    var reducesMotion: Bool { get }
    func flightFrame(spanning rects: [CGRect], margin: CGFloat) -> CGRect?
    func raise()
    func popIn()
    func popOut(_ completion: (() -> Void)?)
    func detachContent()
    func orderOut()
    func holdUpdates()
    func holdUpdates(of other: PlatformWindow?)
    func land()
    func makeFlight(_ document: Document, frame: CGRect, state: [String: Value], images: LoomImageSource) -> Flight
}

extension LoomWindowFlight: CallWindowFlight {}
extension LoomWindowStage: CallWindowStage {}

struct CallWindowFlightPlan {
    let opening: Bool
    let source: CGRect?
    let frame: CGRect
    let content: CGRect
    let cornerRadius: CGFloat
    let background: PlatformColor
    let hasSnapshot: Bool

    func state(in screen: CGRect) -> [String: Value] {
        func local(_ rect: CGRect) -> Value {
            .list(CallWindowGeometry.local(rect, in: screen).map { .double($0) })
        }
        return [
            "opening": .bool(opening),
            "source": source.map(local) ?? .null,
            "frame": local(frame),
            "content": local(content),
            "cornerRadius": .double(Double(cornerRadius)),
            "background": .string(hex),
            "snapshot": .bool(hasSnapshot)
        ]
    }

    private var hex: String {
        let rgb = background.sRGB
        let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent].map { Int((max(0, min(1, $0)) * 255).rounded()) }
        return "#" + components.map { String(format: "%02x", $0) }.joined()
    }
}

extension CallWindowTransition {
    private static let snapshotMaxSide: CGFloat = 72
    static let document = try? LoomScreenSource.bundled(id: "call.window.transition", bundle: .module).bundledDocument()

    public static var windowCornerRadius: CGFloat {
        if #available(macOS 26.0, *) {
            return 16
        } else {
            return 10
        }
    }

    private static func makeFlight<Stage: CallWindowStage>(_ stage: Stage, source: CallWindowSource?, rect: CGRect?, opening: Bool, cornerRadius: CGFloat) -> Stage.Flight? {
        let frame = stage.frame
        guard !stage.reducesMotion, let document, let screen = stage.flightFrame(spanning: [rect ?? frame, frame], margin: 100) else { return nil }
        let images = LoomSnapshotImages()
        let snapshot = opening ? source?.snapshot(maximumPointSize: snapshotMaxSide) : nil
        images.set(snapshot, for: "source")
        let plan = CallWindowFlightPlan(opening: opening, source: rect, frame: frame, content: stage.contentFrame, cornerRadius: cornerRadius,
                                        background: stage.background, hasSnapshot: snapshot != nil)
        return stage.makeFlight(document, frame: screen, state: plan.state(in: screen), images: images)
    }

    @discardableResult
    public static func present(window: Window, content: LoomHost & LoomKeyframeTarget, source: CallWindowSource?, cornerRadius: CGFloat, attach: @escaping () -> Void, completion: (() -> Void)? = nil) -> CallWindowTransition? {
        present(on: LoomWindowStage(window: window, content: content), source: source, cornerRadius: cornerRadius, attach: attach, completion: completion)
    }

    static func present<Stage: CallWindowStage>(on stage: Stage, source: CallWindowSource?, cornerRadius: CGFloat, attach: @escaping () -> Void, completion: (() -> Void)?) -> CallWindowTransition? {
        if stage.holdsContent {
            stage.isShown ? stage.raise() : stage.popIn()
            completion?()
            return nil
        }
        let sourceRect = source?.screenRect
        let source = sourceRect != nil ? source : nil
        guard let flight = makeFlight(stage, source: source, rect: sourceRect, opening: true, cornerRadius: cornerRadius) else {
            stage.detachContent()
            attach()
            stage.popIn()
            completion?()
            return nil
        }
        stage.holdUpdates(of: source?.window)
        flight.show(aboveWindow: false)
        let transition = begin(animate: { done in
            flight.carry(into: "content", landed: done)
        }, cancel: {
            flight.releaseContent()
            flight.close()
        }) {
            stage.holdUpdates()
            flight.releaseContent()
            attach()
            if stage.holdsContent { stage.land() }
            flight.finish()
            completion?()
        }
        if transition != nil, let target = source?.keyframeTarget { flight.mirror("sourceControl", onto: target) }
        return transition
    }

    public static func dismiss(window: Window, content: LoomHost & LoomKeyframeTarget, source: CallWindowSource?, cornerRadius: CGFloat, completion: (() -> Void)? = nil) {
        LoomOverlayWindow.beforeNextWait {
            dismiss(LoomWindowStage(window: window, content: content), source: source, cornerRadius: cornerRadius, completion: completion)
        }
    }

    static func dismiss<Stage: CallWindowStage>(_ stage: Stage, source: CallWindowSource?, cornerRadius: CGFloat, completion: (() -> Void)?) {
        guard stage.isShown else {
            stage.orderOut()
            completion?()
            return
        }
        guard let source, let rect = source.screenRect, let flight = makeFlight(stage, source: source, rect: rect, opening: false, cornerRadius: cornerRadius) else {
            stage.popOut(completion)
            return
        }
        flight.show(aboveWindow: true)
        dismiss(animate: { done in
            flight.carry(into: "content", landed: done)
        }, follow: {
            if let target = source.keyframeTarget { flight.mirror("sourceControl", onto: target) }
        }, hide: stage.orderOut) {
            flight.releaseContent()
            flight.finish()
            completion?()
        }
    }
}
