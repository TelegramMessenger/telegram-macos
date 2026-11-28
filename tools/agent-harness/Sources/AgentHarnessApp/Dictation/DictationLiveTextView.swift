import AppKit
import HarnessCore
import NaturalLanguage
import QuartzCore

final class DictationLiveTextPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(origin: .zero, size: DictationLiveTextView.panelSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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
        level = .statusBar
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

final class DictationLiveTextView: NSView {
    static let panelSize = NSSize(width: 460, height: 58)
    static let pillHeight: CGFloat = 30
    static let padding: CGFloat = 14
    static let spacing: CGFloat = 4.5
    static let font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
    static let rise: CGFloat = 5
    static let blur: Double = 3.5
    static let wordIn: CFTimeInterval = 0.32
    static let resize: CFTimeInterval = 0.24

    private let pill = CALayer()
    private let wordsHost = CALayer()
    private let fade = CAGradientLayer()
    private var layers: [Int: CATextLayer] = [:]
    private var model = DictationLiveWords()
    private var flown = 0
    static let sentOpacity: Float = 0.4
    private var palette = DotScopePalette.text(dark: true)
    var reduceMotion = false
    var dark = true {
        didSet {
            guard dark != oldValue else { return }
            palette = DotScopePalette.text(dark: dark)
            applyPalette()
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerUsesCoreImageFilters = true
        layer?.masksToBounds = false
        pill.cornerRadius = Self.pillHeight / 2
        pill.cornerCurve = .continuous
        pill.borderWidth = 0.5
        pill.shadowOpacity = 1
        pill.shadowRadius = 8
        pill.shadowOffset = CGSize(width: 0, height: -2)
        pill.masksToBounds = false
        wordsHost.masksToBounds = true
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor]
        fade.locations = [0, 0.12, 1]
        layer?.addSublayer(pill)
        layer?.addSublayer(wordsHost)
        applyPalette()
        pill.opacity = 0
    }

    required init?(coder: NSCoder) {
        nil
    }

    var isEmpty: Bool {
        model.words.isEmpty
    }

    func reset() {
        flown = 0
        model.reset()
        for layer in layers.values {
            layer.removeFromSuperlayer()
        }
        layers = [:]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pill.opacity = 0
        pill.frame = CGRect(x: bounds.midX - Self.pillHeight / 2, y: bounds.midY - Self.pillHeight / 2, width: Self.pillHeight, height: Self.pillHeight)
        wordsHost.frame = pill.frame
        CATransaction.commit()
    }

    func show(committed: String, volatile: String) {
        let fresh = model.update(committed: committed, volatile: volatile)
        layout(fresh: fresh)
    }

    var flightColor: CGColor {
        textColor(committed: true)
    }

    func takeFlights(_ count: Int) -> [CGRect] {
        guard count > 0, let window, let host = layer else { return [] }
        let pillRect = window.convertToScreen(convert(pill.frame, to: nil))
        var rects: [CGRect] = []
        CATransaction.begin()
        CATransaction.setAnimationDuration(reduceMotion ? 0 : 0.25)
        for index in flown..<(flown + count) {
            guard index < model.words.count, let word = layers[model.words[index].id] else {
                let edge = index < model.words.count ? pillRect.minX + Self.padding : pillRect.maxX - Self.padding
                rects.append(CGRect(x: edge - 8, y: pillRect.midY - 8, width: 16, height: 16))
                continue
            }
            let inHost = word.convert(word.bounds, to: host)
            rects.append(window.convertToScreen(convert(inHost, to: nil)))
            word.opacity = Self.sentOpacity
        }
        CATransaction.commit()
        flown += count
        return rects
    }

    private func applyPalette() {
        pill.backgroundColor = Self.color(palette.plate)
        pill.borderColor = Self.color(palette.rim)
        pill.shadowColor = Self.color(palette.shadow)
        for (id, layer) in layers {
            let committed = model.words.first { $0.id == id }?.committed ?? true
            layer.foregroundColor = textColor(committed: committed)
        }
    }

    private func textColor(committed: Bool) -> CGColor {
        let core = palette.core
        let base = palette.base
        let color = committed ? core : base
        return NSColor(srgbRed: CGFloat(color.x), green: CGFloat(color.y), blue: CGFloat(color.z), alpha: committed ? 1 : 0.72).cgColor
    }

    static func color(_ value: SIMD4<Float>) -> CGColor {
        NSColor(srgbRed: CGFloat(value.x), green: CGFloat(value.y), blue: CGFloat(value.z), alpha: CGFloat(value.w)).cgColor
    }

    static func width(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private func layout(fresh: Set<Int>) {
        let visible = model.visible
        let ids = Set(visible.map(\.id))
        let scale = window?.backingScaleFactor ?? 2
        for (id, layer) in layers where !ids.contains(id) {
            layer.removeFromSuperlayer()
            layers[id] = nil
        }
        let language = NLLanguageRecognizer.dominantLanguage(for: visible.map(\.text).joined(separator: " "))
        let rtl = NSParagraphStyle.defaultWritingDirection(forLanguage: language?.rawValue) == .rightToLeft
        let widths = visible.map { Self.width($0.text) }
        let textWidth = widths.reduce(0, +) + Self.spacing * CGFloat(max(visible.count - 1, 0))
        let maxWidth = bounds.width - 16
        let pillWidth = visible.isEmpty ? Self.pillHeight : min(textWidth + 2 * Self.padding, maxWidth)
        let pillFrame = CGRect(x: (bounds.width - pillWidth) / 2, y: (bounds.height - Self.pillHeight) / 2, width: pillWidth, height: Self.pillHeight)
        let innerWidth = pillWidth - 2 * Self.padding
        let lineHeight = ceil(Self.font.ascender - Self.font.descender + Self.font.leading)
        CATransaction.begin()
        CATransaction.setAnimationDuration(reduceMotion ? 0 : Self.resize)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1))
        pill.frame = pillFrame
        pill.opacity = visible.isEmpty ? 0 : 1
        wordsHost.frame = pillFrame.insetBy(dx: Self.padding - 4, dy: 0)
        fade.frame = wordsHost.bounds
        fade.startPoint = CGPoint(x: rtl ? 1 : 0, y: 0.5)
        fade.endPoint = CGPoint(x: rtl ? 0 : 1, y: 0.5)
        wordsHost.mask = model.clipped ? fade : nil
        var x = 4 + min(innerWidth - textWidth, 0)
        let y = (Self.pillHeight - lineHeight) / 2 - 0.5
        for (index, word) in visible.enumerated() {
            let frame = L10n.directional(CGRect(x: x, y: y, width: widths[index] + 2, height: lineHeight), in: wordsHost.bounds.width, rtl: rtl)
            x += widths[index] + Self.spacing
            if let layer = layers[word.id] {
                layer.frame = frame
                layer.alignmentMode = rtl ? .right : .left
                layer.foregroundColor = textColor(committed: word.committed)
                continue
            }
            let layer = CATextLayer()
            layer.contentsScale = scale
            layer.font = Self.font
            layer.fontSize = Self.font.pointSize
            layer.string = word.text
            layer.alignmentMode = rtl ? .right : .left
            layer.truncationMode = .none
            layer.foregroundColor = textColor(committed: word.committed)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.frame = frame
            CATransaction.commit()
            wordsHost.addSublayer(layer)
            layers[word.id] = layer
            if fresh.contains(word.id) {
                appear(layer, delay: Double(fresh.filter { $0 < word.id }.count) * 0.035)
            }
        }
        CATransaction.commit()
    }

    private func appear(_ layer: CATextLayer, delay: CFTimeInterval) {
        let start = CACurrentMediaTime() + delay
        let fadeIn = CABasicAnimation(keyPath: "opacity")
        fadeIn.fromValue = 0
        fadeIn.toValue = 1
        fadeIn.duration = reduceMotion ? 0.16 : Self.wordIn
        fadeIn.beginTime = start
        fadeIn.fillMode = .backwards
        fadeIn.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fadeIn, forKey: "appear.opacity")
        guard !reduceMotion else { return }
        let rise = CABasicAnimation(keyPath: "transform.translation.y")
        rise.fromValue = -Self.rise
        rise.toValue = 0
        rise.duration = Self.wordIn
        rise.beginTime = start
        rise.fillMode = .backwards
        rise.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
        layer.add(rise, forKey: "appear.rise")
        if let blur = CIFilter(name: "CIGaussianBlur") {
            blur.name = "blur"
            blur.setValue(0, forKey: kCIInputRadiusKey)
            layer.filters = [blur]
            let unblur = CABasicAnimation(keyPath: "filters.blur.inputRadius")
            unblur.fromValue = Self.blur
            unblur.toValue = 0
            unblur.duration = Self.wordIn * 0.85
            unblur.beginTime = start
            unblur.fillMode = .backwards
            unblur.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(unblur, forKey: "appear.blur")
            DispatchQueue.main.asyncAfter(deadline: .now() + delay + Self.wordIn + 0.05) { [weak layer] in
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer?.filters = nil
                CATransaction.commit()
            }
        }
    }
}
