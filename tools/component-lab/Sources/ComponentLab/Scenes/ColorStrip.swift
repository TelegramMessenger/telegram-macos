import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum ColorStripScene: LabScene {
    static let name = "colorstrip"
    static let summary = "a TGUIKit copy of the former WallpaperUI colour band (swatches, ring, hex field box, close, add) vs the prelude ColorStrip (E-186.2); the hex text itself is the app's TextField, compared in the app scene settings.accent_color"

    enum Mode {
        case single(String)
        case gradient([String], Int)

        var colors: [String] {
            switch self {
            case let .single(c): return [c]
            case let .gradient(cs, _): return cs
            }
        }

        var selected: Int {
            switch self {
            case .single: return 0
            case let .gradient(_, s): return s
            }
        }

        func withUpdatedIndex(_ index: Int) -> Mode {
            switch self {
            case .single: return self
            case let .gradient(cs, _): return .gradient(cs, index)
            }
        }

        func withAddedColor(_ color: String, at index: Int) -> Mode {
            switch self {
            case let .single(c): return .gradient([c, color], 1)
            case let .gradient(cs, _):
                var cs = cs
                cs.insert(color, at: index)
                return .gradient(cs, index + 1)
            }
        }

        func withRemovedColor(_ index: Int) -> Mode {
            switch self {
            case .single: return self
            case let .gradient(cs, selected):
                if cs.count == 1 { return .gradient(cs, 0) }
                var cs = cs
                cs.remove(at: index)
                return .gradient(cs, min(selected, cs.count - 1))
            }
        }
    }

    final class Swatch: Control {
        var removed = false
        var click: (() -> Void)?
        var ringColor: NSColor = .clear
        private var selection: View?

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            layer?.cornerRadius = frameRect.height / 2
            scaleOnClick = true
            set(handler: { [weak self] _ in
                if self?.removed == false { self?.click?() }
            }, for: .Click)
        }

        required init?(coder: NSCoder) { fatalError() }

        func update(color: NSColor, isSelected: Bool, animated: Bool) {
            backgroundColor = color.withAlphaComponent(1)
            if animated { layer?.animateBackground() }
            if isSelected {
                let current: View
                if let c = selection {
                    current = c
                } else {
                    current = View(frame: bounds.insetBy(dx: 2, dy: 2))
                    current.layer?.cornerRadius = current.frame.height / 2
                    current.layer?.borderWidth = 2
                    selection = current
                    addSubview(current)
                    if animated {
                        current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                        current.layer?.animateScaleSpring(from: 0.1, to: 1.0, duration: 0.3, removeOnCompletion: false, bounce: false)
                    }
                }
                current.layer?.borderColor = ringColor.cgColor
                current.layer?.animateBorderColor()
            } else if let selection {
                self.selection = nil
                performSubviewRemoval(selection, animated: animated)
                selection.layer?.animateScaleSpring(from: 1, to: 0.1, duration: 0.3, bounce: false)
            }
        }

        override func layout() {
            super.layout()
            selection?.center()
        }
    }

    final class Swatches: View {
        private(set) var selected = 0
        private var colors: [NSColor] = []
        var select: ((Int) -> Void)?
        var ringColor: NSColor = .clear
        var count: Int { colors.count }

        func update(colors: [NSColor], selected: Int, animated: Bool) {
            self.colors = colors
            self.selected = selected
            var subviews = self.subviews.filter { ($0 as? Swatch)?.removed == false }
            if subviews.count > colors.count {
                while subviews.count != colors.count {
                    if let view = subviews.removeLast() as? Swatch {
                        view.removed = true
                        performSubviewRemoval(view, animated: animated)
                        view.layer?.animateScaleSpring(from: 1, to: 0.1, duration: 0.3, removeOnCompletion: false, bounce: false)
                    }
                }
            } else if subviews.count < colors.count {
                while subviews.count != colors.count {
                    let n = CGFloat(subviews.count)
                    let color = Swatch(frame: NSMakeRect(30 * n + n * 5, 0, 30, 30))
                    addSubview(color)
                    subviews.append(color)
                    if animated {
                        color.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                        color.layer?.animateScaleSpring(from: 0.1, to: 1, duration: 0.3, bounce: false)
                    }
                }
            }
            self.selected = max(0, min(colors.count - 1, self.selected))
            for (i, color) in colors.enumerated() {
                let view = subviews[i] as? Swatch
                view?.ringColor = ringColor
                view?.update(color: color, isSelected: selected == i, animated: animated)
                view?.click = { [weak self] in
                    self?.selected = i
                    self?.select?(i)
                }
            }
        }

        func size() -> NSSize {
            let n = CGFloat(colors.count)
            return NSMakeSize(30 * n + max(0, (n - 1) * 5), 30)
        }
    }

    final class HexBox: View {
        var resetClick: (() -> Void)?
        let resetButton = ImageButton()

        init(frame frameRect: NSRect, env: LabEnv) {
            super.init(frame: frameRect)
            layer?.cornerRadius = frameRect.height / 2
            layer?.borderWidth = 1
            layer?.borderColor = env.palette.border.cgColor
            backgroundColor = env.palette.background
            resetButton.set(image: env.images.image("icon.stickerPanelClear")!, for: .Normal)
            _ = resetButton.sizeToFit()
            addSubview(resetButton)
            resetButton.set(handler: { [weak self] _ in self?.resetClick?() }, for: .Click)
        }

        required init(frame frameRect: NSRect) { fatalError() }
        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            updateLayout(size: frame.size, transition: .immediate)
        }

        func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
            transition.updateFrame(view: resetButton, frame: resetButton.centerFrameY(x: frame.width - resetButton.frame.width - 5))
        }
    }

    final class Strip: View {
        let colorEditor: HexBox
        let addColor = ImageButton()
        let colorsView = Swatches()
        var mode: Mode = .single("#ffffff")
        var canUseGradient = false {
            didSet { addColor.isHidden = !canUseGradient }
        }

        init(frame frameRect: NSRect, env: LabEnv, transparent: Bool) {
            colorEditor = HexBox(frame: NSMakeRect(0, 4, 125, 30), env: env)
            super.init(frame: frameRect)
            addSubview(colorEditor)
            addSubview(addColor)
            addSubview(colorsView)
            colorsView.ringColor = env.palette.grayBackground
            if transparent {
                backgroundColor = .clear
                border = []
            } else {
                backgroundColor = env.palette.grayBackground
                border = [.Top, .Bottom]
                borderColor = env.palette.border
            }
            addColor.set(image: env.images.image("icon.wallpaperColorAdd")!, for: .Normal)
            _ = addColor.sizeToFit()
            colorEditor.resetClick = { [weak self] in
                guard let self else { return }
                self.updateMode(self.mode.withRemovedColor(self.colorsView.selected), animated: true)
            }
            addColor.set(handler: { [weak self] _ in
                guard let self else { return }
                let index = self.colorsView.selected
                self.updateMode(self.mode.withAddedColor(self.mode.colors[index], at: index), animated: true)
            }, for: .Click)
            colorsView.select = { [weak self] index in
                guard let self else { return }
                self.updateMode(self.mode.withUpdatedIndex(index), animated: true)
            }
        }

        required init(frame frameRect: NSRect) { fatalError() }
        required init?(coder: NSCoder) { fatalError() }

        func updateMode(_ mode: Mode, animated: Bool) {
            self.mode = mode
            colorsView.update(colors: mode.colors.map(ColorPickersScene.hexColor), selected: mode.selected, animated: animated)
            switch mode {
            case .single: addColor.isHidden = !canUseGradient
            case let .gradient(cs, _): addColor.isHidden = cs.count > 3
            }
            updateLayout(size: frame.size, transition: animated ? .animated(duration: 0.2, curve: .easeInOut) : .immediate)
        }

        func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
            transition.updateFrame(view: colorsView, frame: CGRect(origin: .init(x: 10, y: 4), size: colorsView.size()))
            var width: CGFloat = colorsView.frame.width > 0 ? frame.width - (colorsView.frame.width + 30) : (size.width - 20)
            if colorsView.count < 4, !addColor.isHidden {
                width -= (addColor.frame.width + 10)
            }
            transition.updateFrame(view: colorEditor, frame: NSMakeRect(10 + colorsView.frame.maxX, 4, width, 30))
            colorEditor.updateLayout(size: colorEditor.frame.size, transition: transition)
            transition.updateFrame(view: addColor, frame: addColor.centerFrameY(x: frame.width - addColor.frame.width - 10))
        }

        override func layout() {
            updateLayout(size: frame.size, transition: .immediate)
        }
    }

    final class Host: NSView {
        override var isFlipped: Bool { true }
        var strip: Strip?
    }

    struct Setup {
        var mode: Mode
        var canUseGradient = false
        var transparent = false
        var width: CGFloat = 350
    }

    static func legacy(_ s: Setup) -> (LabEnv) -> NSView {
        { env in
            _ = GlassScene.labTheme(env)
            let size = NSSize(width: s.width, height: 38)
            let host = Host(frame: NSRect(origin: .zero, size: size))
            host.wantsLayer = true
            host.layer?.backgroundColor = env.palette.background.cgColor
            let strip = Strip(frame: NSRect(origin: .zero, size: size), env: env, transparent: s.transparent)
            strip.canUseGradient = s.canUseGradient
            strip.updateMode(s.mode, animated: false)
            host.addSubview(strip)
            host.strip = strip
            strip.layoutSubtreeIfNeeded()
            return host
        }
    }

    static func list(_ colors: [String]) -> String {
        "[" + colors.map { "\"\($0)\"" }.joined(separator: ", ") + "]"
    }

    static let handlers = """
    on select(id, i) { if single == false { selected = i } }
    on add(id) {
        let c = colors[selected]
        colors = slice(colors, 0, selected + 1) + [c] + slice(colors, selected + 1, count(colors))
        selected = selected + 1
        single = false
    }
    on remove(id) {
        if single == false && count(colors) > 1 {
            colors = slice(colors, 0, selected) + slice(colors, selected + 1, count(colors))
            selected = min(selected, count(colors) - 1)
        }
    }
    """

    static func variant(_ name: String, _ s: Setup) -> LabVariant {
        let single: Bool
        if case .single = s.mode { single = true } else { single = false }
        let loom = "VStack(spacing: 0, alignment: .leading) { ColorStrip(colors: colors, selected: selected, hex: $hex, add: single ? canAdd : true, transparent: \(s.transparent)).frame(width: \(Int(s.width))) }.frame(width: \(Int(s.width)), height: 38).background(.card)"
        let decls = "state colors = \(list(s.mode.colors))\nstate selected = \(s.mode.selected)\nstate single = \(single)\nstate canAdd = \(s.canUseGradient)\nstate hex = \"\"\n" + handlers
        return LabVariant(name: name, size: NSSize(width: s.width, height: 38), legacy: legacy(s), loom: loom, decls: decls)
    }

    static func changed(_ v: LabVariant, to mode: Mode) -> LabVariant {
        var v = v
        let single: Bool
        if case .single = mode { single = true } else { single = false }
        let state: [String: Value] = ["colors": .list(mode.colors.map { .string($0) }), "selected": .int(mode.selected), "single": .bool(single)]
        v.animate = .change
        v.legacyChange = { root in (root as? Host)?.strip?.updateMode(mode, animated: true) }
        v.loomChange = state
        v.perfLegacyUpdate = { root in
            (root as? Host)?.strip?.updateMode(mode, animated: true)
            root.layoutSubtreeIfNeeded()
            root.displayIfNeeded()
        }
        v.perfLoomUpdate = state
        return v
    }

    static func settled(_ v: LabVariant, to mode: Mode) -> LabVariant {
        var v = changed(v, to: mode)
        v.inputs = [.change]
        v.animate = nil
        return v
    }

    static func reverting(_ v: LabVariant, to mode: Mode) -> LabVariant {
        var v = v
        v.perfLegacyRevert = { root in
            (root as? Host)?.strip?.updateMode(mode, animated: true)
            root.layoutSubtreeIfNeeded()
            root.displayIfNeeded()
        }
        return v
    }

    static func click(_ p: CGPoint) -> LabInput {
        .act(legacy: { root in
            guard let control = LabInputDriver.legacyControl(root, at: p) else { return }
            ColorPickersScene.gesture(control, [root.convert(p, to: control)])
        }, loom: { root in
            ColorPickersScene.gesture(root, [p])
        })
    }

    static func mouse(_ type: NSEvent.EventType, _ p: CGPoint) -> LabInput {
        func send(_ view: NSView, _ q: CGPoint) {
            LabMouseLocation.install()
            LabMouseLocation.point = view.convert(q, to: nil)
            guard let e = ColorPickersScene.mouse(type, view, q) else { return }
            if type == .leftMouseDown { view.mouseDown(with: e) } else { view.mouseUp(with: e) }
            if type == .leftMouseUp { LabMouseLocation.point = nil }
        }
        return .act(legacy: { root in
            guard let control = LabInputDriver.legacyControl(root, at: p) else { return }
            if type == .leftMouseDown {
                control.controlState = .Highlight
            } else {
                control.controlState = .Hover
                control.send(event: .Click)
            }
        }, loom: { root in
            send(root, p)
        })
    }

    static func clicked(_ v: LabVariant, _ p: CGPoint) -> LabVariant {
        var v = v
        v.inputs = [mouse(.leftMouseDown, p)]
        v.animate = mouse(.leftMouseUp, p)
        return v
    }

    static func clickedTwice(_ v: LabVariant, _ a: CGPoint, _ b: CGPoint) -> LabVariant {
        var v = v
        v.inputs = [click(a), mouse(.leftMouseDown, b)]
        v.animate = mouse(.leftMouseUp, b)
        return v
    }

    static func pressed(_ v: LabVariant, _ p: CGPoint) -> LabVariant {
        var v = v
        v.inputs = [.press(p)]
        return v
    }

    static func variants() -> [LabVariant] {
        let blue = "#2481cc", orange = "#ff8800", green = "#40c040", pink = "#ff3399"
        var out: [LabVariant] = []
        out.append(variant("single", Setup(mode: .single(blue))))
        out.append(variant("single-add", Setup(mode: .single(blue), canUseGradient: true)))
        out.append(variant("two", Setup(mode: .gradient([blue, orange], 0))))
        out.append(variant("two-second", Setup(mode: .gradient([blue, orange], 1))))
        out.append(variant("three", Setup(mode: .gradient([blue, orange, green], 1))))
        out.append(variant("four", Setup(mode: .gradient([blue, orange, green, pink], 3))))
        out.append(variant("transparent", Setup(mode: .gradient([blue, orange], 1), transparent: true, width: 380)))
        out.append(variant("wide", Setup(mode: .gradient([blue, orange, green], 2), width: 380)))
        out.append(variant("narrow", Setup(mode: .gradient([blue, orange, green], 0), width: 260)))
        out.append(variant("white", Setup(mode: .single("#ffffff"), canUseGradient: true)))
        out.append(changed(variant("add-first", Setup(mode: .single(blue), canUseGradient: true)), to: .gradient([blue, blue], 1)))
        out.append(changed(variant("add-third", Setup(mode: .gradient([blue, orange], 0))), to: .gradient([blue, blue, orange], 1)))
        out.append(changed(variant("add-fourth", Setup(mode: .gradient([blue, orange, green], 2))), to: .gradient([blue, orange, green, green], 3)))
        out.append(changed(variant("remove-middle", Setup(mode: .gradient([blue, orange, green], 1))), to: .gradient([blue, green], 1)))
        out.append(changed(variant("remove-last", Setup(mode: .gradient([blue, orange, green, pink], 3))), to: .gradient([blue, orange, green], 2)))
        out.append(changed(variant("select", Setup(mode: .gradient([blue, orange, green], 0))), to: .gradient([blue, orange, green], 2)))
        out.append(changed(variant("recolor", Setup(mode: .gradient([blue, orange], 1))), to: .gradient([blue, "#7a10c0"], 1)))
        out.append(settled(variant("add-first-done", Setup(mode: .single(blue), canUseGradient: true)), to: .gradient([blue, blue], 1)))
        out.append(settled(variant("remove-middle-done", Setup(mode: .gradient([blue, orange, green], 1))), to: .gradient([blue, green], 1)))
        out.append(clicked(variant("click-swatch", Setup(mode: .gradient([blue, orange, green], 0))), CGPoint(x: 85, y: 19)))
        out.append(clicked(variant("click-add", Setup(mode: .gradient([blue, orange], 0), width: 350)), CGPoint(x: 325, y: 19)))
        out.append(clicked(variant("click-close", Setup(mode: .gradient([blue, orange, green], 1))), CGPoint(x: 280, y: 19)))
        out.append(clickedTwice(variant("click-add-close", Setup(mode: .gradient([blue, orange], 0))), CGPoint(x: 325, y: 19), CGPoint(x: 280, y: 19)))
        out.append(clicked(variant("click-add-single", Setup(mode: .single(blue), canUseGradient: true)), CGPoint(x: 325, y: 19)))
        out.append(pressed(variant("press-swatch", Setup(mode: .gradient([blue, orange, green], 0))), CGPoint(x: 50, y: 19)))
        out.append(reverting(changed(variant("perf-select", Setup(mode: .gradient([blue, orange, green], 0))), to: .gradient([blue, orange, green], 2)), to: .gradient([blue, orange, green], 0)))
        out.append(reverting(changed(variant("perf-recolor", Setup(mode: .gradient([blue, orange], 1))), to: .gradient([blue, "#7a10c0"], 1)), to: .gradient([blue, orange], 1)))
        out.append(reverting(changed(variant("perf-add", Setup(mode: .gradient([blue, orange], 0))), to: .gradient([blue, blue, orange], 1)), to: .gradient([blue, orange], 0)))
        return out
    }
}
