import AppKit
import ColorPalette
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
@testable import LoomNative
@testable import TGUIKit

enum SliderScene: LabScene {
    static let name = "slider"
    static let summary = "TGUIKit LinearProgressControl as PrecieSliderRowView sets it up vs Loom Slider(lineWidth: 3) (E-033); HorizontalSliderControl (the volume popover, glass removed) vs Slider(vertical: true) (E-180); ImageCanvasUI EditVideoSliderView (a copy) vs Slider(knob: 17, origin:) (P-S-293-sliders)"

    static func knob(_ env: LabEnv, white: Bool) -> CGImage? {
        generateImage(NSMakeSize(20, 20), contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            ctx.setFillColor(env.palette.border.cgColor)
            ctx.fillEllipse(in: size.bounds)
            ctx.setFillColor((white ? NSColor.white : env.palette.background).cgColor)
            ctx.fillEllipse(in: size.bounds.insetBy(dx: 1, dy: 1))
        })
    }

    static func control(_ env: LabEnv, progress: CGFloat, white: Bool) -> LinearProgressControl {
        let slider = LinearProgressControl(progressHeight: 3)
        slider.scrubberImage = knob(env, white: white)
        slider.roundCorners = true
        slider.alignment = .center
        slider.containerBackground = env.palette.grayText
        slider.style = ControlStyle(foregroundColor: env.palette.accent, backgroundColor: .clear, highlightColor: .clear)
        slider.fetchingColor = env.palette.grayText
        slider.set(progress: progress)
        slider.set(fetchingProgress: progress)
        return slider
    }

    static func legacy(_ env: LabEnv, size: NSSize, progress: CGFloat, white: Bool) -> NSView {
        let container = LabCanvas(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.backgroundColor = env.palette.background.cgColor
        let slider = control(env, progress: progress, white: white)
        slider.frame = NSRect(x: 20, y: 10, width: size.width - 40, height: 20)
        container.addSubview(slider)
        return container
    }

    static func loom(_ size: NSSize, progress: CGFloat, white: Bool) -> String {
        "ZStack(alignment: .topLeading) { VStack(spacing: 0) { Slider(p, lineWidth: 3).tint(.accent).background(.secondary).borderColor(.separator).foreground(\"\(white ? "white" : "card")\").frame(height: 20).fillWidth() }.padding(leading: 20, trailing: 20, top: 10) }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)"
    }

    static let pillSize = NSSize(width: 240, height: 44)
    static let pillCenter = CGPoint(x: 120, y: 22)

    static func pill(_ env: LabEnv) -> NSView {
        let container = LabCanvas(frame: NSRect(origin: .zero, size: pillSize))
        container.wantsLayer = true
        container.layer?.backgroundColor = env.palette.background.cgColor
        let button = Control(frame: .zero)
        button.scaleOnClick = true
        button.layer?.cornerRadius = 8
        button.set(background: env.palette.accent.withAlphaComponent(0.12), for: .Normal)
        button.set(background: env.palette.accent.withAlphaComponent(0.20), for: .Hover)
        let title = NSMutableAttributedString()
        title.append(string: "2500 Stars", color: env.palette.accent, font: .normal(.title))
        title.append(string: "  ~$32.5", color: env.palette.accent.withAlphaComponent(0.72), font: .normal(.text))
        let layout = TextViewLayout(title, maximumNumberOfLines: 1, truncationType: .end)
        layout.measure(width: .greatestFiniteMagnitude)
        let text = TextView()
        text.isSelectable = false
        text.userInteractionEnabled = false
        text.isEventLess = true
        text.update(layout)
        button.addSubview(text)
        let size = NSSize(width: layout.layoutSize.width + 16, height: 24)
        button.frame = NSRect(x: (pillSize.width - size.width) / 2, y: 10, width: size.width, height: size.height)
        text.center()
        container.addSubview(button)
        return container
    }

    static let pillLoom = """
    ZStack(alignment: .topLeading) {
        VStack(spacing: 0) {
            Button { Text(spans: [["text": "2500 Stars", "size": 14, "color": "accent"], ["text": "  ~$32.5", "size": 13, "color": color(.accent, 0.72)]]).lineLimit(1) }
                .spacing(0).justify(.center).padding(leading: 8, trailing: 8, bottom: -2).frame(height: 24)
                .background(color(.accent, 0.12)).hoverColor(color(.accent, 0.2)).pressColor(color(.accent, 0.12)).pressScale(1.03).pressOpacity(1).cornerRadius(8, curve: "continuous")
        }.pixelCenter().padding(top: 10).fillWidth()
    }.frame(width: 240, height: 44).background(.card)
    """

    static let volumeSize = NSSize(width: 60, height: 120)

    static func volume(_ env: LabEnv, value: CGFloat) -> NSView {
        let container = LabCanvas(frame: NSRect(origin: .zero, size: volumeSize))
        container.wantsLayer = true
        container.layer?.backgroundColor = env.palette.background.cgColor
        let slider = HorizontalSliderControl(frame: NSRect(x: 15, y: 10, width: 30, height: 100))
        slider.subviews.first?.removeFromSuperview()
        slider.updateTheme(.init(background: .clear, foreground: env.palette.grayBackground, activeForeground: env.palette.accent, slider: env.palette.background, sliderBorder: env.palette.accentIcon, sliderBorderInactive: env.palette.grayIcon))
        slider.value = value
        container.addSubview(slider)
        return container
    }

    static let volumeLoom = "ZStack(alignment: .topLeading) { VStack(spacing: 0) { Slider(value: $v, step: 0.1, vertical: true).tint(.accent).background(.surface).foreground(.card).borderColor(.accentIcon).offTint(.grayIcon).padding(h: 6, v: 11).frame(width: 30, height: 100).clip() }.padding(leading: 15, top: 10) }.frame(width: 60, height: 120).background(.card)"

    final class EditVideoSlider: View {
        var minimum: CGFloat = -100
        var maximum: CGFloat = 100
        var value: CGFloat = 0 {
            didSet { needsDisplay = true }
        }

        override func draw(_ layer: CALayer, in ctx: CGContext) {
            super.draw(layer, in: ctx)
            let knob: CGFloat = 17
            let track = NSMakeRect(knob / 2, floor((frame.height - 2) / 2), max(1, frame.width - knob), 2)
            func position(_ v: CGFloat) -> CGFloat { track.minX + track.width * (v - minimum) / max(1, maximum - minimum) }
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.25).cgColor)
            ctx.fill(track)
            let start = minimum < 0 ? position(0) : track.minX
            let current = position(value)
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.8).cgColor)
            ctx.fill(NSMakeRect(min(start, current), track.minY, abs(current - start), track.height))
            if minimum < 0 {
                ctx.fill(NSMakeRect(start - 2, floor((frame.height - 12) / 2), 4, 12))
            }
            ctx.setShadow(offset: CGSize(width: 0, height: 0.5), blur: 1.5, color: NSColor.black.withAlphaComponent(0.5).cgColor)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: NSMakeRect(current - knob / 2, floor((frame.height - knob) / 2), knob, knob))
        }
    }

    static let knobSize = NSSize(width: 460, height: 46)

    static func knobLegacy(minimum: CGFloat, value: CGFloat, alpha: CGFloat) -> NSView {
        let container = LabCanvas(frame: NSRect(origin: .zero, size: knobSize))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(srgbRed: 61 / 255, green: 61 / 255, blue: 61 / 255, alpha: 1).cgColor
        let slider = EditVideoSlider(frame: NSRect(x: 14, y: 10, width: knobSize.width - 28, height: 26))
        slider.minimum = minimum
        slider.maximum = 100
        slider.value = value
        slider.alphaValue = alpha
        container.addSubview(slider)
        return container
    }

    static func knobLoom(minimum: CGFloat, alpha: CGFloat) -> String {
        "ZStack(alignment: .topLeading) { Slider(v, min: \(Int(minimum)), max: 100, knob: 17, origin: \(minimum < 0 ? "0" : "nil")).tint(\"#ffffffcc\").background(\"#ffffff40\").opacity(\(alpha)).frame(width: \(Int(knobSize.width) - 28), height: 26).margin(leading: 14, top: 10) }.frame(width: \(Int(knobSize.width)), height: \(Int(knobSize.height))).background(\"#3d3d3d\")"
    }

    static func knobVariants() -> [LabVariant] {
        var out: [LabVariant] = []
        for (name, minimum, value, alpha) in [("knob-zero", -100.0, 0.0, 1.0), ("knob-negative", -100.0, -30.0, 1.0), ("knob-positive", -100.0, 25.0, 1.0), ("knob-min", -100.0, -100.0, 1.0), ("knob-unipolar", 0.0, 40.0, 1.0), ("knob-dim", 0.0, 50.0, 0.3)] as [(String, CGFloat, CGFloat, CGFloat)] {
            out.append(LabVariant(name: name, size: knobSize, legacy: { _ in knobLegacy(minimum: minimum, value: value, alpha: alpha) }, loom: knobLoom(minimum: minimum, alpha: alpha), decls: "state v = \(Int(value))",
                                  perfLegacyUpdate: { v in v.subviews.compactMap { $0 as? EditVideoSlider }.forEach { $0.value = 60 } }, perfLoomUpdate: ["v": .double(60)]))
        }
        return out
    }

    static func variants() -> [LabVariant] {
        var out: [LabVariant] = knobVariants()
        for (name, value) in [("vertical-0", 0.0), ("vertical-third", 0.3), ("vertical-half", 0.5), ("vertical-odd", 0.37), ("vertical-high", 0.8), ("vertical-full", 1.0)] as [(String, CGFloat)] {
            out.append(LabVariant(name: name, size: volumeSize, legacy: { volume($0, value: value) }, loom: volumeLoom, decls: "state v = \(value)",
                                  perfLegacyUpdate: { v in v.subviews.compactMap { $0 as? HorizontalSliderControl }.forEach { $0.value = 0.6 } }, perfLoomUpdate: ["v": .double(0.6)]))
        }
        out.append(LabVariant(name: "pill", size: pillSize, legacy: { pill($0) }, loom: pillLoom, animate: .press(pillCenter)))
        out.append(LabVariant(name: "pill-hover", size: pillSize, legacy: { pill($0) }, loom: pillLoom, inputs: [.hover(pillCenter)]))
        out.append(LabVariant(name: "pill-press", size: pillSize, legacy: { pill($0) }, loom: pillLoom, inputs: [.hover(pillCenter), .press(pillCenter)]))
        for (name, width, progress, white) in [("zero", 401.0, 0.0, false), ("tiny", 401.0, 0.004, false), ("third", 401.0, 0.37, false), ("half", 400.0, 0.5, false), ("odd", 333.0, 0.613, false), ("full", 401.0, 1.0, false), ("editable", 401.0, 0.25, true)] as [(String, CGFloat, CGFloat, Bool)] {
            let size = NSSize(width: width, height: 40)
            out.append(LabVariant(name: name, size: size, legacy: { legacy($0, size: size, progress: progress, white: white) }, loom: loom(size, progress: progress, white: white), decls: "state p = \(progress)",
                                  perfLegacyUpdate: { v in v.subviews.compactMap { $0 as? LinearProgressControl }.forEach { $0.set(progress: 0.8) } }, perfLoomUpdate: ["p": .double(0.8)]))
        }
        return out
    }

    static func dragLog() {
        let size = NSSize(width: 401, height: 40)
        let env = LabEnv(palette: dayClassicPalette, dark: false, images: LabImages(palette: dayClassicPalette))
        let legacySide = LabSide(origin: NSPoint(x: -3000, y: 200), size: size, env: env)
        let loomSide = LabSide(origin: NSPoint(x: -2500, y: 200), size: size, env: env)
        var legacyValues: [String] = []
        var loomValues: [String] = []
        let root = legacy(env, size: size, progress: 0.5, white: false)
        legacySide.install(root)
        let slider = root.subviews.compactMap { $0 as? LinearProgressControl }.first!
        slider.onUserChanged = { legacyValues.append(String(format: "%.4f", Double($0))) }
        slider.onLiveScrobbling = { if let v = $0 { legacyValues.append(String(format: "live %.4f", Double(v))) } }
        let doc = try! Document(data: LoomCompiler.compile("state p = 0.5\n" + loom(size, progress: 0.5, white: false).replacingOccurrences(of: ".frame(height: 20).fillWidth()", with: ".frame(height: 20).fillWidth().onChange { emit(\"v\", newValue) }"), prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, context: LoomUIContext(theme: LabLoom.theme(env), localize: { $0 }), frame: NSRect(origin: .zero, size: size))
        view.onEmit = { _, args in loomValues.append(String(format: "%.4f", args.first?.asDouble ?? -1)) }
        loomSide.install(view)
        pump(0.2)
        func event(_ type: NSEvent.EventType, _ window: NSWindow, _ x: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 20), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let steps: [(NSEvent.EventType, CGFloat)] = [(.leftMouseDown, 60), (.leftMouseDragged, 61), (.leftMouseDragged, 140.5), (.leftMouseDragged, 395), (.leftMouseDragged, 5), (.leftMouseUp, 222.25)]
        for (type, x) in steps {
            let legacyTarget = legacySide.window.contentView!.hitTest(NSPoint(x: x, y: 20)) ?? slider
            let le = event(type, legacySide.window, x)
            let me = event(type, loomSide.window, x)
            switch type {
            case .leftMouseDown:
                legacyTarget.mouseDown(with: le)
                view.mouseDown(with: me)
            case .leftMouseDragged:
                slider.mouseDragged(with: le)
                view.mouseDragged(with: me)
            default:
                slider.mouseUp(with: le)
                view.mouseUp(with: me)
            }
            print("\(type == .leftMouseDown ? "down" : (type == .leftMouseUp ? "up" : "drag")) x=\(x): legacy [\(legacyValues.joined(separator: ", "))] loom [\(loomValues.joined(separator: ", "))]")
            legacyValues = []
            loomValues = []
        }
        legacySide.close()
        loomSide.close()
    }
}
