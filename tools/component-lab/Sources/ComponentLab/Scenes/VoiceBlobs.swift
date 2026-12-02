import AppKit
import ColorPalette
import LoomCore
@testable import LoomUI
import TGUIKit

enum VoiceBlobsScene: LabScene {
    static let name = "voiceblob"
    static let summary = "TGUIKit VoiceBlobView (avatar speaking rings, group call avatars, call photo, story recording) vs Loom VoiceBlob (K-020)"

    static let side: CGFloat = 64

    final class Host: NSView {
        override var isFlipped: Bool { true }
        var blob: VoiceBlobView?
    }

    typealias Ranges = (small: (CGFloat, CGFloat), medium: (CGFloat, CGFloat), big: (CGFloat, CGFloat))
    static let callSite: Ranges = ((0, 0), (0.7, 0.8), (0.8, 0.9))
    static let circle: Ranges = ((0.4, 0.9), (0, 0), (0, 0))

    static func legacy(_ r: Ranges, maxLevel: CGFloat, size: NSSize) -> (LabEnv) -> NSView {
        { env in
            let host = Host(frame: NSRect(origin: .zero, size: size))
            host.wantsLayer = true
            host.layer?.backgroundColor = env.palette.background.cgColor
            let blob = VoiceBlobView(frame: NSRect(x: 20, y: 20, width: side, height: side), maxLevel: maxLevel, smallBlobRange: (r.small.0, r.small.1), mediumBlobRange: (r.medium.0, r.medium.1), bigBlobRange: (r.big.0, r.big.1))
            blob.setColor(env.palette.accent, animated: false)
            host.addSubview(blob)
            host.blob = blob
            blob.layoutSubtreeIfNeeded()
            return host
        }
    }

    static func list(_ r: Ranges) -> String {
        "[[\(r.small.0), \(r.small.1)], [\(r.medium.0), \(r.medium.1)], [\(r.big.0), \(r.big.1)]]"
    }

    static func loom(_ r: Ranges, maxLevel: CGFloat, size: NSSize) -> String {
        "VStack(spacing: 0, alignment: .leading) { VoiceBlob(level: level, max: \(maxLevel), animated: on, blobs: \(list(r))).frame(width: \(Int(side)), height: \(Int(side))).color(.accent).id(\"blob\") Spacer() }.padding(leading: 20, top: 20).frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)"
    }

    static func variant(_ name: String, _ r: Ranges, maxLevel: CGFloat = 0.3) -> LabVariant {
        let size = NSSize(width: side + 40, height: side + 40)
        return LabVariant(name: name, size: size, legacy: legacy(r, maxLevel: maxLevel, size: size), loom: loom(r, maxLevel: maxLevel, size: size), decls: "state level = 0\nstate on = false")
    }

    static func blob(_ root: NSView) -> VoiceBlobView? { (root as? Host)?.blob }

    static func loomBlob(_ view: NSView) -> (LoomView, VoiceBlobLayer)? {
        guard let lv = view as? LoomView, let e = lv.element(id: "blob"), let l = e.renderObject as? VoiceBlobLayer else { return nil }
        return (lv, l)
    }

    static func settled(_ v: LabVariant, level: CGFloat) -> LabVariant {
        var v = v
        v.inputs = [.act(legacy: { root in
            blob(root)?.startAnimating()
            blob(root)?.updateLevel(level)
            pump(1.6)
        }, loom: { view in
            guard let (lv, _) = loomBlob(view) else { return }
            lv.runtime.set("on", .bool(true))
            lv.runtime.set("level", .double(Double(level)))
            lv.updateNow()
            pump(1.6)
        })]
        return v
    }

    static func shapePoints(_ seed: UInt32, size: CGSize) -> [CGPoint] {
        var s = seed
        VoiceBlobGeometry.randomOverride = { n in s = s &* 1103515245 &+ 12345; return (s >> 8) % n }
        defer { VoiceBlobGeometry.randomOverride = nil }
        return VoiceBlobGeometry.points(randomness: 1, size: size)
    }

    static func shaped(_ v: LabVariant, seeds: (UInt32, UInt32)) -> LabVariant {
        var v = v
        let size = CGSize(width: side, height: side)
        let medium = shapePoints(seeds.0, size: size)
        let big = shapePoints(seeds.1, size: size)
        v.inputs = [.act(legacy: { root in
            guard let b = blob(root) else { return }
            let smoothness = VoiceBlobGeometry.smoothness
            let views = b.subviews
            for (view, points) in zip(views.prefix(2), [big, medium]) {
                let shape = view.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first
                shape?.path = CGPath.smoothCurve(through: points, length: side, smoothness: smoothness)
            }
        }, loom: { view in
            guard let (_, l) = loomBlob(view) else { return }
            l.setShapes([big, medium, nil])
        })]
        return v
    }

    static func start(_ v: LabVariant) -> LabVariant {
        var v = v
        v.animate = .act(legacy: { root in
            blob(root)?.startAnimating()
            blob(root)?.updateLevel(0.15)
        }, loom: { view in
            guard let (lv, _) = loomBlob(view) else { return }
            lv.runtime.set("on", .bool(true))
            lv.runtime.set("level", .double(0.15))
            lv.updateNow()
        })
        return v
    }

    static func perfStart(_ v: LabVariant) -> LabVariant {
        var v = v
        v.perfLegacyUpdate = { root in
            blob(root)?.startAnimating()
            blob(root)?.updateLevel(0.15)
        }
        v.perfLegacyRevert = { root in
            blob(root)?.stopAnimating()
            blob(root)?.updateLevel(0)
        }
        v.perfLoomUpdate = ["on": .bool(true), "level": .double(0.15)]
        return v
    }

    static func perfLevel(_ v: LabVariant) -> LabVariant {
        var v = v
        v.inputs = []
        v.perfLegacyUpdate = { root in
            blob(root)?.startAnimating()
            blob(root)?.updateLevel(0.25)
        }
        v.perfLegacyRevert = { root in
            blob(root)?.updateLevel(0.05)
        }
        v.perfLoomUpdate = ["on": .bool(true), "level": .double(0.25)]
        return v
    }


    static func curve(_ v: LabVariant) -> LabVariant {
        var v = v
        func report(_ side: String, _ start: CFTimeInterval, _ layer: () -> CALayer?) {
            var out: [String] = []
            for target in [0.05, 0.1, 0.2, 0.3, 0.5, 0.8] {
                while CACurrentMediaTime() - start < target { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.001)) }
                let now = CACurrentMediaTime()
                guard let l = layer() else { continue }
                let m = (l.presentation() ?? l).transform.m11
                let level = (m - 0.4) / 0.5
                let expected = 1 - pow(0.9, (now - start) * 60)
                out.append(String(format: "t=%.3f level=%.4f expected=%.4f", now - start, level, expected))
            }
            print("curve \(side): " + out.joined(separator: "  "))
        }
        v.inputs = [.act(legacy: { root in
            guard let b = blob(root) else { return }
            let start = CACurrentMediaTime()
            b.startAnimating()
            b.updateLevel(0.3)
            report("legacy", start) { b.subviews.last?.layer?.sublayers?.first }
        }, loom: { view in
            guard let (lv, l) = loomBlob(view) else { return }
            let start = CACurrentMediaTime()
            lv.runtime.set("on", .bool(true))
            lv.runtime.set("level", .double(0.3))
            lv.updateNow()
            report("loom", start) { l.blobs[2].shape }
        })]
        return v
    }

    static func variants() -> [LabVariant] {
        var out: [LabVariant] = []
        out.append(variant("idle", callSite))
        out.append(variant("circle-idle", circle))
        out.append(settled(variant("circle-0", circle), level: 0))
        out.append(settled(variant("circle-half", circle), level: 0.15))
        out.append(settled(variant("circle-full", circle), level: 0.3))
        out.append(settled(variant("circle-over", circle, maxLevel: 1), level: 2))
        out.append(shaped(variant("shape-a", callSite), seeds: (7, 11)))
        out.append(shaped(variant("shape-b", callSite), seeds: (1234, 98765)))
        out.append(shaped(variant("shape-c", callSite), seeds: (42, 4242)))
        out.append(start(variant("start", callSite)))
        out.append(curve(variant("level-curve", circle)))
        out.append(perfStart(variant("perf-start", callSite)))
        out.append(perfLevel(variant("perf-level", callSite)))
        out.append(perfStart(variant("perf-empty", ((0, 0), (0, 0), (0, 0)))))
        return out
    }
}
