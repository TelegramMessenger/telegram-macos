import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum InputTrimWaveScene: LabScene {
    static let name = "inputtrimwave"
    static let summary = "The paused recording's trim waveform: a copy of ChatUI TrimWaveformLayer (2 pt rounded bars every 3 pt, outside / unplayed / played colours, played part clipped) against chat.input.trimwave.loom's Waveform (E-215, S-404)"

    static let waveWidth: CGFloat = 268
    static let waveHeight: CGFloat = 34

    static var docFile: URL {
        let root = LabImages.repo
        return root.appendingPathComponent("packages/ChatUI/Sources/ChatUI/Loom/chat.input.trimwave.loom")
    }

    static let split: (decls: String, body: String) = {
        let source = (try? String(contentsOf: docFile, encoding: .utf8)) ?? ""
        guard let range = source.range(of: "\nZStack(") else { return ("", "") }
        let decls = source[..<range.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("meta ") || $0.hasPrefix("meta background") }.joined(separator: "\n")
        return (decls, String(source[source.index(after: range.lowerBound)...]))
    }()

    static let peaks: [CGFloat] = (0 ..< Int(floor(waveWidth / 3))).map { i in
        let t = CGFloat(i)
        return max(0, min(1, 0.5 + 0.45 * sin(t * 0.37) * cos(t * 0.11)))
    }

    final class WaveLayer: CALayer {
        var outside: NSColor = .clear
        var unplayed: NSColor = .clear
        var played: NSColor = .clear
        var trim: Range<CGFloat> = 0 ..< 0
        var progress: CGFloat = 0

        override func draw(in ctx: CGContext) {
            let step: CGFloat = 3
            func fill(_ path: CGPath, _ color: NSColor) {
                ctx.setFillColor(color.cgColor)
                ctx.addPath(path)
                ctx.fillPath()
            }
            let outsidePath = CGMutablePath()
            let unplayedPath = CGMutablePath()
            for (i, peak) in InputTrimWaveScene.peaks.enumerated() {
                let offset = CGFloat(i) * step
                let height = min(11, max(2, peak * 11))
                let bar = CGPath(roundedRect: CGRect(x: offset, y: (bounds.height - height) / 2, width: 2, height: height), cornerWidth: 1, cornerHeight: 1, transform: nil)
                (trim.contains(offset + 1) ? unplayedPath : outsidePath).addPath(bar)
            }
            fill(outsidePath, outside)
            fill(unplayedPath, unplayed)
            let playedWidth = max(0, min(progress, trim.upperBound) - trim.lowerBound)
            if playedWidth > 0 {
                ctx.saveGState()
                ctx.clip(to: CGRect(x: trim.lowerBound, y: 0, width: playedWidth, height: bounds.height))
                fill(unplayedPath, played)
                ctx.restoreGState()
            }
        }
    }

    final class Legacy: View {
        let wave = WaveLayer()
        override var isFlipped: Bool { true }

        func apply(trim: Range<CGFloat>, progress: CGFloat, palette: ColorPalette) {
            if wave.superlayer == nil {
                layer?.addSublayer(wave)
                wave.contentsScale = 2
                wave.needsDisplayOnBoundsChange = true
            }
            wave.frame = CGRect(x: 10, y: 10, width: InputTrimWaveScene.waveWidth, height: InputTrimWaveScene.waveHeight)
            wave.outside = palette.grayIcon.withAlphaComponent(0.4)
            wave.unplayed = palette.underSelectedColor.withAlphaComponent(0.5)
            wave.played = palette.underSelectedColor
            wave.trim = trim
            wave.progress = progress
            wave.setNeedsDisplay()
            wave.displayIfNeeded()
        }
    }

    static func hex(_ color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.deviceRGB) else { return "clear" }
        func byte(_ value: CGFloat) -> Int { Int((max(0, min(1, value)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x%02x", byte(rgb.redComponent), byte(rgb.greenComponent), byte(rgb.blueComponent), byte(rgb.alphaComponent))
    }

    static func record(trim: Range<CGFloat>, palette: ColorPalette) -> Value {
        .record(LoomRecord([
            "peaks": .list(peaks.map { .double(Double($0)) }), "width": .double(Double(waveWidth)), "height": .double(Double(waveHeight)),
            "lo": .double(Double(trim.lowerBound)), "hi": .double(Double(trim.upperBound)),
            "outside": .string(hex(palette.grayIcon.withAlphaComponent(0.4))), "unplayed": .string(hex(palette.underSelectedColor.withAlphaComponent(0.5))), "played": .string(hex(palette.underSelectedColor)),
        ]))
    }

    static func variant(_ name: String, trim: Range<CGFloat>, progress: CGFloat, update: CGFloat) -> LabVariant {
        let width = waveWidth + 20, height = waveHeight + 20
        let body = "ZStack(alignment: .topLeading) {\n" + split.body.trimmingCharacters(in: .whitespacesAndNewlines) + "\n    .margin(leading: 10, top: 10)\n}.frame(width: \(Int(width)), height: \(Int(height))).background(\"accent\")"
        var v = LabVariant(name: name, size: NSSize(width: width, height: height), legacy: { env in
            let view = Legacy(frame: NSRect(x: 0, y: 0, width: width, height: height))
            view.backgroundColor = env.palette.accent
            view.apply(trim: trim, progress: progress, palette: env.palette)
            return view
        }, loom: body, decls: split.decls, state: ["w": record(trim: trim, palette: whitePalette), "progress": .double(Double(progress))])
        v.perfLegacyUpdate = { ($0 as? Legacy)?.apply(trim: trim, progress: update, palette: whitePalette) }
        v.perfLegacyRevert = { ($0 as? Legacy)?.apply(trim: trim, progress: progress, palette: whitePalette) }
        v.perfLoomUpdate = ["progress": .double(Double(update))]
        return v
    }

    static func variants() -> [LabVariant] {
        [
            variant("idle", trim: 0 ..< waveWidth, progress: 0, update: 30),
            variant("trimmed", trim: 40 ..< 200, progress: 0, update: 60),
            variant("playing", trim: 40 ..< 200, progress: 121.5, update: 124.5),
        ]
    }
}
