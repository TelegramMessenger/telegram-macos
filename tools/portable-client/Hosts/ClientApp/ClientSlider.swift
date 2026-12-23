import CLoomHost
import Foundation
import LoomCore

final class ClientSlider {
    private weak var held: Element?
    private var share: Double?
    private weak var hovered: Element?
    private var hint: Double?

    static func takes(_ e: Element) -> Bool { e.kind == .slider && e.style.linear.fields != nil }

    private static func isLive(_ e: Element) -> Bool { e.style.linear.fields?["live"]?.isTruthy ?? true }

    private static func value(_ e: Element, _ share: Double) -> Double { e.style.minValue + share * (e.style.maxValue - e.style.minValue) }

    private static func share(_ e: Element, _ x: CGFloat) -> Double {
        let inset = e.style.padding.leading
        return max(0, min(1, Double((x - inset) / max(1, e.frame.width - e.style.padding.horizontal))))
    }

    func draw(_ e: Element, _ c: Canvas, _ rect: CGRect, _ palette: Palette) -> Bool {
        guard e.kind == .slider, let options = e.style.linear.fields else { return false }
        let height = min(rect.height, e.style.lineWidth ?? 4), align = options["align"]?.asString, radii = Radii(options["round"]?.isTruthy == true ? Double(height) / 2 : 0)
        let y = align == "top" ? 0 : align == "center" ? ((rect.height - height) / 2).rounded(.down) : rect.height - height
        let track = CGRect(x: rect.minX, y: rect.minY + y, width: rect.width, height: height)
        let span = e.style.maxValue - e.style.minValue, shown = held === e ? share : nil, part = shown ?? (span > 0 ? max(0, min(1, (e.style.value - e.style.minValue) / span)) : 0)
        func fill(_ canvas: Canvas, _ from: Double, _ to: Double, _ ink: Ink?) { canvas.fill(CGRect(x: track.minX + track.width * from, y: track.minY, width: track.width * (to - from), height: height), ink) }
        func ink(_ name: String) -> Ink? { palette.ink(options[name].flatMap { ColorRef($0) }) }
        c.clipping(track, radii) { canvas in
            canvas.fill(track, radii, palette.ink(e.style.background))
            for pair in options["ranges"]?.asList ?? [] {
                guard let range = pair.asList?.compactMap(\.asDouble), range.count == 2, range[0] <= part, part < range[1] else { continue }
                fill(canvas, range[0], range[1], ink("fetchingColor"))
            }
            if let preview = options["preview"]?.asDouble, preview > part { fill(canvas, 0, min(1, preview), ink("previewColor")) }
            fill(canvas, 0, part, palette.ink(e.style.tint, "accent"))
        }
        if options["scrubber"]?.asString?.isEmpty == false {
            let side = height + 8, x = max(track.minX, min(track.maxX - side, track.minX + track.width * part - side / 2))
            c.fill(CGRect(x: x, y: rect.midY - side / 2, width: side, height: side), Radii(Double(side) / 2), Ink(1, 1, 1))
        }
        return true
    }

    func hover(_ e: Element?, _ x: CGFloat, _ scrub: (Element, String, Double?) -> Void) {
        if let old = hovered, old !== e {
            (hovered, hint) = (nil, nil)
            scrub(old, "hover", nil)
        }
        guard let e else { return }
        let value = Self.value(e, Self.share(e, x))
        guard hovered !== e || hint != value else { return }
        (hovered, hint) = (e, value)
        scrub(e, "hover", value)
    }

    func press(_ e: Element, _ scrub: (Element, String, Double?) -> Void) { if Self.takes(e) { scrub(e, "start", nil) } }

    func slide(_ e: Element, _ x: CGFloat, _ scrub: (Element, String, Double?) -> Void, _ change: (Element, Double) -> Void) -> Bool {
        guard Self.takes(e) else { return false }
        let share = Self.share(e, x)
        guard !Self.isLive(e) else {
            if Self.value(e, share) != e.style.value { change(e, Self.value(e, share)) }
            return true
        }
        (held, self.share) = (e, share)
        scrub(e, "move", Self.value(e, share))
        return true
    }

    func release(_ e: Element, _ scrub: (Element, String, Double?) -> Void, _ change: (Element, Double) -> Void) {
        guard Self.takes(e) else { return }
        let last = held === e ? share : nil
        (held, share) = (nil, nil)
        scrub(e, "end", nil)
        if let last { change(e, Self.value(e, last)) }
    }
}

extension Screen: LoomFrameDriver {
    func loomFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void {
        var last = ClientPictures.now
        var timer: ClientTimer? = ClientTimer(1 / (maxFps > 0 ? min(60, maxFps) : 60), repeats: true) {
            let now = ClientPictures.now
            tick(now - last)
            last = now
            loom_host_redraw()
        }
        return { timer = nil }
    }
}
