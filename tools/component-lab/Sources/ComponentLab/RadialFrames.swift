import AppKit
import LoomCore
@testable import LoomUI
@testable import LoomNative
@testable import TGUIKit

enum RadialFrames {
    static func radialViews(_ v: NSView) -> [RadialProgressView] {
        (v as? RadialProgressView).map { [$0] } ?? v.subviews.flatMap(radialViews)
    }

    static func radialLayers(_ l: CALayer) -> [RadialProgressLayer] {
        (l as? RadialProgressLayer).map { [$0] } ?? (l.sublayers ?? []).flatMap(radialLayers)
    }

    static func run(variant: String, side: String, count: Int, frames: Int) {
        guard let v = ProgressScene.variants().first(where: { $0.name == variant }) else { print("no variant \(variant)"); return }
        RadialProgressView.reduceMotion = { false }
        RadialProgressLayer.reduceMotion = { false }
        let env = Runner.env(dark: false)
        let columns = max(1, Int(800 / max(1, v.size.width)))
        let rows = (count + columns - 1) / columns
        let size = NSSize(width: CGFloat(columns) * v.size.width, height: CGFloat(rows) * v.size.height)
        let host = LabSide(origin: NSPoint(x: 40, y: 40), size: NSSize(width: min(size.width, 1200), height: min(size.height, 900)), env: env)
        let t0 = CACurrentMediaTime()
        var virtual = t0
        RadialProgressView.currentTime = { virtual }
        var legacy: [RadialProgressView] = []
        var hosts: [NSView] = []
        var root: CALayer?
        if side == "legacy", let makeLegacy = v.legacy {
            let container = LabCanvas(frame: NSRect(origin: .zero, size: size))
            for i in 0..<count {
                let view = makeLegacy(env)
                view.setFrameOrigin(NSPoint(x: CGFloat(i % columns) * v.size.width, y: CGFloat(i / columns) * v.size.height))
                container.addSubview(view)
                hosts.append(view)
            }
            host.install(container)
            legacy = radialViews(container)
        } else {
            let source = LabLoom.source(LabVariant(name: v.name, size: v.size, legacy: v.legacy, loom: "Wrap(spacing: 0) { for i in range(\(count)) { VStack(spacing: 0) { \(v.loom) }.frame(width: \(Int(v.size.width)), height: \(Int(v.size.height))) } }", decls: v.decls))
            guard let doc = try? LabLoom.compile(source) else { print("compile failed"); return }
            let lv = LabLoom.make(doc, env: env, size: size, state: v.state, images: v.loomImages)
            host.loomView = lv
            host.install(lv)
            lv.updateNow()
            root = lv.layer
        }
        root?.speed = 0
        root?.timeOffset = t0
        host.window.displayIfNeeded()
        CATransaction.flush()
        pump(0.3)
        if side == "legacy" {
            if let u = v.perfLegacyUpdate { hosts.forEach(u) }
            host.window.displayIfNeeded()
        } else if let u = v.perfLoomUpdate, let lv = host.loomView {
            for (k, value) in u { lv.runtime.set(k, value) }
            lv.updateNow()
        }
        CATransaction.flush()
        let layers = root.map(radialLayers) ?? []
        let c0 = PerfSide.counts(), cpu0 = PerfSide.mainCPUMS()
        for f in 1...frames {
            virtual = t0 + Double(f) / 120
            root?.timeOffset = virtual
            autoreleasepool {
                if side == "legacy" {
                    for r in legacy {
                        r.advanceForTesting(to: virtual)
                        r.setNeedsDisplay()
                    }
                    host.window.displayIfNeeded()
                } else {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    for l in layers where l.isTicking { l.tick() }
                    CATransaction.commit()
                }
                CATransaction.flush()
            }
        }
        let c1 = PerfSide.counts(), cpu1 = PerfSide.mainCPUMS()
        print(String(format: "frames %@ %@ x%d: %.3f M instr/frame, %.3f ms/frame (%d frames, %d views)", variant, side, count, (c1.0 - c0.0) / Double(frames), (cpu1 - cpu0) / Double(frames), frames, side == "legacy" ? legacy.count : layers.count))
        RadialProgressView.currentTime = { CACurrentMediaTime() }
    }
}
