import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

private let flightTint = NSColor(srgbRed: 0x30 / 255.0, green: 0xa1 / 255.0, blue: 0xf5 / 255.0, alpha: 1)
private let flightLightTint = NSColor(srgbRed: 0x5c / 255.0, green: 0xcc / 255.0, blue: 0xff / 255.0, alpha: 1)
private let flightDeepTint = NSColor(srgbRed: 0x21 / 255.0, green: 0x78 / 255.0, blue: 0xf7 / 255.0, alpha: 1)
private let flightSheenBands: [(width: CGFloat, peak: CGFloat, lineWidth: CGFloat)] = [(150.0, 0.07, 0.0), (60.0, 0.07, 0.0), (120.0, 0.22, 5.0), (90.0, 0.85, 1.2)]

private struct FlightStar {
    let angle: Double
    let speed: Double
    let size: Double
    let life: Double
    let delay: Double
    let phase: Double
    let tone: Int
}

private let flightStars: [FlightStar] = {
    var seed: UInt64 = 31 &* 0x9E37_79B9_7F4A_7C15 | 1
    func random(_ lower: Double, _ upper: Double) -> Double {
        seed ^= seed << 13
        seed ^= seed >> 7
        seed ^= seed << 17
        return lower + (upper - lower) * Double(seed % 1_000_000) / 1_000_000.0
    }
    return (0 ..< 34).map { i in
        return FlightStar(angle: i % 2 == 0 ? .pi + random(-0.75, 0.75) : random(0.0, 2.0 * .pi),
            speed: random(160.0, 760.0), size: random(2.6, 6.2), life: random(0.6, 1.15),
            delay: random(0.0, 0.09), phase: random(0.0, 2.0 * .pi), tone: Int(random(0.0, 2.99)))
    }
}()

private let flightStarImages: [CGImage] = (0 ..< 3).compactMap(flightStarImage)

private func flightStarImage(_ tone: Int) -> CGImage? {
    let color = [flightTint, flightLightTint, flightDeepTint][max(0, min(2, tone))]
    return generateImage(NSMakeSize(48.0, 48.0), contextGenerator: { size, context in
        context.clear(NSMakeRect(0, 0, size.width, size.height))
        let center = NSMakePoint(size.width * 0.5, size.height * 0.5)
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [color.withAlphaComponent(0.28).cgColor, color.withAlphaComponent(0.0).cgColor] as CFArray, locations: [0.0, 1.0]) {
            context.drawRadialGradient(gradient, startCenter: center, startRadius: 0.0, endCenter: center, endRadius: 24.0, options: [])
        }
        let path = CGMutablePath()
        path.move(to: NSMakePoint(center.x + 15.0, center.y))
        for i in 1 ... 4 {
            let angle = CGFloat(i) * .pi / 2.0
            path.addQuadCurve(to: NSMakePoint(center.x + cos(angle) * 15.0, center.y + sin(angle) * 15.0),
                control: NSMakePoint(center.x + cos(angle - .pi / 4.0) * 2.7, center.y + sin(angle - .pi / 4.0) * 2.7))
        }
        path.closeSubpath()
        context.addPath(path)
        context.setFillColor(color.cgColor)
        context.fillPath()
    }, scale: 2)
}

private struct FlightMotion {
    let reduced: Bool
    let elapsed: Double
    let finish: Double?
    let impact: Double
    let lift: CGFloat
    let dip: CGFloat
    let expansion: CGFloat
    let iconAlpha: CGFloat
    let iconScale: CGFloat
    let clockAlpha: CGFloat

    init(now: CFTimeInterval, start: CFTimeInterval, completion: CFTimeInterval?, landing: CFTimeInterval?, reduced: Bool) {
        let finish = completion.map { max(0.0, now - $0) }
        var lift = reduced ? CGFloat(0.0) : FlightMotion.spring(now - start)
        if let finish {
            lift *= 1.0 - FlightMotion.spring(finish, damping: 8.0, frequency: 13.0)
        }
        let impact = landing.map { now - $0 } ?? 0.0
        self.reduced = reduced
        self.elapsed = max(0.0, now - start)
        self.finish = finish
        self.impact = impact
        self.lift = lift
        self.dip = !reduced && impact > 0.0 && impact < 1.2 ? CGFloat(5.0 * sin(2.0 * .pi * 2.2 * impact) * exp(-impact / 0.2)) : 0.0
        self.expansion = reduced ? 0.0 : finish.map { CGFloat(pow(1.0 - min(1.0, $0 / 0.3), 3.0)) } ?? 1.0
        if reduced {
            self.iconAlpha = 1.0
        } else if let finish {
            self.iconAlpha = min(1.0, max(0.0, FlightMotion.spring(finish - 0.32, damping: 8.0, frequency: 17.0)))
        } else {
            self.iconAlpha = 0.0
        }
        self.iconScale = reduced ? 1.0 : finish.map { 0.2 + 0.8 * FlightMotion.spring($0 - 0.32, damping: 8.0, frequency: 17.0) } ?? 0.2
        self.clockAlpha = finish.map { 0.5 + 0.5 * CGFloat(cos(.pi * min(1.0, $0 / (reduced ? 0.15 : 0.35)))) } ?? 1.0
    }

    static func spring(_ time: Double, damping: Double = 7.0, frequency: Double = 14.0) -> CGFloat {
        guard time > 0.0 else {
            return 0.0
        }
        return CGFloat(1.0 - exp(-damping * time) * (cos(frequency * time) + damping / frequency * sin(frequency * time)))
    }

    var scale: CGFloat { 1.0 + 0.035 * self.lift - 0.004 * self.dip }
    var translationY: CGFloat { -2.0 * self.lift + self.dip }
    var surfaceOpacity: Float { Float(max(0.0, min(1.0, self.lift))) }
    var showsSheen: Bool { !self.reduced && self.finish == nil }
    var clockTime: Double { self.reduced ? 0.0 : self.elapsed }
    var starTime: Double? { self.reduced ? nil : self.finish }
    var diamondAlpha: CGFloat { self.reduced ? 0.0 : self.finish.map { CGFloat(max(0.0, min(1.0, 1.0 - ($0 - 0.35) / 0.1))) } ?? 1.0 }

    func slot(normal: CGPoint, pending: CGPoint) -> CGPoint {
        var slot = CGPoint(x: normal.x + (pending.x - normal.x) * self.expansion, y: normal.y + (pending.y - normal.y) * self.expansion)
        if let finish = self.finish, finish < 0.34 {
            slot.y -= CGFloat(sin(.pi * finish / 0.34)) * 11.0
        }
        return slot
    }

    func diamondWidth(iconWidth: CGFloat) -> CGFloat {
        var width: CGFloat = 34.0
        if let finish = self.finish {
            let pop = CGFloat(sin(.pi * min(1.0, finish / 0.26))) * 0.3
            let shrink = CGFloat(max(0.0, min(1.0, (finish - 0.18) / 0.16)))
            width = 34.0 * (1.0 + pop) * (1.0 - shrink) + iconWidth * shrink
        } else if self.impact > 0.0 && self.impact < 0.36 {
            width *= 1.0 + 0.26 * CGFloat(sin(.pi * self.impact / 0.36) * (1.0 - 0.3 * self.impact / 0.36))
        }
        return width
    }
}

private func flightSheen(elapsed: Double, size: CGSize, opacity: Float) -> (opacity: Float, bands: [(start: CGPoint, end: CGPoint)]?) {
    let u = (elapsed + 0.2).truncatingRemainder(dividingBy: 2.5) / 1.5
    let sheenOpacity = u <= 1.0 ? opacity * Float(sin(.pi * u)) : 0.0
    guard u <= 1.0, size.width > 0.0, size.height > 0.0 else {
        return (sheenOpacity, nil)
    }
    let x = (-0.25 + 1.5 * (0.5 - 0.5 * cos(.pi * u))) * size.width
    return (sheenOpacity, flightSheenBands.map { band in
        return (CGPoint(x: (x - band.width) / size.width, y: 0.0), CGPoint(x: (x + band.width) / size.width, y: band.width * 0.55 / size.height))
    })
}

private func flightStarFrame(_ star: FlightStar, time: Double, origin: CGPoint) -> (position: CGPoint, opacity: Float, transform: CGAffineTransform)? {
    let age = time - star.delay
    guard age > 0.0 && age < star.life else {
        return nil
    }
    let u = age / star.life
    let distance = star.speed * (1.0 - exp(-2.6 * age)) / 2.6
    let scale = (0.55 + 0.45 * (1.0 - u)) * (0.72 + 0.28 * sin(age * 19.0 + star.phase))
    return (
        CGPoint(x: origin.x + cos(star.angle) * distance, y: origin.y + sin(star.angle) * distance * 0.45),
        Float(min(1.0, u / 0.12) * (1.0 - u * u)),
        CGAffineTransform(rotationAngle: star.phase + age * 2.4).scaledBy(x: scale, y: scale)
    )
}

private func flightCenteredTransform(_ transform: CATransform3D, layer: CALayer) -> CATransform3D {
    let dx = layer.bounds.width * (0.5 - layer.anchorPoint.x)
    let dy = layer.bounds.height * (0.5 - layer.anchorPoint.y)
    return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-dx, -dy, 0), transform), CATransform3DMakeTranslation(dx, dy, 0))
}

private func flightAmountTransform(expansion: CGFloat, width: CGFloat, verticalOffset: CGFloat) -> (scale: CGFloat, translation: CGPoint) {
    let scale = 1.0 + 0.33 * expansion
    return (scale, CGPoint(x: -23.0 * expansion - (scale - 1.0) * width * 0.5, y: verticalOffset * expansion))
}

private final class FlightFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class FlightRowView: NSView {
    override var isFlipped: Bool { true }
    let containerView = FlightFlippedView()
    let borderView = CALayer()
    let avatarView = FlightFlippedView()
    let titleView = TextView()
    let subtitleView = TextView()
    let dateView = TextView()
    let amountView = TextView()
    let amountIconView = FlightFlippedView()
    let statusLayout: TextViewLayout
    var pendingClockView: NSView?
    var pendingStatusView: TextView?
    let clockMinuteLayer = CALayer()
    let clockHourLayer = CALayer()
    let card: NSColor
    let maskLayer = CAShapeLayer()

    init(env: LabEnv, metrics: WalletFlightScene.Metrics) {
        let p = env.palette
        card = p.background
        statusLayout = WalletFlightScene.layout("Sending…", p.grayText, WalletFlightScene.textFont)
        super.init(frame: NSRect(x: 0, y: 0, width: WalletFlightScene.canvasWidth, height: metrics.height))
        wantsLayer = true
        layer?.masksToBounds = true
        containerView.frame = NSRect(x: WalletFlightScene.inset, y: 0, width: metrics.width, height: metrics.height)
        containerView.wantsLayer = true
        containerView.layer?.backgroundColor = card.cgColor
        maskLayer.path = CGPath(rect: containerView.bounds, transform: nil)
        containerView.layer?.mask = maskLayer
        addSubview(containerView)
        borderView.anchorPoint = .zero
        borderView.backgroundColor = p.border.cgColor
        borderView.frame = metrics.border
        containerView.layer?.insertSublayer(borderView, at: 0)
        avatarView.wantsLayer = true
        avatarView.frame = metrics.avatar
        avatarView.layer?.contents = env.images.image("lab.circle.accent")
        avatarView.layer?.contentsGravity = .resize
        amountIconView.wantsLayer = true
        amountIconView.frame = metrics.icon
        amountIconView.layer?.contents = env.images.image("lab.check.accent")
        amountIconView.layer?.contentsGravity = .resize
        for (view, text, color, font) in [(titleView, WalletFlightScene.title, p.text, WalletFlightScene.titleFont), (subtitleView, WalletFlightScene.subtitle, p.grayText, WalletFlightScene.textFont), (dateView, WalletFlightScene.date, p.grayText, WalletFlightScene.textFont), (amountView, WalletFlightScene.amount, p.text, WalletFlightScene.amountFont)] {
            view.isSelectable = false
            view.userInteractionEnabled = false
            view.update(WalletFlightScene.layout(text, color, font))
        }
        titleView.setFrameOrigin(metrics.title)
        subtitleView.setFrameOrigin(metrics.subtitle)
        dateView.setFrameOrigin(metrics.date)
        amountView.setFrameOrigin(metrics.amount)
        for view in [avatarView, titleView, subtitleView, dateView, amountView, amountIconView] as [NSView] {
            containerView.addSubview(view)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func applyTransferPresentation(expansion: CGFloat, iconAlpha: CGFloat, iconScale: CGFloat, clockAlpha: CGFloat, time: Double) {
        if let layer = amountView.layer {
            let transform = flightAmountTransform(expansion: expansion, width: amountView.frame.width, verticalOffset: containerView.bounds.midY - amountView.frame.midY)
            layer.transform = flightCenteredTransform(CATransform3DConcat(CATransform3DMakeScale(transform.scale, transform.scale, 1.0), CATransform3DMakeTranslation(transform.translation.x, transform.translation.y, 0.0)), layer: layer)
        }
        amountIconView.alphaValue = iconAlpha
        if let layer = amountIconView.layer {
            let scale = max(0.001, iconScale)
            layer.transform = flightCenteredTransform(CATransform3DMakeScale(scale, scale, 1.0), layer: layer)
        }
        if clockAlpha > 0.0 && pendingClockView == nil {
            let clock = FlightFlippedView(frame: NSMakeRect(0, 0, 17, 17))
            clock.wantsLayer = true
            clock.layer?.cornerRadius = 8.5
            let ring = CAShapeLayer()
            ring.path = CGPath(ellipseIn: NSMakeRect(2.9, 2.9, 11.2, 11.2), transform: nil)
            ring.fillColor = nil
            ring.strokeColor = flightTint.cgColor
            ring.lineWidth = 1.3
            clock.layer?.addSublayer(ring)
            for (hand, length) in [(clockMinuteLayer, 5.6 * 0.62), (clockHourLayer, 5.6 * 0.42)] {
                hand.backgroundColor = flightTint.cgColor
                hand.bounds = NSMakeRect(0, 0, length + 1.3, 1.3)
                hand.anchorPoint = NSMakePoint(0.65 / (length + 1.3), 0.5)
                hand.position = NSMakePoint(8.5, 8.5)
                hand.cornerRadius = 0.65
                clock.layer?.addSublayer(hand)
            }
            containerView.addSubview(clock)
            pendingClockView = clock
            let status = TextView()
            status.userInteractionEnabled = false
            status.isSelectable = false
            status.update(statusLayout)
            containerView.addSubview(status)
            pendingStatusView = status
        }
        pendingStatusView?.setFrameOrigin(dateView.frame.origin)
        pendingStatusView?.alphaValue = clockAlpha
        dateView.alphaValue = 1.0 - clockAlpha
        if let clock = pendingClockView {
            let avatarFrame = avatarView.frame
            clock.layer?.backgroundColor = card.cgColor
            clock.setFrameOrigin(NSMakePoint(avatarFrame.maxX - 5.5 - clock.frame.width / 2.0, avatarFrame.maxY - 5.5 - clock.frame.height / 2.0))
            clock.alphaValue = clockAlpha
        }
        let hands = (minute: CGFloat(time * 4.2), hour: CGFloat(time * 4.2 / 12.0 - .pi / 2.0))
        clockMinuteLayer.setAffineTransform(CGAffineTransform(rotationAngle: hands.minute))
        clockHourLayer.setAffineTransform(CGAffineTransform(rotationAngle: hands.hour))
    }
}

private final class FlightLegacyAnimation {
    var isPending = true
    private(set) var start: CFTimeInterval
    var completion: CFTimeInterval?
    var landing: CFTimeInterval?
    let reduced: Bool
    private weak var row: FlightRowView?
    private let underlay = CALayer()
    private let underlayMask = CAShapeLayer()
    private let surface = CALayer()
    private let sheen = CALayer()
    private let particles = CALayer()
    private var bands: [CAGradientLayer] = []
    private var starLayers: [CALayer] = []
    private var savedMask: CALayer?
    private let diamond = FlightFlippedView(frame: NSMakeRect(0, 0, 34, 34))
    private let starImages: [CGImage]
    private var link: SharedDisplayLinkDriver.Link?

    init(row: FlightRowView, start: CFTimeInterval, landing: CFTimeInterval?, reduced: Bool, diamondImage: CGImage?) {
        self.start = start
        self.landing = landing
        self.reduced = reduced
        self.starImages = flightStarImages
        underlay.mask = underlayMask
        surface.cornerRadius = 22.0
        surface.shadowColor = NSColor.black.cgColor
        surface.shadowRadius = 14.0
        surface.shadowOffset = CGSize(width: 0.0, height: 6.0)
        particles.masksToBounds = true
        particles.cornerRadius = 22.0
        for (index, specification) in flightSheenBands.enumerated() {
            let band = CAGradientLayer()
            let color = index % 2 == 0 ? flightLightTint : flightTint
            let peak = specification.peak
            band.colors = [0.0, peak * 0.35, peak, peak * 0.35, 0.0].map { color.withAlphaComponent($0).cgColor }
            band.locations = [0.0, 0.3, 0.5, 0.7, 1.0]
            let mask = CAShapeLayer()
            mask.lineWidth = specification.lineWidth
            mask.fillColor = specification.lineWidth == 0.0 ? NSColor.black.cgColor : nil
            mask.strokeColor = specification.lineWidth == 0.0 ? nil : NSColor.black.cgColor
            band.mask = mask
            sheen.addSublayer(band)
            bands.append(band)
        }
        diamond.wantsLayer = true
        diamond.layer?.contents = diamondImage
        diamond.layer?.contentsGravity = .resize
        attach(row)
    }

    deinit {
        link?.invalidate()
    }

    private func attach(_ row: FlightRowView) {
        self.row = row
        guard let container = row.containerView.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.backgroundColor = NSColor.clear.cgColor
        row.layer?.masksToBounds = false
        savedMask = container.mask
        container.mask = nil
        container.masksToBounds = false
        container.insertSublayer(underlay, at: 0)
        container.insertSublayer(surface, above: underlay)
        container.addSublayer(sheen)
        container.addSublayer(particles)
        if !reduced {
            row.containerView.addSubview(diamond)
            diamond.isHidden = landing != nil
        }
        CATransaction.commit()
    }

    func run() {
        link = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] _ in
            self?.update(at: CACurrentMediaTime())
        })
        update(at: CACurrentMediaTime())
    }

    func update(at now: CFTimeInterval) {
        guard let row else { return }
        if !isPending && completion == nil {
            completion = now
        }
        let flying = landing.map { now < $0 } ?? false
        let motion = FlightMotion(now: now, start: start, completion: completion, landing: flying ? nil : landing, reduced: reduced)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let container = row.containerView
        let lift = CATransform3DScale(CATransform3DMakeTranslation(0.0, motion.translationY, 0.0), motion.scale, motion.scale, 1.0)
        underlay.bounds = container.bounds
        underlay.position = NSMakePoint(container.bounds.midX, container.bounds.midY)
        underlay.transform = CATransform3DInvert(lift)
        underlay.backgroundColor = row.card.cgColor
        underlayMask.frame = underlay.bounds
        underlayMask.path = (savedMask as? CAShapeLayer)?.path
        if let layer = container.layer {
            layer.sublayerTransform = flightCenteredTransform(lift, layer: layer)
        }
        row.layer?.zPosition = 1.0
        surface.frame = container.bounds
        surface.shadowPath = CGPath(roundedRect: container.bounds, cornerWidth: 22.0, cornerHeight: 22.0, transform: nil)
        surface.backgroundColor = row.card.cgColor
        surface.opacity = motion.surfaceOpacity
        surface.shadowOpacity = 0.13
        updateSheen(bounds: container.bounds, elapsed: motion.elapsed, opacity: motion.showsSheen ? 1.0 : 0.0)
        row.borderView.opacity = Float(1.0 - motion.clockAlpha)
        row.applyTransferPresentation(expansion: motion.expansion, iconAlpha: motion.iconAlpha, iconScale: motion.iconScale, clockAlpha: motion.clockAlpha, time: motion.clockTime)
        let icon = row.amountIconView.frame
        let pending = NSMakePoint(container.bounds.width - WalletFlightScene.rightInset - 18.5, container.bounds.height * 0.5)
        let slot = motion.slot(normal: NSMakePoint(icon.midX, icon.midY), pending: pending)
        if !reduced {
            diamond.isHidden = flying
            diamond.setFrameOrigin(NSMakePoint(slot.x - diamond.frame.width / 2.0, slot.y - diamond.frame.height / 2.0))
            diamond.alphaValue = motion.diamondAlpha
            if let layer = diamond.layer {
                let scale = motion.diamondWidth(iconWidth: icon.width) / 34.0
                layer.transform = flightCenteredTransform(CATransform3DMakeScale(scale, scale, 1.0), layer: layer)
            }
        }
        updateStars(bounds: container.bounds, time: motion.starTime, origin: pending)
        CATransaction.commit()
    }

    private func updateStars(bounds: CGRect, time: Double?, origin: CGPoint) {
        guard let time, time < 1.25 else {
            particles.isHidden = true
            return
        }
        particles.isHidden = false
        particles.frame = bounds
        if starLayers.isEmpty {
            for star in flightStars {
                let layer = CALayer()
                layer.contents = starImages.indices.contains(star.tone) ? starImages[star.tone] : nil
                layer.bounds = CGRect(x: 0.0, y: 0.0, width: star.size * 4.8, height: star.size * 4.8)
                particles.addSublayer(layer)
                starLayers.append(layer)
            }
        }
        for (star, layer) in zip(flightStars, starLayers) {
            guard let frame = flightStarFrame(star, time: time, origin: origin) else {
                layer.opacity = 0.0
                continue
            }
            layer.position = frame.position
            layer.opacity = frame.opacity
            layer.setAffineTransform(frame.transform)
        }
    }

    private func updateSheen(bounds: CGRect, elapsed: Double, opacity: Float) {
        if sheen.frame != bounds {
            sheen.frame = bounds
            let path = CGPath(roundedRect: bounds, cornerWidth: 22.0, cornerHeight: 22.0, transform: nil)
            for band in bands {
                band.frame = bounds
                (band.mask as? CAShapeLayer)?.path = path
            }
        }
        let state = flightSheen(elapsed: elapsed, size: bounds.size, opacity: opacity)
        sheen.opacity = state.opacity
        guard let points = state.bands else { return }
        for (band, point) in zip(bands, points) {
            band.startPoint = point.start
            band.endPoint = point.end
        }
    }
}

private final class FlightLegacyHost: NSView {
    override var isFlipped: Bool { true }
    let row: FlightRowView
    let env: LabEnv
    var animation: FlightLegacyAnimation?
    var anchor: CFTimeInterval = 0

    init(env: LabEnv) {
        self.env = env
        let m = WalletFlightScene.metrics
        row = FlightRowView(env: env, metrics: m)
        super.init(frame: NSRect(origin: .zero, size: WalletFlightScene.size))
        wantsLayer = true
        layer?.backgroundColor = env.palette.listBackground.cgColor
        let top = WalletFlightScene.inset
        for (y, text) in [(top, "Bob"), (top + WalletFlightScene.neighbour + m.height, "Carol")] {
            let neighbour = FlightFlippedView(frame: NSRect(x: WalletFlightScene.inset, y: y, width: m.width, height: WalletFlightScene.neighbour))
            neighbour.wantsLayer = true
            neighbour.layer?.backgroundColor = env.palette.background.cgColor
            let label = TextView()
            label.isSelectable = false
            label.userInteractionEnabled = false
            label.update(WalletFlightScene.layout(text, env.palette.text, WalletFlightScene.titleFont))
            label.setFrameOrigin(NSPoint(x: WalletFlightScene.leftInset, y: m.neighbourTitleY))
            neighbour.addSubview(label)
            addSubview(neighbour)
        }
        row.setFrameOrigin(NSPoint(x: 0, y: top + WalletFlightScene.neighbour))
        addSubview(row, positioned: .below, relativeTo: subviews.last)
    }

    required init?(coder: NSCoder) { fatalError() }

    func begin(start: CFTimeInterval, landing: CFTimeInterval? = nil, reduced: Bool = false) {
        animation = FlightLegacyAnimation(row: row, start: start, landing: landing, reduced: reduced, diamondImage: env.images.image("lab.check.accent"))
    }
}

enum WalletFlightScene: LabScene {
    static let name = "walletflight"
    static let summary = "WalletUI WalletPendingTransferAnimation on a transaction row (a copy stepped at exact times) vs the Loom row's keyframes, zIndex and since (E-178)"

    static let inset: CGFloat = 16
    static let leftInset: CGFloat = 14
    static let rightInset: CGFloat = 14
    static let neighbour: CGFloat = 44
    static let title = "Alice"
    static let subtitle = "UQBn…c9dA"
    static let date = "12:30"
    static let amount = "−1.5"
    static let titleFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    static let textFont = NSFont.systemFont(ofSize: 13, weight: .regular)
    static let amountFont = NSFont.systemFont(ofSize: 15, weight: .semibold)

    static func layout(_ text: String, _ color: NSColor, _ font: NSFont) -> TextViewLayout {
        let layout = TextViewLayout(NSAttributedString.initialize(string: text, color: color, font: font), maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        return layout
    }

    struct Metrics {
        var width: CGFloat
        var height: CGFloat
        var avatar: NSRect
        var title: NSPoint
        var subtitle: NSPoint
        var date: NSPoint
        var amount: NSPoint
        var amountSize: NSSize
        var icon: NSRect
        var border: NSRect
        var neighbourTitleY: CGFloat
    }

    static let metrics: Metrics = {
        let scale = System.backingScale
        func floorPx(_ v: CGFloat) -> CGFloat { floor(v * scale) / scale }
        let width = canvasWidth - inset * 2
        let t = layout(title, .black, titleFont).layoutSize, s = layout(subtitle, .black, textFont).layoutSize, d = layout(date, .black, textFont).layoutSize, a = layout(amount, .black, amountFont).layoutSize
        let height = 7 + t.height + 2 + s.height + 3 + d.height + 7
        let textX = leftInset + 40 + 10
        let avatar = NSRect(x: leftInset, y: floorPx((height - 40) / 2), width: 40, height: 40)
        let iconX = width - rightInset - 18
        let amountX = iconX - 3 - a.width
        let amountY = 7 + floorPx((t.height - a.height) / 2)
        let icon = NSRect(x: iconX, y: amountY + floorPx((a.height - 18) / 2) - 2, width: 18, height: 18)
        let border = NSRect(x: leftInset + 50, y: height - System.pixel, width: width - leftInset - rightInset - 50, height: System.pixel)
        return Metrics(width: width, height: height, avatar: avatar, title: NSPoint(x: textX, y: 7), subtitle: NSPoint(x: textX, y: 7 + t.height + 2), date: NSPoint(x: textX, y: 7 + t.height + 2 + s.height + 3), amount: NSPoint(x: amountX, y: amountY), amountSize: a, icon: icon, border: border, neighbourTitleY: floorPx((neighbour - t.height) / 2))
    }()

    static let canvasWidth: CGFloat = 400
    static var size: NSSize { NSSize(width: canvasWidth, height: inset * 2 + neighbour * 2 + metrics.height) }

    static func n(_ v: Double) -> String {
        let s = String(format: "%.6f", v)
        var t = s
        while t.hasSuffix("0") { t.removeLast() }
        if t.hasSuffix(".") { t.removeLast() }
        return t == "-0" ? "0" : t
    }

    static func list(_ values: [Double]) -> String { "[" + values.map(n).joined(separator: ", ") + "]" }

    static let starTable: String = {
        "[" + flightStars.map { s in "[\"a\": \(n(s.angle)), \"v\": \(n(s.speed)), \"s\": \(n(s.size)), \"l\": \(n(s.life)), \"d\": \(n(s.delay)), \"p\": \(n(s.phase)), \"t\": \(s.tone)]" }.joined(separator: ", ") + "]"
    }()

    static func loomSource() -> String {
        let m = metrics
        let W = Double(m.width), H = Double(m.height)
        let pendingX = W - Double(rightInset) - 18.5, pendingY = H * 0.5
        let iconMid = (x: Double(m.icon.midX), y: Double(m.icon.midY))
        let vOff = H / 2 - Double(m.amount.y + m.amountSize.height / 2)
        let diamondLeft = (pendingX - 17).rounded(.down), diamondTop = (pendingY - 17).rounded(.down)
        let diamondDX = pendingX - (diamondLeft + 17), diamondDY = pendingY - (diamondTop + 17)
        let clockX = Double(m.avatar.maxX) - 5.5 - 8.5, clockY = Double(m.avatar.maxY) - 5.5 - 8.5
        func bandRect(_ bw: Double) -> (left: Double, width: Double, start: String, end: String) {
            let left = -(1.25 * W).rounded(.up) - 2
            let width = -2 * left
            let d = (x: 2 * bw / W, y: bw * 0.55 / H)
            let dd = (x: width / W * d.x, y: d.y)
            let mu = (d.x * d.x + d.y * d.y) / (dd.x * dd.x + dd.y * dd.y)
            let sx = (-bw - left) / width
            let start = "[\(n(sx)), 0]"
            let end = "[\(n(sx + mu * dd.x)), \(n(mu * dd.y))]"
            return (left, width, start, end)
        }
        var bands = ""
        for (index, b) in flightSheenBands.enumerated() {
            let r = bandRect(Double(b.width))
            let hex = index % 2 == 0 ? "#5cccff" : "#30a1f5"
            let p = Double(b.peak)
            let colors = "[\"\(hex)@0\", \"\(hex)@\(n(p * 0.35))\", \"\(hex)@\(n(p))\", \"\(hex)@\(n(p * 0.35))\", \"\(hex)@0\"]"
            let rect = "Rect().frame(width: \(n(r.width)), height: \(n(H))).gradient(colors: \(colors), stops: [0, 0.3, 0.5, 0.7, 1], start: \(r.start), end: \(r.end)).margin(leading: \(n(r.left))).keyframes(x: lifted ? sheenX : nil, times: sheenTimes, duration: 2.5, repeat: true, since: since, delay: flight ? 0.1 : 0)"
            if b.lineWidth == 0 {
                bands += "ZStack(alignment: .topLeading) { \(rect) }.frame(width: \(n(W)), height: \(n(H))).cornerRadius(22).clip()\n"
            } else {
                bands += "ZStack(alignment: .topLeading) { \(rect) }.frame(width: \(n(W)), height: \(n(H))).clip().mask { Svg(\"<svg viewBox='0 0 \(n(W)) \(n(H))' width='\(n(W))' height='\(n(H))'><rect x='0' y='0' width='\(n(W))' height='\(n(H))' rx='22' fill='none' stroke='black' stroke-width='\(n(Double(b.lineWidth)))'/></svg>\").frame(width: \(n(W)), height: \(n(H))) }\n"
            }
        }
        var sheenTimes: [Double] = [], sheenX: [Double] = [], sheenO: [Double] = []
        func sheenAt(_ tau: Double) -> (x: Double, o: Double) {
            let u = (tau + 0.2).truncatingRemainder(dividingBy: 2.5) / 1.5
            guard u <= 1 else { return (-0.25 * W, 0) }
            return ((-0.25 + 1.5 * (0.5 - 0.5 * cos(.pi * u))) * W, sin(.pi * u))
        }
        for i in 0 ..< 52 { sheenTimes.append(1.3 * Double(i) / 51) }
        for i in 0 ..< 10 { sheenTimes.append(2.3 + 0.2 * Double(i) / 9) }
        for tau in sheenTimes {
            let s = tau >= 2.3 && tau < 2.5 ? (x: (-0.25 + 1.5 * (0.5 - 0.5 * cos(.pi * (tau - 2.3) / 1.5))) * W, o: sin(.pi * (tau - 2.3) / 1.5)) : (tau == 2.5 ? sheenAt(0) : sheenAt(tau))
            sheenX.append(s.x)
            sheenO.append(s.o)
        }
        let liftMods = ".frame(width: \(n(W)), height: \(n(H))).scale(lifted ? 1.035 : 1).offset(y: lifted ? -2 : 0).keyframes(scaleX: moving ? (pending ? (flight ? flightS : liftInS) : outS) : nil, scaleY: moving ? (pending ? (flight ? flightS : liftInS) : outS) : nil, y: moving ? (pending ? (flight ? flightY : liftInY) : outY) : nil, times: liftTimes, duration: pending ? (flight ? 1.4 : 1) : 1, since: pending ? since : doneAt)"
        let clockFade = "times: clockTimes, duration: reduced ? 0.15 : 0.35, since: doneAt"
        return """
        state phase = "idle"
        state since = 0
        state doneAt = 0
        state reduced = false
        state flight = false

        func ex(x) = pow(2.718281828459045, x)
        func spring(t, d, w) = t <= 0 ? 0 : 1 - ex(0 - d * t) * (cos(w * t) + d / w * sin(w * t))
        func clamp01(x) = max(0, min(1, x))
        func steps(n, dur) = map(range(n), i => i * dur / (n - 1))
        func unit(n) = map(range(n), i => i / (n - 1))
        func dip(i) = i > 0 && i < 1.2 ? 5 * sin(2 * 3.141592653589793 * 2.2 * i) * ex(0 - i / 0.2) : 0
        func liftIn(t, fl) = spring(fl ? t - 0.1 : t, 7, 14)
        func dipAt(t, fl) = fl ? dip(t - 0.5) : 0
        func liftOut(f) = 1 - spring(f, 8, 13)
        func expansion(f) = pow(1 - min(1, f / 0.3), 3)
        func pop(f) = spring(f - 0.32, 8, 17)
        func clockOut(f, r) = 0.5 + 0.5 * cos(3.141592653589793 * min(1, f / (r ? 0.15 : 0.35)))
        func hop(f) = f < 0.34 ? sin(3.141592653589793 * f / 0.34) * 11 : 0
        func shrink(f) = clamp01((f - 0.18) / 0.16)
        func diamondWidth(f) = 34 * (1 + sin(3.141592653589793 * min(1, f / 0.26)) * 0.3) * (1 - shrink(f)) + 18 * shrink(f)
        func impactWidth(t) = t > 0.5 && t < 0.86 ? 34 * (1 + 0.26 * sin(3.141592653589793 * (t - 0.5) / 0.36) * (1 - 0.3 * (t - 0.5) / 0.36)) : 34
        func starTable() = \(starTable)
        func starU(i) = pow(i / 23, 1.5)
        func starAge(s, i) = starU(i) * s.l
        func starDist(s, a) = s.v * (1 - ex(0 - 2.6 * a)) / 2.6
        func starBox(s) = round(s.s * 4.8)
        func starLeft(s) = floor(\(n(pendingX)) - starBox(s) / 2)
        func starTop(s) = floor(\(n(pendingY)) - starBox(s) / 2)
        func starScale(s, a) = (0.55 + 0.45 * (1 - a / s.l)) * (0.72 + 0.28 * sin(a * 19 + s.p)) * s.s * 4.8 / starBox(s)
        func starPX(s, a) = cos(s.a) * starDist(s, a) + \(n(pendingX)) - starLeft(s) - starBox(s) / 2
        func starPY(s, a) = sin(s.a) * starDist(s, a) * 0.45 + \(n(pendingY)) - starTop(s) - starBox(s) / 2
        func starOpacity(s, a) = min(1, a / s.l / 0.12) * (1 - (a / s.l) * (a / s.l))

        let liftTimes = unit(64)
        let liftInS = map(steps(64, 1), t => 1 + 0.035 * liftIn(t, false))
        let liftInY = map(steps(64, 1), t => -2 * liftIn(t, false))
        let liftInO = map(steps(64, 1), t => clamp01(liftIn(t, false)))
        let flightS = map(steps(64, 1.4), t => 1 + 0.035 * liftIn(t, true) - 0.004 * dipAt(t, true))
        let flightY = map(steps(64, 1.4), t => -2 * liftIn(t, true) + dipAt(t, true))
        let flightO = map(steps(64, 1.4), t => clamp01(liftIn(t, true)))
        let outS = map(steps(64, 1), f => 1 + 0.035 * liftOut(f))
        let outY = map(steps(64, 1), f => -2 * liftOut(f))
        let outO = map(steps(64, 1), f => clamp01(liftOut(f)))
        let expTimes = unit(32)
        let amountS = map(steps(32, 0.3), f => 1 + 0.33 * expansion(f))
        let amountX = map(steps(32, 0.3), f => -23 * expansion(f))
        let amountY = map(steps(32, 0.3), f => \(n(vOff)) * expansion(f))
        let popTimes = unit(64)
        let iconO = map(steps(64, 1.3), f => clamp01(pop(f)))
        let iconS = map(steps(64, 1.3), f => max(0.001, 0.2 + 0.8 * pop(f)))
        let clockTimes = unit(24)
        let clockIn = map(steps(24, 0.35), f => clockOut(f, false))
        let clockInR = map(steps(24, 0.15), f => clockOut(f, true))
        let dateIn = map(steps(24, 0.35), f => 1 - clockOut(f, false))
        let dateInR = map(steps(24, 0.15), f => 1 - clockOut(f, true))
        let diamondTimes = unit(32)
        let diamondO = map(steps(32, 0.45), f => clamp01(1 - (f - 0.35) / 0.1))
        let diamondS = map(steps(32, 0.45), f => diamondWidth(f) / 34)
        let diamondX = map(steps(32, 0.45), f => \(n(iconMid.x - pendingX)) * (1 - expansion(f)))
        let diamondY = map(steps(32, 0.45), f => \(n(iconMid.y - pendingY)) * (1 - expansion(f)) - hop(f))
        let impact = map(steps(64, 1.4), t => impactWidth(t) / 34)
        let sheenTimes = \(list(sheenTimes.map { $0 / 2.5 }))
        let sheenX = \(list(sheenX))
        let sheenO = \(list(sheenO))
        let stars = starTable()
        let starTimes = map(range(24), i => starU(i))
        let starX = map(starTable(), s => map(range(24), i => starPX(s, starAge(s, i))))
        let starY = map(starTable(), s => map(range(24), i => starPY(s, starAge(s, i))))
        let starO = map(starTable(), s => map(range(24), i => starOpacity(s, starAge(s, i))))
        let starR = map(starTable(), s => map(range(24), i => (s.p + starAge(s, i) * 2.4) * 57.29577951308232))
        let starK = map(starTable(), s => map(range(24), i => starScale(s, starAge(s, i))))

        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) { Text("Bob").font(size: 13, weight: "medium").foreground(.text).margin(leading: \(n(Double(leftInset))), top: \(n(Double(m.neighbourTitleY)))) }.frame(width: \(n(W)), height: \(n(Double(neighbour)))).background(.card)
                ZStack(alignment: .topLeading) {
                    let pending = phase == "pending"
                    let finishing = phase == "finishing"
                    let moving = (pending || finishing) && !reduced
                    let lifted = pending && !reduced
                    let clock = pending ? 1 : 0
                    ZStack(alignment: .topLeading) {
                        Rect().background(.card).cornerRadius(22).shadow(color: "black", radius: 14, x: 0, y: 6, opacity: 0.13).frame(width: \(n(W)), height: \(n(H))).opacity(lifted ? 1 : 0).keyframes(opacity: moving ? (pending ? (flight ? flightO : liftInO) : outO) : nil, times: liftTimes, duration: pending ? (flight ? 1.4 : 1) : 1, since: pending ? since : doneAt)
                        Rect().background(.separator).frame(width: \(n(Double(m.border.width))), height: \(n(Double(m.border.height)))).margin(leading: \(n(Double(m.border.minX))), top: \(n(Double(m.border.minY)))).opacity(1 - clock).keyframes(opacity: finishing ? (reduced ? dateInR : dateIn) : nil, \(clockFade))
                        ZStack(alignment: .topLeading) {
                            \(bands)
                        }.frame(width: \(n(W)), height: \(n(H))).opacity(0).keyframes(opacity: lifted ? sheenO : nil, times: sheenTimes, duration: 2.5, repeat: true, since: since, delay: flight ? 0.1 : 0)
                        if finishing && !reduced {
                            ZStack(alignment: .topLeading) {
                                for s, i in stars key i {
                                    Image("wallet.star.\\(s.t)").frame(width: starBox(s), height: starBox(s)).margin(leading: starLeft(s), top: starTop(s)).opacity(0).keyframes(x: starX[i], y: starY[i], opacity: starO[i], rotation: starR[i], scale: starK[i], times: starTimes, duration: s.l, delay: s.d, since: doneAt)
                                }
                            }.frame(width: \(n(W)), height: \(n(H))).cornerRadius(22).clip()
                        }
                    }\(liftMods)
                    ZStack(alignment: .topLeading) {
                        Image("lab.circle.accent").frame(width: 40, height: 40).margin(leading: \(n(Double(m.avatar.minX))), top: \(n(Double(m.avatar.minY))))
                        Text("\(title)").font(size: 13, weight: "medium").foreground(.text).margin(leading: \(n(Double(m.title.x))), top: \(n(Double(m.title.y))))
                        Text("\(subtitle)").font(size: 13).foreground(.secondary).margin(leading: \(n(Double(m.subtitle.x))), top: \(n(Double(m.subtitle.y))))
                        Text("\(date)").font(size: 13).foreground(.secondary).margin(leading: \(n(Double(m.date.x))), top: \(n(Double(m.date.y)))).opacity(1 - clock).keyframes(opacity: finishing ? (reduced ? dateInR : dateIn) : nil, \(clockFade))
                        Text("\(amount)").font(size: 15, weight: "semibold").foreground(.text).margin(leading: \(n(Double(m.amount.x))), top: \(n(Double(m.amount.y)))).anchor(.trailing).scale(lifted ? 1.33 : 1).offset(x: lifted ? -23 : 0, y: lifted ? \(n(vOff)) : 0).keyframes(scale: finishing && !reduced ? amountS : nil, x: finishing && !reduced ? amountX : nil, y: finishing && !reduced ? amountY : nil, times: expTimes, duration: 0.3, since: doneAt)
                        Image("lab.check.accent").frame(width: 18, height: 18).margin(leading: \(n(Double(m.icon.minX))), top: \(n(Double(m.icon.minY)))).opacity(lifted ? 0 : 1).scale(lifted ? 0.2 : 1).keyframes(opacity: finishing && !reduced ? iconO : nil, scale: finishing && !reduced ? iconS : nil, times: popTimes, duration: 1.3, since: doneAt)
                        ZStack(alignment: .topLeading) {
                            Image("lab.check.accent").frame(width: 34, height: 34).keyframes(scale: moving ? (pending ? (flight ? impact : nil) : diamondS) : nil, x: finishing && !reduced ? diamondX : nil, y: finishing && !reduced ? diamondY : nil, times: pending ? liftTimes : diamondTimes, duration: pending ? 1.4 : 0.45, since: pending ? since : doneAt)
                        }.margin(leading: \(n(diamondLeft)), top: \(n(diamondTop))).offset(x: \(n(diamondDX)), y: \(n(diamondDY))).opacity(lifted ? 1 : 0).keyframes(opacity: moving ? (pending ? (flight ? [0, 0, 1, 1] : nil) : diamondO) : nil, times: pending ? [0, \(n(0.5 / 1.4 - 0.000001)), \(n(0.5 / 1.4)), 1] : diamondTimes, duration: pending ? 1.4 : 0.45, since: pending ? since : doneAt)
                        ZStack(alignment: .topLeading) {
                            Rect().background(.card).cornerRadius(8.5).frame(width: 17, height: 17)
                            Svg("<svg viewBox='0 0 17 17' width='17' height='17'><circle cx='8.5' cy='8.5' r='5.6' fill='none' stroke='#30a1f5' stroke-width='1.3'/></svg>").frame(width: 17, height: 17)
                            Svg("<svg viewBox='0 0 17 17' width='17' height='17'><rect x='7.85' y='7.85' width='\(n(5.6 * 0.62 + 1.3))' height='1.3' rx='0.65' fill='#30a1f5'/></svg>").frame(width: 17, height: 17).keyframes(rotation: moving ? [0, 360] : nil, duration: \(n(2 * .pi / 4.2)), repeat: true, since: since, delay: flight ? 0.1 : 0)
                            Svg("<svg viewBox='0 0 17 17' width='17' height='17'><rect x='7.85' y='7.85' width='\(n(5.6 * 0.42 + 1.3))' height='1.3' rx='0.65' fill='#30a1f5'/></svg>").frame(width: 17, height: 17).rotation(-90).keyframes(rotation: moving ? [-90, 270] : nil, duration: \(n(2 * .pi / 0.35)), repeat: true, since: since, delay: flight ? 0.1 : 0)
                        }.margin(leading: \(n(clockX)), top: \(n(clockY))).opacity(clock).keyframes(opacity: finishing ? (reduced ? clockInR : clockIn) : nil, \(clockFade))
                        Text("Sending…").font(size: 13).foreground(.secondary).margin(leading: \(n(Double(m.date.x))), top: \(n(Double(m.date.y)))).opacity(clock).keyframes(opacity: finishing ? (reduced ? clockInR : clockIn) : nil, \(clockFade))
                    }\(liftMods)
                }.frame(width: \(n(W)), height: \(n(H))).background(.card).zIndex(phase == "idle" ? 0 : 1)
                ZStack(alignment: .topLeading) { Text("Carol").font(size: 13, weight: "medium").foreground(.text).margin(leading: \(n(Double(leftInset))), top: \(n(Double(m.neighbourTitleY)))) }.frame(width: \(n(W)), height: \(n(Double(neighbour)))).background(.card)
            }.margin(leading: \(n(Double(inset))), top: \(n(Double(inset))))
        }.frame(width: \(n(Double(size.width))), height: \(n(Double(size.height)))).background(.background)
        """
    }

    static let handsPeriod = 2 * Double.pi / 0.35

    final class Anchor {
        var time: CFTimeInterval = 0
    }

    enum Kind {
        case lift, sheen, landing, finish, reducedFinish
    }

    static func variant(_ name: String, _ kind: Kind) -> LabVariant {
        let anchor = Anchor()
        let source = loomSource()
        let split = source.range(of: "\nZStack(alignment: .topLeading) {\n")!
        var v = LabVariant(name: name, size: size, legacy: { FlightLegacyHost(env: $0) }, loom: String(source[split.lowerBound...]), decls: String(source[..<split.lowerBound]))
        func host(_ root: NSView) -> FlightLegacyHost? { root as? FlightLegacyHost }
        let lead: Double = kind == .sheen ? 2.35 : 0
        v.animate = .change
        v.legacyChange = { root in
            guard let h = host(root) else { return }
            let now = CACurrentMediaTime()
            h.anchor = now
            anchor.time = now
            switch kind {
            case .lift, .sheen: h.begin(start: now)
            case .landing: h.begin(start: now + 0.1, landing: now + 0.5)
            case .finish, .reducedFinish:
                h.begin(start: now - handsPeriod, reduced: kind == .reducedFinish)
                h.animation?.isPending = false
                h.animation?.completion = now
            }
            h.animation?.update(at: now)
        }
        v.loomAction = { view in
            switch kind {
            case .lift, .sheen:
                view.runtime.set("since", .double(anchor.time))
                view.runtime.set("phase", .string("pending"))
            case .landing:
                view.runtime.set("since", .double(anchor.time))
                view.runtime.set("flight", .bool(true))
                view.runtime.set("phase", .string("pending"))
            case .finish, .reducedFinish:
                view.runtime.set("since", .double(anchor.time))
                view.runtime.set("doneAt", .double(anchor.time))
                view.runtime.set("reduced", .bool(kind == .reducedFinish))
                view.runtime.set("phase", .string("finishing"))
            }
        }
        v.legacyAdvance = { root, t in
            guard let h = host(root) else { return t }
            h.animation?.update(at: h.anchor + lead + t)
            return lead + t
        }
        switch kind {
        case .lift: v.animDuration = 0.8
        case .sheen: v.animDuration = 1.4
        case .landing: v.animDuration = 1.2
        case .finish: v.animDuration = 1.2
        case .reducedFinish: v.animDuration = 0.15
        }
        v.perfLegacyUpdate = { root in
            guard let h = host(root) else { return }
            h.begin(start: CACurrentMediaTime())
            h.animation?.run()
        }
        v.perfLoomAction = { view in
            view.runtime.set("since", .double(CACurrentMediaTime()))
            view.runtime.set("phase", .string("pending"))
            view.updateNow()
        }
        return v
    }

    static func variants() -> [LabVariant] {
        if let dump = ProcessInfo.processInfo.environment["WALLETFLIGHT_DUMP"] { try? loomSource().write(toFile: dump, atomically: true, encoding: .utf8) }
        return [
            variant("lift", .lift),
            variant("sheen", .sheen),
            variant("landing", .landing),
            variant("finish", .finish),
            variant("reduced-finish", .reducedFinish),
            finishRun(),
        ]
    }

    static func finishRun() -> LabVariant {
        let source = loomSource()
        let split = source.range(of: "\nZStack(alignment: .topLeading) {\n")!
        var v = LabVariant(name: "finish-run", size: size, legacy: { env in
            let host = FlightLegacyHost(env: env)
            host.begin(start: CACurrentMediaTime() - 5)
            host.animation?.run()
            return host
        }, loom: String(source[split.lowerBound...]), decls: String(source[..<split.lowerBound]))
        v.state = ["phase": .string("pending")]
        v.loomSetup = { _ in _ = flightStarImages.count }
        v.perfLegacyUpdate = { root in
            guard let animation = (root as? FlightLegacyHost)?.animation else { return }
            animation.isPending = false
            animation.update(at: CACurrentMediaTime())
        }
        v.perfLoomAction = { view in
            view.runtime.set("doneAt", .double(CACurrentMediaTime()))
            view.runtime.set("phase", .string("finishing"))
            view.updateNow()
        }
        return v
    }

    static func image(_ name: String) -> CGImage? {
        guard name.hasPrefix("wallet.star."), let tone = Int(name.dropFirst("wallet.star.".count)), flightStarImages.indices.contains(tone) else { return nil }
        return flightStarImages[tone]
    }
}
