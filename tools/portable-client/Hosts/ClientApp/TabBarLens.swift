import Foundation
import LoomCore

final class TabBarLens {
    struct State {
        let restRect: CGRect
        let dropletRect: CGRect
        let lift: Double
        let capsuleScale: Double
        let previewIndex: Int
        let animating: Bool
    }

    static let slotCount = 5
    static let slotWidth = 52.0
    static let insetX = 4.0
    static let capsuleWidth = 268.0
    static let capsuleHeight = 48.0
    static let restW = 54.0
    static let restH = 40.0
    static let liftedW = 76.0
    static let liftedH = 58.0

    private static let liftSpring = MetalGlassSpring(response: 0.24, dampingFraction: 0.74)
    private static let dropSpring = MetalGlassSpring(response: 0.27, dampingFraction: 0.84)
    private static let moveSpring = MetalGlassSpring(response: 0.30, dampingFraction: 0.82)
    private static let followSpring = MetalGlassSpring(response: 0.085, dampingFraction: 0.90)
    private static let stretchDriveSpring = MetalGlassSpring(response: 0.16, dampingFraction: 0.62)
    private static let stretchReleaseSpring = MetalGlassSpring(response: 0.34, dampingFraction: 0.46)

    private(set) var selected = 2
    private(set) var pressing = false
    private var dragging = false
    private var pressX = 0.0
    private var lastPointerX = 0.0
    private var lastPointerTime = 0.0
    private var grabOffset = 0.0

    private var cx: MetalGlassSpringValue
    private var lift: MetalGlassSpringValue
    private var stretch: MetalGlassSpringValue
    private var capsuleScale: MetalGlassSpringValue

    init() {
        cx = MetalGlassSpringValue(Self.slotCenter(2), spring: Self.moveSpring)
        lift = MetalGlassSpringValue(0, spring: Self.dropSpring)
        stretch = MetalGlassSpringValue(0, spring: Self.stretchReleaseSpring)
        capsuleScale = MetalGlassSpringValue(1, spring: .flexPress)
    }

    static func slotCenter(_ index: Int) -> Double {
        let i = max(0, min(slotCount - 1, index))
        return insetX + (Double(i) + 0.5) * slotWidth
    }

    static func slotIndex(atX x: Double) -> Int {
        max(0, min(slotCount - 1, Int(floor((x - insetX) / slotWidth))))
    }

    static func tabId(for index: Int) -> String {
        switch max(0, min(slotCount - 1, index)) {
        case 0: return "contacts"
        case 1: return "calls"
        case 2: return "chats"
        case 3: return "news"
        default: return "settings"
        }
    }

    static func index(for id: String) -> Int {
        switch id {
        case "contacts": return 0
        case "calls": return 1
        case "chats": return 2
        case "news": return 3
        case "settings": return 4
        default: return 2
        }
    }

    private static func rubberBand(_ v: Double, lo: Double, hi: Double) -> Double {
        if v < lo { return lo - (lo - v) * 0.25 }
        if v > hi { return hi + (v - hi) * 0.25 }
        return v
    }

    func syncSelected(_ id: String, time t: Double) {
        let idx = Self.index(for: id)
        guard !pressing, idx != selected else { return }
        selected = idx
        cx.retarget(Self.slotCenter(idx), spring: Self.moveSpring, at: t)
    }

    @discardableResult
    func down(x: Double, time t: Double) -> Int {
        pressing = true
        dragging = false
        pressX = x
        lastPointerX = x
        lastPointerTime = t
        let seg = Self.slotIndex(atX: x)
        let targetCenter = Self.slotCenter(seg)
        grabOffset = targetCenter - x
        cx.retarget(targetCenter, spring: seg == selected ? Self.followSpring : Self.moveSpring, at: t)
        lift.retarget(1.0, spring: Self.liftSpring, at: t)
        capsuleScale.retarget(1.024, spring: .flexPress, at: t)
        stretch.retarget(0.0, spring: Self.stretchDriveSpring, at: t)
        return seg
    }

    @discardableResult
    func drag(x: Double, time t: Double) -> Int {
        guard pressing else { return selected }
        if !dragging && abs(x - pressX) >= 2.0 {
            dragging = true
        }
        let dt = max(0.004, t - lastPointerTime)
        let vx = max(-1800.0, min(1800.0, (x - lastPointerX) / dt))
        lastPointerX = x
        lastPointerTime = t

        let rawCenter = dragging ? (x + grabOffset * 0.25) : Self.slotCenter(Self.slotIndex(atX: x))
        let lo = Self.slotCenter(0) - 6.0
        let hi = Self.slotCenter(Self.slotCount - 1) + 6.0
        let targetCenter = Self.rubberBand(rawCenter, lo: lo, hi: hi)
        cx.retarget(targetCenter, spring: Self.followSpring, at: t)

        let speedRatio = min(0.18, abs(vx) / 2200.0)
        stretch.retarget(speedRatio, spring: Self.stretchDriveSpring, at: t)
        return Self.slotIndex(atX: targetCenter)
    }

    func up(x: Double, time t: Double) -> Int {
        guard pressing else { return selected }
        pressing = false
        let vel = cx.velocity(at: t)
        let chosen: Int
        if dragging {
            let lo = Self.slotCenter(0) - 6.0
            let hi = Self.slotCenter(Self.slotCount - 1) + 6.0
            let targetX = Self.rubberBand(x + grabOffset * 0.25, lo: lo, hi: hi)
            let projected = targetX + max(-28.0, min(28.0, vel * 0.035))
            chosen = Self.slotIndex(atX: projected)
        } else {
            chosen = Self.slotIndex(atX: x)
        }
        dragging = false
        selected = chosen
        cx.retarget(Self.slotCenter(chosen), spring: Self.moveSpring, at: t)
        lift.retarget(0.0, spring: Self.dropSpring, at: t)
        capsuleScale.retarget(1.0, spring: .flexPress, at: t)
        stretch.retarget(0.0, spring: Self.stretchReleaseSpring, at: t)
        return chosen
    }

    func cancel(time t: Double) {
        guard pressing else { return }
        pressing = false
        dragging = false
        cx.retarget(Self.slotCenter(selected), spring: Self.moveSpring, at: t)
        lift.retarget(0.0, spring: Self.dropSpring, at: t)
        capsuleScale.retarget(1.0, spring: .flexPress, at: t)
        stretch.retarget(0.0, spring: Self.stretchReleaseSpring, at: t)
    }

    func state(at t: Double) -> State {
        let curCx = cx.value(at: t)
        let curLift = max(0.0, min(1.0, lift.value(at: t)))
        let curStretch = max(-0.08, min(0.22, stretch.value(at: t)))
        let curScale = max(0.98, min(1.05, capsuleScale.value(at: t)))
        let cy = Self.capsuleHeight * 0.5

        let rw = Self.restW
        let rh = Self.restH
        let restRect = CGRect(x: curCx - rw * 0.5, y: cy - rh * 0.5, width: rw, height: rh)

        let baseW = Self.restW + (Self.liftedW - Self.restW) * curLift
        let baseH = Self.restH + (Self.liftedH - Self.restH) * curLift
        let dw = baseW * (1.0 + curStretch)
        let dh = baseH * (1.0 - curStretch * 0.56)
        let dropletRect = CGRect(x: curCx - dw * 0.5, y: cy - dh * 0.5, width: dw, height: dh)

        let preview = Self.slotIndex(atX: curCx)
        let moving = pressing
            || !cx.isSettled(at: t, eps: 0.15)
            || !lift.isSettled(at: t, eps: 0.004)
            || !stretch.isSettled(at: t, eps: 0.003)
            || !capsuleScale.isSettled(at: t, eps: 0.001)

        return State(
            restRect: restRect,
            dropletRect: dropletRect,
            lift: curLift,
            capsuleScale: curScale,
            previewIndex: preview,
            animating: moving
        )
    }
}
