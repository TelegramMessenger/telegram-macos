import AppKit
import ColorPalette
import Localization
import TGUIKit

final class StoryCreationAdjustmentsView: View {
    enum Section: Int, CaseIterable {
        case adjustments, tint, blur, curves

        var title: String {
            switch self {
            case .adjustments: return strings().storyCreationAdjustmentsViewAdjust
            case .tint: return strings().storyCreationAdjustmentsViewTint
            case .blur: return strings().storyCreationAdjustmentsViewBlur
            case .curves: return strings().storyCreationAdjustmentsViewCurves
            }
        }
    }

    let curveEditor = StoryCreationCurveEditor(frame: .zero)
    private let scroll = NSScrollView()
    private let rows = View()
    private let histogram = StoryCreationHistogramView(frame: .zero)
    private var histograms: [[Int]] = []
    private let curveChannels = FilledGlassSegmentView(frame: .zero)
    private var channel: StoryCreationColorSettings.Channel = .all
    private let modes = FilledGlassSegmentView(frame: .zero)
    private let tintControls = StoryCreationTintControls(frame: .zero)
    private let blurControls = StoryCreationBlurControls(frame: .zero)
    private(set) var section: Section = .adjustments
    private let cancel = StoryComposerButton(strings().alertCancel, symbol: "xmark")
    private let done = StoryComposerButton(strings().navigationDone, symbol: "checkmark")
    private var controls: [StoryCreationColorSettings.Tool: (NSTextField, NSSlider, NSTextField)] = [:]
    private var adjustmentTools = StoryCreationColorSettings.Tool.allCases
    private var enhanceSign = 1.0

    var onCancel: (() -> Void)?
    var onDone: (() -> Void)?
    var onChange: ((StoryCreationColorSettings.Tool, Double) -> Void)?
    var onCurve: ((StoryCreationColorSettings.Channel, [Double]) -> Void)?
    var onTint: ((StoryCreationColorSettings.TintBand, StoryCreationColorSettings.Tint) -> Void)?
    var onBlur: ((StoryCreationColorSettings.Blur) -> Void)?
    var onLayout: (() -> Void)?
    private var settings = StoryCreationColorSettings()

    required init(frame: CGRect) {
        super.init(frame: frame)
        appearance = darkPalette.appearance
        backgroundColor = NSColor(white: 0.025, alpha: 0.94)
        layer?.cornerRadius = 16
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = rows
        modes.useDarkAppearance()
        modes.didSelect = { [weak self] index in
            if let section = Section(rawValue: index) {
                self?.select(section, animated: true)
            }
        }
        tintControls.onChange = { [weak self] band, tint in
            self?.settings.setTint(tint, for: band)
            self?.onTint?(band, tint)
        }
        blurControls.onChange = { [weak self] blur in self?.changeBlur(blur) }
        curveChannels.useDarkAppearance()
        let channels = StoryCreationColorSettings.Channel.allCases
        curveChannels.update(titles: channels.map(\.title), selectedIndex: 0, animated: false)
        curveChannels.didSelect = { [weak self] index in
            guard let self, channels.indices.contains(index) else { return }
            self.channel = channels[index]
            self.changeChannel()
        }
        curveEditor.onChange = { [weak self] points in
            guard let self else { return }
            let channel = self.channel
            self.settings.curves[channel.rawValue] = points
            self.onCurve?(channel, points)
        }
        cancel.set(handler: { [weak self] _ in self?.onCancel?() }, for: .Click)
        done.set(handler: { [weak self] _ in self?.onDone?() }, for: .Click)
        done.glassTintColor = .systemBlue
        for (index, tool) in StoryCreationColorSettings.Tool.allCases.enumerated() {
            let label = NSTextField(labelWithString: tool.title)
            label.font = .medium(11)
            let slider = NSSlider(value: 0, minValue: tool.minimum, maxValue: 1, target: self, action: #selector(changeValue(_:)))
            slider.tag = index
            slider.isContinuous = true
            slider.trackFillColor = .systemYellow
            slider.setAccessibilityLabel(tool.title)
            let value = NSTextField(labelWithString: "")
            value.font = .digits(10, weight: .medium)
            value.alignment = .right
            value.textColor = .systemYellow
            [label, slider, value].forEach { rows.addSubview($0) }
            controls[tool] = (label, slider, value)
        }
        for view in [scroll, tintControls, blurControls, curveChannels, histogram, modes, cancel, done] as [NSView] {
            addSubview(view)
        }
        select(.adjustments)
    }

    required convenience init?(coder: NSCoder) { return nil }

    func update(settings: StoryCreationColorSettings, enhance: CGFloat, isVideo: Bool) {
        self.settings = settings
        enhanceSign = enhance < 0 ? -1 : 1
        adjustmentTools = StoryCreationColorSettings.Tool.visible(isVideo: isVideo)
        for (tool, control) in controls {
            let value = tool == .enhance ? abs(Double(enhance)) : settings.value(tool)
            control.1.doubleValue = value
            control.2.stringValue = abs(value) < 0.005 ? "" : String(format: "%+.2f", value)
            let hidden = !adjustmentTools.contains(tool)
            control.0.isHidden = hidden
            control.1.isHidden = hidden
            control.2.isHidden = hidden
        }
        needsLayout = true
        tintControls.update(settings)
        blurControls.update(settings.blur ?? .init())
        changeChannel()
    }

    func changeBlur(_ blur: StoryCreationColorSettings.Blur) {
        settings.blur = blur
        blurControls.update(blur)
        onBlur?(blur)
    }

    func select(_ section: Section, animated: Bool = false) {
        self.section = section
        modes.update(titles: Section.allCases.map(\.title), selectedIndex: section.rawValue, animated: animated)
        scroll.isHidden = section != .adjustments
        tintControls.isHidden = section != .tint
        blurControls.isHidden = section != .blur
        curveChannels.isHidden = section != .curves
        histogram.isHidden = section != .curves
        curveEditor.isHidden = isHidden || section != .curves
        onLayout?()
    }

    private func changeChannel() {
        curveEditor.points = settings.curves[channel.rawValue] ?? StoryCreationColorSettings.identity
        curveEditor.lineColor = channel.color
        let index = StoryCreationColorSettings.Channel.allCases.firstIndex(of: channel) ?? 0
        histogram.bins = histograms.indices.contains(index) ? histograms[index] : []
        histogram.color = channel.color
    }

    func setHistogramImage(_ image: CGImage) {
        let side = 64
        var data = [UInt8](repeating: 0, count: side * side * 4)
        let didDraw = data.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard didDraw else { return }
        var bins = Array(repeating: Array(repeating: 0, count: 48), count: 4)
        for index in stride(from: 0, to: data.count, by: 4) {
            let red = Int(data[index])
            let green = Int(data[index + 1])
            let blue = Int(data[index + 2])
            bins[0][(red * 21 + green * 72 + blue * 7) * 48 / 25600] += 1
            bins[1][red * 48 / 256] += 1
            bins[2][green * 48 / 256] += 1
            bins[3][blue * 48 / 256] += 1
        }
        histograms = bins
        changeChannel()
    }

    @objc private func changeValue(_ slider: NSSlider) {
        let tool = StoryCreationColorSettings.Tool.allCases[slider.tag]
        let value = slider.doubleValue
        settings.values[tool.rawValue] = value
        controls[tool]?.2.stringValue = abs(value) < 0.005 ? "" : String(format: "%+.2f", value)
        onChange?(tool, tool == .enhance ? value * enhanceSign : value)
    }


    override func layout() {
        super.layout()
        let footerY = max(0, bounds.height - 48)
        scroll.frame = CGRect(x: 0, y: 3, width: bounds.width, height: max(1, footerY - 6))
        rows.frame = CGRect(x: 0, y: 0, width: scroll.contentSize.width, height: CGFloat(adjustmentTools.count) * 42 + 6)
        for (index, tool) in adjustmentTools.enumerated() {
            guard let controls = controls[tool] else { continue }
            let y = CGFloat(index) * 42 + 4
            let width = rows.frame.width
            controls.0.frame = CGRect(x: 14, y: y, width: max(1, width - 80), height: 14)
            controls.1.frame = CGRect(x: 13, y: y + 14, width: max(1, width - 26), height: 22)
            controls.2.frame = CGRect(x: width - 62, y: y, width: 48, height: 14)
        }
        tintControls.frame = CGRect(x: 0, y: 0, width: bounds.width, height: footerY)
        blurControls.frame = tintControls.frame
        let segmentHeight = FilledGlassSegmentView.height
        curveChannels.frame = CGRect(x: 12, y: 4, width: max(1, bounds.width - 24), height: segmentHeight)
        let histogramY = curveChannels.frame.maxY + 5
        histogram.frame = CGRect(x: 12, y: histogramY, width: max(1, bounds.width - 24), height: max(1, footerY - histogramY - 5))
        let footerCenter = footerY + 24
        cancel.frame = CGRect(x: 7, y: footerCenter - 18, width: 36, height: 36)
        done.frame = CGRect(x: bounds.maxX - 43, y: footerCenter - 18, width: 36, height: 36)
        let width = min(280, max(1, done.frame.minX - cancel.frame.maxX - 16))
        modes.frame = CGRect(x: bounds.midX - width / 2, y: footerCenter - segmentHeight / 2, width: width, height: segmentHeight)
    }
}

private final class StoryCreationTintControls: View {
    private typealias Tint = StoryCreationColorSettings.Tint
    private typealias Band = StoryCreationColorSettings.TintBand

    private let bands = FilledGlassSegmentView(frame: .zero)
    private let intensity = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil)
    private var swatches: [(button: NSButton, fill: CALayer)] = []
    private var settings = StoryCreationColorSettings()
    private var band: Band = .shadows
    var onChange: ((StoryCreationColorSettings.TintBand, StoryCreationColorSettings.Tint) -> Void)?

    required init(frame: CGRect) {
        super.init(frame: frame)
        bands.useDarkAppearance()
        bands.update(titles: Band.allCases.map(\.title), selectedIndex: band.rawValue, animated: false)
        bands.didSelect = { [weak self] index in self?.changeBand(index) }
        intensity.target = self
        intensity.action = #selector(changeIntensity)
        intensity.isContinuous = true
        intensity.setAccessibilityLabel(strings().storyCreationAdjustmentsViewTintIntensity)
        addSubview(bands)
        addSubview(intensity)
        let names = [strings().storyCreationAdjustmentsViewNone, strings().storyCreationAdjustmentsViewRed, strings().storyCreationAdjustmentsViewOrange, strings().storyCreationAdjustmentsViewYellow, strings().storyCreationAdjustmentsViewGreen, strings().storyCreationAdjustmentsViewCyan, strings().storyCreationAdjustmentsViewBlue, strings().storyCreationAdjustmentsViewPurple]
        for (index, name) in names.enumerated() {
            let swatch = NSButton(frame: .zero)
            swatch.title = ""
            swatch.isBordered = false
            swatch.imagePosition = .imageOnly
            swatch.wantsLayer = true
            swatch.tag = index
            swatch.target = self
            swatch.action = #selector(changeColor(_:))
            swatch.toolTip = name
            swatch.setAccessibilityLabel(name)
            let fill = CALayer()
            swatch.layer?.addSublayer(fill)
            addSubview(swatch)
            swatches.append((swatch, fill))
        }
    }

    required convenience init?(coder: NSCoder) { return nil }

    func update(_ settings: StoryCreationColorSettings) {
        self.settings = settings
        let tint = settings.tint(band)
        intensity.doubleValue = tint.intensity
        intensity.isEnabled = tint.color != nil
        intensity.trackFillColor = tint.color.map(Self.color) ?? .white
        for (swatch, rgb) in zip(swatches, band.palette) {
            let selected = rgb == tint.color
            let color = rgb.map(Self.color)
            swatch.fill.backgroundColor = (color ?? (selected ? .black : Self.color(0x1c1f22))).cgColor
            swatch.button.layer?.borderColor = (color ?? Self.color(0x808080)).cgColor
            swatch.button.layer?.borderWidth = selected ? 1 + 1 / max(1, window?.backingScaleFactor ?? 2) : 0
            swatch.button.setAccessibilityValue(selected ? 1 : 0)
        }
    }

    private static func color(_ rgb: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    private func changeBand(_ index: Int) {
        guard let band = Band(rawValue: index) else { return }
        self.band = band
        update(settings)
    }

    @objc private func changeColor(_ swatch: NSButton) {
        var tint = settings.tint(band)
        tint.color = band.palette[swatch.tag]
        apply(tint)
    }

    @objc private func changeIntensity() {
        var tint = settings.tint(band)
        tint.intensity = intensity.doubleValue
        apply(tint)
    }

    private func apply(_ tint: Tint) {
        settings.setTint(tint, for: band)
        update(settings)
        onChange?(band, tint)
    }

    override func layout() {
        super.layout()
        let inset: CGFloat = 16
        let bandWidth = min(216, max(1, bounds.width - inset * 2))
        let gap: CGFloat = 5
        let diameter = min(24, max(1, (bounds.width - inset * 2 - gap * CGFloat(swatches.count - 1)) / CGFloat(swatches.count)))
        let rowWidth = CGFloat(swatches.count) * diameter + CGFloat(swatches.count - 1) * gap
        let segmentHeight = FilledGlassSegmentView.height
        let sliderHeight: CGFloat = 26
        let freeHeight = max(0, bounds.height - segmentHeight - diameter - sliderHeight)
        let spacing = freeHeight / 4
        bands.frame = CGRect(x: bounds.midX - bandWidth / 2, y: spacing, width: bandWidth, height: segmentHeight)
        let swatchY = bands.frame.maxY + spacing
        for (index, swatch) in swatches.enumerated() {
            swatch.button.frame = CGRect(x: bounds.midX - rowWidth / 2 + CGFloat(index) * (diameter + gap), y: swatchY, width: diameter, height: diameter)
            swatch.button.layer?.cornerRadius = diameter / 2
            swatch.fill.frame = swatch.button.bounds.insetBy(dx: min(3, diameter / 4), dy: min(3, diameter / 4))
            swatch.fill.cornerRadius = swatch.fill.bounds.width / 2
        }
        intensity.frame = CGRect(x: inset, y: swatchY + diameter + spacing, width: max(1, bounds.width - inset * 2), height: sliderHeight)
    }
}

private final class StoryCreationBlurControls: View {
    private typealias Blur = StoryCreationColorSettings.Blur
    private let title = NSTextField(labelWithString: strings().storyCreationAdjustmentsViewBlur)
    private let intensity = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil)
    private var modes: [(mode: Blur.Mode, button: StoryComposerButton, label: NSTextField)] = []
    private var blur = StoryCreationColorSettings.Blur()
    var onChange: ((StoryCreationColorSettings.Blur) -> Void)?

    required init(frame: CGRect) {
        super.init(frame: frame)
        title.font = .themed(12, weight: .bold)
        title.textColor = .secondaryLabelColor
        title.alignment = .center
        addSubview(title)
        let artwork = [(Blur.Mode.off, "nosign", "BlurOff"), (.radial, "circle.dotted", "BlurRadial"), (.linear, "line.3.horizontal", "BlurLinear")]
        for (mode, symbol, icon) in artwork {
            let button = StoryComposerButton(mode.title, symbol: symbol, inToolbar: true)
            button.layer?.backgroundColor = NSColor.clear.cgColor
            button.layer?.borderWidth = 0
            button.setStoryIcon(icon)
            button.set(handler: { [weak self] _ in self?.selectMode(mode) }, for: .Click)
            let label = NSTextField(labelWithString: mode.title)
            label.alignment = .center
            label.font = .themed(12, weight: .bold)
            label.setAccessibilityElement(false)
            addSubview(button)
            addSubview(label)
            modes.append((mode, button, label))
        }
        intensity.target = self
        intensity.action = #selector(changeIntensity)
        intensity.isContinuous = true
        intensity.setAccessibilityLabel(strings().storyCreationAdjustmentsViewBlurIntensity)
        addSubview(intensity)
    }

    required convenience init?(coder: NSCoder) { return nil }

    func update(_ value: StoryCreationColorSettings.Blur) {
        blur = value
        intensity.doubleValue = Double(value.intensity)
        intensity.isEnabled = value.mode != .off
        intensity.trackFillColor = value.mode == .off ? .white : .systemYellow
        for (mode, button, label) in modes {
            let selected = mode == value.mode
            button.glyphTintColor = selected ? .systemYellow : .white
            button.setAccessibilityValue(selected ? 1 : 0)
            label.textColor = selected ? .systemYellow : .secondaryLabelColor
        }
    }

    private func selectMode(_ mode: Blur.Mode) {
        blur.mode = mode
        onChange?(blur)
    }

    @objc private func changeIntensity() {
        blur.intensity = intensity.doubleValue
        onChange?(blur)
    }

    override func layout() {
        super.layout()
        title.frame = CGRect(x: 0, y: 8, width: bounds.width, height: 16)
        let step = min(80, bounds.width / 3)
        for (index, pair) in modes.enumerated() {
            let x = bounds.midX + CGFloat(index - 1) * step
            pair.button.frame = CGRect(x: x - 23, y: 27, width: 46, height: 35)
            pair.label.frame = CGRect(x: x - step / 2, y: 63, width: step, height: 16)
        }
        intensity.frame = CGRect(x: 22, y: 87, width: max(1, bounds.width - 44), height: 25)
    }
}

private final class StoryCreationHistogramView: NSView {
    var bins: [Int] = [] { didSet { needsDisplay = true } }
    var color: NSColor = .white { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: CGRect) {
        guard let maximum = bins.max(), maximum > 0 else { return }
        let path = NSBezierPath()
        path.move(to: .zero)
        for (index, count) in bins.enumerated() {
            path.line(to: CGPoint(x: bounds.width * CGFloat(index) / CGFloat(bins.count - 1),
                                   y: bounds.height * CGFloat(count) / CGFloat(maximum)))
        }
        path.line(to: CGPoint(x: bounds.maxX, y: 0))
        path.close()
        color.withAlphaComponent(0.75).setFill()
        path.fill()
    }
}

final class StoryCreationCurveEditor: NSView {
    var points = StoryCreationColorSettings.identity { didSet { needsDisplay = true } }
    var lineColor: NSColor = .white { didSet { needsDisplay = true } }
    var onChange: (([Double]) -> Void)?
    private var selected = 0
    override var isFlipped: Bool { true }

    private var grid: CGRect { bounds.insetBy(dx: 7, dy: 8) }

    override func draw(_ dirtyRect: CGRect) {
        guard grid.height > 0, points.count == 5 else { return }
        let path = NSBezierPath()
        for index in 0...4 {
            let fraction = CGFloat(index) / 4
            let x = grid.minX + grid.width * fraction
            let y = grid.minY + grid.height * fraction
            path.move(to: CGPoint(x: x, y: grid.minY))
            path.line(to: CGPoint(x: x, y: grid.maxY))
            path.move(to: CGPoint(x: grid.minX, y: y))
            path.line(to: CGPoint(x: grid.maxX, y: y))
        }
        NSColor.white.withAlphaComponent(0.23).setStroke()
        path.lineWidth = 0.5
        path.stroke()
        let curve = NSBezierPath()
        let vertices = points.enumerated().map { index, value in
            CGPoint(x: grid.minX + grid.width * CGFloat(index) / 4, y: grid.maxY - grid.height * value)
        }
        curve.move(to: vertices[0])
        vertices.dropFirst().forEach(curve.line(to:))
        lineColor.setStroke()
        curve.lineWidth = 1.5
        curve.stroke()
        lineColor.setFill()
        for point in vertices {
            NSBezierPath(ovalIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)).fill()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        selected = min(4, max(0, Int(((point.x - grid.minX) / max(1, grid.width) * 4).rounded())))
        update(point)
    }

    override func mouseDragged(with event: NSEvent) {
        update(convert(event.locationInWindow, from: nil))
    }

    private func update(_ point: CGPoint) {
        guard points.indices.contains(selected) else { return }
        points[selected] = min(1, max(0, (grid.maxY - point.y) / max(1, grid.height)))
        onChange?(points)
    }
}
