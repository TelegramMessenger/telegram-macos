import AppKit
import HarnessCore
import QuartzCore

final class DictationFlightPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        isExcludedFromWindowsMenu = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class DictationFlightOverlay {
    struct Word {
        let text: String
        let from: CGRect
    }

    static let shared = DictationFlightOverlay()
    static let handoff = 0.11
    static let smear: [(delay: Double, opacity: Float)] = [(0.0025, 0.34), (0.005, 0.26), (0.0075, 0.18), (0.01, 0.11), (0.0125, 0.06)]

    private var panel: DictationFlightPanel?
    private var flying = 0
    var slowMotion: Float = 1
    var testSpeed: Float = 1
    private var lastLanding: (x: CGFloat, y: CGFloat, until: CFTimeInterval)?
    private(set) var flights = 0

    var isFlying: Bool {
        flying > 0
    }

    func fly(_ words: [Word], to caret: DictationCaret, duration: Double, intensity: CGFloat, dark: Bool, tint: DictationRGB? = nil, spray: Bool = false) {
        let tone: (CGFloat) -> (red: CGFloat, green: CGFloat, blue: CGFloat) = tint.map { base in { DictationFlightTint.tone($0, base: base) } } ?? DictationFlightTint.tone
        guard !words.isEmpty else { return }
        let rect = caret.rect
        let point = CGPoint(x: rect.midX, y: rect.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else { return }
        let panel = prepare(on: screen)
        guard let root = panel.contentView?.layer else { return }
        let origin = panel.frame.origin
        let scale = screen.backingScaleFactor
        let target = caret.font ?? NSFont.systemFont(ofSize: min(max(rect.height * 0.86, 11), 30))
        let spriteSize = DictationFlightPath.lerp(16, 30, pow(intensity, 1.2))
        let sprite = NSFont.systemFont(ofSize: spriteSize, weight: .semibold)
        let start = root.convertTime(CACurrentMediaTime(), from: nil)
        let from = DictationFlightText.start(caret: CGPoint(x: rect.minX, y: rect.midY), inFlight: lastLanding, now: start)
        let caretX = from.x
        let lineY = from.y
        let flown = Array(words.prefix(DictationFlight.maximumWords))
        let pieces = flown.map { DictationFlightText(piece: $0.text) }
        let measure: (String) -> CGFloat = { ($0 as NSString).size(withAttributes: [.font: target]).width }
        let lineHeight = max(rect.height, ceil(target.ascender - target.descender + target.leading))
        let landings = DictationFlightText.landings(pieces, caret: caretX, line: 0, lineStart: caret.lineStart, right: caret.right, width: measure, space: measure(" "))
        for (index, word) in flown.enumerated() {
            let text = pieces[index].word
            guard !text.isEmpty else { continue }
            let spriteWidth = ceil((text as NSString).size(withAttributes: [.font: sprite]).width) + 4
            let landing = landings[index]
            let from = CGPoint(x: word.from.midX - origin.x, y: word.from.midY - origin.y)
            let landingY = DictationFlightText.lineCentre(caret: lineY, line: landing.line, lineHeight: lineHeight, fieldBottom: caret.bottom)
            let to = CGPoint(x: landing.start + landing.width / 2 - origin.x, y: landingY - origin.y)
            let begin = start + DictationFlight.stagger * Double(index)
            let path = DictationFlightPath(from: from, to: to, intensity: intensity, index: flights * 13 + index, duration: duration)
            let size = CGSize(width: spriteWidth, height: ceil(sprite.ascender - sprite.descender + sprite.leading))
            launch(text, path: path, begin: begin, size: size, font: sprite, land: target.pointSize / spriteSize, dark: dark, scale: scale, root: root, tone: tone)
            if spray {
                dissolve(DictationDust.spray(from: from, count: flown.count > 3 ? 6 : 10, seed: flights * 13 + index), colors: [Self.color(tone(0.95)), Self.color(tone(0.65)), Self.color(tone(0.35))], begin: begin, scale: scale, root: root)
            }
            strike(at: to, width: landing.width, height: min(lineHeight, 30), begin: begin + duration, seed: flights * 13 + index, crowd: flown.count, dark: dark, scale: scale, root: root)
            lastLanding = (landing.start + landing.width, landingY, begin + duration + 0.15)
        }
        flights += 1
    }

    static func color(_ tone: (red: CGFloat, green: CGFloat, blue: CGFloat), alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: tone.red, green: tone.green, blue: tone.blue, alpha: alpha)
    }

    static func ink(_ heat: CGFloat, dark: Bool, tone: (CGFloat) -> (red: CGFloat, green: CGFloat, blue: CGFloat) = DictationFlightTint.tone) -> CGColor {
        let heat = min(max(heat, 0), 1)
        if dark {
            let cool = tone(0.82)
            return CGColor(srgbRed: 0.93 + (cool.red - 0.93) * heat, green: 0.93 + (cool.green - 0.93) * heat, blue: 0.94 + (cool.blue - 0.94) * heat, alpha: 1)
        }
        let blue = tone(0.45)
        let mix = heat * 0.65
        return CGColor(srgbRed: 0.1 + (blue.red - 0.1) * mix, green: 0.1 + (blue.green - 0.1) * mix, blue: 0.12 + (blue.blue - 0.12) * mix, alpha: 1)
    }

    private func prepare(on screen: NSScreen) -> DictationFlightPanel {
        let panel = self.panel ?? {
            let panel = DictationFlightPanel()
            let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.wantsLayer = true
            view.layer?.masksToBounds = false
            view.autoresizingMask = [.width, .height]
            panel.contentView = view
            self.panel = panel
            return panel
        }()
        if panel.frame != screen.frame {
            panel.setFrame(screen.frame, display: false)
        }
        if flying == 0, let root = panel.contentView?.layer, root.speed != slowMotion {
            root.timeOffset = root.convertTime(CACurrentMediaTime(), from: nil)
            root.beginTime = CACurrentMediaTime()
            root.speed = slowMotion
        }
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        return panel
    }

    private func launch(_ text: String, path: DictationFlightPath, begin: CFTimeInterval, size: CGSize, font: NSFont, land: CGFloat, dark: Bool, scale: CGFloat, root: CALayer, tone: (CGFloat) -> (red: CGFloat, green: CGFloat, blue: CGFloat)) {
        let steps = max(Int(path.duration * 120), 24)
        var positions: [NSValue] = []
        var transforms: [NSValue] = []
        var colors: [CGColor] = []
        var embers: [CGColor] = []
        var glows: [NSNumber] = []
        for step in 0...steps {
            let age = path.duration * Double(step) / Double(steps)
            let u = CGFloat(step) / CGFloat(steps)
            positions.append(NSValue(point: path.point(at: age)))
            let grow = min(CGFloat(age) * 10, 1)
            let e = DictationFlightPath.smooth(0.15, 0.85, u)
            let k = DictationFlightPath.lerp(0.3, 1, grow) * DictationFlightPath.lerp(1, land, e)
            transforms.append(NSValue(caTransform3D: CATransform3DScale(CATransform3DMakeRotation(path.angle(at: age), 0, 0, 1), k, k, 1)))
            let heat = path.heat(at: age)
            colors.append(Self.ink(heat, dark: dark, tone: tone))
            embers.append(Self.color(tone(0.45 + heat * 0.4)))
            glows.append(NSNumber(value: Float(min(heat * 1.1, 1))))
        }
        let total = path.duration + Self.handoff
        let landing = path.duration / total
        let layers = [(0.0, Float(1))] + Self.smear.map { ($0.delay, $0.opacity) }
        for (offset, (delay, peak)) in layers.enumerated() {
            let layer = CATextLayer()
            layer.contentsScale = scale
            layer.font = font
            layer.fontSize = font.pointSize
            layer.string = text
            layer.alignmentMode = .center
            layer.truncationMode = .none
            layer.bounds = CGRect(origin: .zero, size: size)
            layer.position = path.to
            layer.opacity = 0
            layer.foregroundColor = Self.ink(1, dark: dark, tone: tone)
            layer.shadowColor = Self.color(tone(0.3))
            layer.shadowRadius = offset == 0 ? 3 + 4 * path.intensity : 3
            layer.shadowOffset = .zero
            layer.shadowOpacity = offset == 0 ? 0 : 0.5
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            root.addSublayer(layer)
            CATransaction.commit()
            let move = CAKeyframeAnimation(keyPath: "position")
            move.values = positions + [positions.last!]
            move.keyTimes = Self.times(steps, landing: landing)
            let turn = CAKeyframeAnimation(keyPath: "transform")
            turn.values = transforms + [transforms.last!]
            turn.keyTimes = move.keyTimes
            let tint = CAKeyframeAnimation(keyPath: "foregroundColor")
            tint.values = offset == 0 ? colors + [colors.last!] : embers + [embers.last!]
            tint.keyTimes = move.keyTimes
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            if offset == 0 {
                let frame: Double = DictationLightning.step / total
                let blink: [Float] = DictationLightning.blink.map { $0 * peak }
                let stops: [NSNumber] = (0..<blink.count).map { NSNumber(value: landing + Double($0) * frame) }
                fade.calculationMode = .discrete
                fade.values = [Float(0), peak] + blink
                fade.keyTimes = [NSNumber(value: 0), NSNumber(value: 0.04)] + stops + [NSNumber(value: 1)]
            } else {
                fade.values = [0, peak, peak, 0]
                fade.keyTimes = [0, NSNumber(value: 0.04), NSNumber(value: landing), 1]
            }
            var animations: [CAAnimation] = [move, turn, tint, fade]
            if offset == 0 {
                let glow = CAKeyframeAnimation(keyPath: "shadowOpacity")
                glow.values = glows + [0]
                glow.keyTimes = move.keyTimes
                animations.append(glow)
            }
            let group = CAAnimationGroup()
            group.animations = animations
            group.duration = total
            group.beginTime = begin + delay
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false
            layer.add(group, forKey: "flight")
            retire(layer, after: begin + delay + total)
        }
    }

    static func times(_ steps: Int, landing: Double) -> [NSNumber] {
        (0...steps).map { NSNumber(value: landing * Double($0) / Double(steps)) } + [1]
    }

    static let lightning = DictationLightningPalette.current

    private func strike(at centre: CGPoint, width: CGFloat, height: CGFloat, begin: CFTimeInterval, seed: Int, crowd: Int, dark: Bool, scale: CGFloat, root: CALayer) {
        let palette = Self.lightning
        let total = crowd > 3 ? 8 : 13
        let steps = DictationLightning.steps
        let frames = (0..<steps).map { DictationLightning.sparks(centre: centre, width: width, height: height, count: DictationLightning.count(step: $0, of: total), seed: seed, step: $0) }
        let box = DictationLightning.bounds(frames, margin: 4)
        let life = DictationLightning.life
        var keyTimes: [NSNumber] = (0..<steps).map { NSNumber(value: Double($0) / Double(steps)) }
        keyTimes.append(1)
        flash(at: centre, width: width, palette: palette, begin: begin, root: root)
        let container = CALayer()
        container.frame = box
        container.opacity = 0
        let tones = dark ? (core: palette.core, hot: palette.hot, glow: palette.glow) : (core: palette.glow, hot: palette.glow, glow: palette.glow)
        let strands: [(width: CGFloat, fill: CGColor, shadow: CGColor, radius: CGFloat)] = [
            (5, Self.color(tones.glow, alpha: 0.55), Self.color(tones.glow), 5),
            (2, Self.color(tones.hot), Self.color(tones.hot), 2),
            (0.9, Self.color(tones.core), Self.color(tones.core, alpha: 0.9), 1),
        ]
        for strand in strands {
            let layer = CAShapeLayer()
            layer.contentsScale = scale
            layer.frame = container.bounds
            layer.fillColor = strand.fill
            layer.shadowColor = strand.shadow
            layer.shadowRadius = strand.radius
            layer.shadowOpacity = 1
            layer.shadowOffset = .zero
            let paths = frames.map { Self.boltPath($0, width: strand.width, origin: box.origin) }
            layer.path = paths.last
            layer.shadowPath = paths.last
            let shape = CAKeyframeAnimation(keyPath: "path")
            shape.values = paths
            shape.keyTimes = keyTimes
            shape.calculationMode = .discrete
            let shadow = CAKeyframeAnimation(keyPath: "shadowPath")
            shadow.values = paths
            shadow.keyTimes = keyTimes
            shadow.calculationMode = .discrete
            let group = CAAnimationGroup()
            group.animations = [shape, shadow]
            group.duration = life
            group.beginTime = begin
            group.fillMode = .both
            group.isRemovedOnCompletion = false
            layer.add(group, forKey: "sparks")
            container.addSublayer(layer)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.addSublayer(container)
        CATransaction.commit()
        let flicker = CAKeyframeAnimation(keyPath: "opacity")
        flicker.values = (0...steps).map { NSNumber(value: Float(DictationLightning.brightness(step: $0))) }
        var flickerTimes: [NSNumber] = (0...steps).map { NSNumber(value: Double($0) / Double(steps + 1)) }
        flickerTimes.append(1)
        flicker.keyTimes = flickerTimes
        flicker.calculationMode = .discrete
        flicker.duration = life + DictationLightning.step
        flicker.beginTime = begin
        flicker.fillMode = .forwards
        flicker.isRemovedOnCompletion = false
        container.add(flicker, forKey: "flicker")
        retire(container, after: begin + life + DictationLightning.step)
        let ink = Self.ink(1, dark: dark)
        dissolve(DictationLightning.dissolve(centre: centre, width: width, height: height, count: crowd > 3 ? 9 : 16, seed: seed), colors: [ink, ink, Self.color(tones.hot)], begin: begin, scale: scale, root: root)
    }

    private func dissolve(_ dust: [DictationDust], colors: [CGColor], begin: CFTimeInterval, scale: CGFloat, root: CALayer) {
        for grain in dust {
            let layer = CALayer()
            layer.contentsScale = scale
            layer.bounds = CGRect(x: 0, y: 0, width: grain.size * 2, height: grain.size * 2)
            layer.cornerRadius = grain.size
            layer.backgroundColor = colors[grain.color % colors.count]
            layer.position = grain.start
            layer.opacity = 0
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            root.addSublayer(layer)
            CATransaction.commit()
            let track = grain.track()
            let move = CAKeyframeAnimation(keyPath: "position")
            move.values = track.map { NSValue(point: $0.position) }
            let shape = CAKeyframeAnimation(keyPath: "transform")
            shape.values = track.map { sample in
                let turn = CATransform3DMakeRotation(atan2(sample.velocity.dy, sample.velocity.dx), 0, 0, 1)
                return NSValue(caTransform3D: CATransform3DScale(turn, DictationDust.stretch(sample.velocity), 1, 1))
            }
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = (0...DictationDust.steps).map { NSNumber(value: Float(DictationDust.alpha(at: grain.life * Double($0) / Double(DictationDust.steps), life: grain.life))) }
            let group = CAAnimationGroup()
            group.animations = [move, shape, fade]
            group.duration = grain.life
            group.beginTime = begin
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false
            layer.add(group, forKey: "dissolve")
            retire(layer, after: begin + grain.life)
        }
    }

    static func color(_ tone: DictationRGB, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: tone.red, green: tone.green, blue: tone.blue, alpha: alpha)
    }

    static func boltPath(_ bolts: [DictationBolt], width: CGFloat, origin: CGPoint) -> CGPath {
        let path = CGMutablePath()
        for bolt in bolts {
            let outline = DictationLightning.ribbon(bolt.points, width: width * bolt.weight)
            guard let first = outline.first else { continue }
            path.move(to: CGPoint(x: first.x - origin.x, y: first.y - origin.y))
            for point in outline.dropFirst() {
                path.addLine(to: CGPoint(x: point.x - origin.x, y: point.y - origin.y))
            }
            path.closeSubpath()
        }
        return path
    }

    private func flash(at centre: CGPoint, width: CGFloat, palette: DictationLightningPalette, begin: CFTimeInterval, root: CALayer) {
        let glow = CAGradientLayer()
        glow.type = .radial
        glow.colors = [Self.color(palette.core, alpha: 0.55), Self.color(palette.glow, alpha: 0.22), Self.color(palette.glow, alpha: 0)]
        glow.locations = [0, 0.35, 1]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        let radius = width * 0.55 + 18
        glow.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2 * 0.62)
        glow.position = centre
        glow.opacity = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.addSublayer(glow)
        CATransaction.commit()
        let life = DictationLightning.step * 3
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 0.45, 0]
        fade.keyTimes = [0, NSNumber(value: 1.0 / 3), NSNumber(value: 2.0 / 3), 1]
        fade.calculationMode = .discrete
        fade.duration = life
        fade.beginTime = begin
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        glow.add(fade, forKey: "flash")
        retire(glow, after: begin + life)
    }

    private func retire(_ layer: CALayer, after end: CFTimeInterval) {
        flying += 1
        let root = layer.superlayer
        let now = root?.convertTime(CACurrentMediaTime(), from: nil) ?? CACurrentMediaTime()
        let delay = max(end - now, 0) / Double(max(root?.speed ?? 1, 0.01)) + 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.removeFromSuperlayer()
                CATransaction.commit()
                guard let self else { return }
                self.flying -= 1
                if self.flying == 0 {
                    self.panel?.orderOut(nil)
                }
            }
        }
    }

    func snapshot(to url: URL) -> Bool {
        guard isFlying, let panel, let root = panel.contentView?.layer, let presented = root.presentation() else { return false }
        let scale = panel.backingScaleFactor
        let width = Int(panel.frame.width * scale)
        let height = Int(panel.frame.height * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.scaleBy(x: scale, y: scale)
        presented.render(in: context)
        guard let image = context.makeImage(), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
    }
}
