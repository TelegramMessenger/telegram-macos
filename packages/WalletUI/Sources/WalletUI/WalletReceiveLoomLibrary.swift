import AppAnalytics
import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Metal
import MetalEngine
import Postbox
import QRCodeUtils
import SceneEffects
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import WalletContext

private let receiveBackgroundColor = NSColor(rgb: 0x0079ff)
private let receiveAccentColor = NSColor(rgb: 0x087cff)
private let receiveRingColor = NSColor(rgb: 0x0052b3).withAlphaComponent(0.48)
private let receiveCardSize = NSMakeSize(256, 288)
private let receiveCardRadius: CGFloat = 20
private let receiveRingPathOffset: CGFloat = 14
private let receiveQrPrefix = "walletReceive:qr:"
private let receiveRingPrefix = "walletReceive:ring:"
private let receiveDiamondPrefix = "walletReceive:diamond:"
private let receiveQrVisualsPrefix = "walletReceive:qrVisuals:"

let walletReceiveQrDiamondWidthRatio: CGFloat = 0.72

func walletReceiveQrCutoutFrame(moduleCount: Int, qrSize: NSSize, scale: CGFloat) -> NSRect {
    return qrCodeCutout(size: moduleCount, dimensions: qrSize, scale: scale).1
}

let walletReceiveQrIntroDelay = 0.03
let walletReceiveQrRevealDuration = 0.5
let walletReceiveQrDiamondIntroSpeed = 1.5
let walletReceiveQrDiamondIntroDuration = walletReceiveQrIntroDelay + (InteractiveDiamondIntro.duration - InteractiveDiamondIntro.delay) / walletReceiveQrDiamondIntroSpeed

struct WalletReceiveQrDiamondIntroFrame: Equatable {
    let lift: CGFloat
    let openingScale: CGFloat?
}

func walletReceiveQrDiamondIntroFrame(elapsed: Double) -> WalletReceiveQrDiamondIntroFrame? {
    guard elapsed < max(walletReceiveQrDiamondIntroDuration, walletReceiveQrIntroDelay + walletReceiveQrRevealDuration) else {
        return nil
    }
    let introTime = elapsed + InteractiveDiamondIntro.delay - walletReceiveQrIntroDelay
    let intro = InteractiveDiamondIntro(time: introTime, speed: walletReceiveQrDiamondIntroSpeed, damping: 0.64)
    let bounceAmplitude: CGFloat = intro.progress > 1.0 ? 0.49 : 1.0
    let scale = 1.0 + (intro.scale(from: 5.0, allowsOvershoot: true) - 1.0) * bounceAmplitude
    return WalletReceiveQrDiamondIntroFrame(lift: intro.lift * bounceAmplitude, openingScale: elapsed < walletReceiveQrDiamondIntroDuration ? scale : nil)
}

#if arch(arm64)
func walletReceiveQrRefractionTexture(_ image: CGImage) -> MTLTexture? {
    let width = image.width
    let height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = bytes.withUnsafeMutableBytes { storage -> Bool in
        guard let context = CGContext(data: storage.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else {
            return false
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    guard drawn else {
        return nil
    }
    for offset in stride(from: 0, to: bytes.count, by: 4) {
        let alpha = 255 - bytes[offset + 2]
        bytes[offset] = 0
        bytes[offset + 1] = 0
        bytes[offset + 2] = 0
        bytes[offset + 3] = alpha
    }
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
    descriptor.usage = .shaderRead
    guard let texture = MetalEngine.shared.device.makeTexture(descriptor: descriptor) else {
        return nil
    }
    bytes.withUnsafeBytes { storage in
        if let base = storage.baseAddress {
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: base, bytesPerRow: width * 4)
        }
    }
    return texture
}
#endif

private enum WalletReceiveOnrampSessionResult {
    case unavailable
    case failed
    case session(String)
}

@available(macOS 10.15, *)
private func walletReceiveOnrampSession(context: any AccountContextProtocol, walletContext: WalletContext?, address: String) -> Signal<WalletReceiveOnrampSessionResult, NoError> {
    return (context.engine.payments.getOnrampProviders(cryptoCurrency: "gram")
    |> map(Optional.init)
    |> `catch` { _ -> Signal<[OnrampProviderInfo]?, NoError> in
        return .single(nil)
    })
    |> mapToSignal { providers -> Signal<WalletReceiveOnrampSessionResult, NoError> in
        guard let providers else {
            return .single(.failed)
        }
        guard providers.contains(where: { $0.id == "wallet" }) else {
            return .single(.unavailable)
        }
        return context.engine.payments.createOnrampSession(
            provider: "wallet",
            cryptoCurrency: "gram",
            address: address,
            paymentMethod: nil,
            baseCurrency: walletContext?.stateValue.fiat.selectedCurrency.code,
            theme: nil,
            successReturnUrl: nil,
            failReturnUrl: nil
        )
        |> map { session -> WalletReceiveOnrampSessionResult in
            return .session(session.url)
        }
        |> `catch` { _ -> Signal<WalletReceiveOnrampSessionResult, NoError> in
            return .single(.failed)
        }
    }
}

private struct WalletReceiveRingPerimeterSample {
    let point: CGPoint
    let tangent: CGVector
}

private struct WalletReceiveRingPerimeter {
    let rect: CGRect
    let radius: CGFloat
    let horizontalLength: CGFloat
    let verticalLength: CGFloat
    let cornerLength: CGFloat
    let length: CGFloat

    init?(rect inputRect: CGRect, radius proposedRadius: CGFloat) {
        let rect = inputRect.standardized
        guard rect.width > 0, rect.height > 0, proposedRadius.isFinite else {
            return nil
        }
        let radius = min(max(0, proposedRadius), min(rect.width, rect.height) * 0.5)
        let horizontalLength = max(0, rect.width - radius * 2)
        let verticalLength = max(0, rect.height - radius * 2)
        let cornerLength = CGFloat.pi * radius * 0.5
        let length = horizontalLength * 2 + verticalLength * 2 + cornerLength * 4
        guard length.isFinite, length > 0 else {
            return nil
        }
        self.rect = rect
        self.radius = radius
        self.horizontalLength = horizontalLength
        self.verticalLength = verticalLength
        self.cornerLength = cornerLength
        self.length = length
    }

    private func arcSample(center: CGPoint, angle: CGFloat) -> WalletReceiveRingPerimeterSample {
        let sine = sin(angle)
        let cosine = cos(angle)
        return WalletReceiveRingPerimeterSample(point: CGPoint(x: center.x + radius * cosine, y: center.y + radius * sine), tangent: CGVector(dx: -sine, dy: cosine))
    }

    var path: CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - radius, y: rect.minY + radius), radius: radius, startAngle: -.pi / 2, endAngle: 0, clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addArc(center: CGPoint(x: rect.maxX - radius, y: rect.maxY - radius), radius: radius, startAngle: 0, endAngle: .pi / 2, clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addArc(center: CGPoint(x: rect.minX + radius, y: rect.maxY - radius), radius: radius, startAngle: .pi / 2, endAngle: .pi, clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addArc(center: CGPoint(x: rect.minX + radius, y: rect.minY + radius), radius: radius, startAngle: .pi, endAngle: .pi * 1.5, clockwise: false)
        path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        return path
    }

    func sample(at distance: CGFloat) -> WalletReceiveRingPerimeterSample {
        var normalized = distance.isFinite ? distance.truncatingRemainder(dividingBy: length) : 0
        if normalized < 0 {
            normalized += length
        }
        var segment = normalized + horizontalLength * 0.5
        if segment >= length {
            segment -= length
        }
        if horizontalLength > 0, segment < horizontalLength {
            return WalletReceiveRingPerimeterSample(point: CGPoint(x: rect.minX + radius + segment, y: rect.minY), tangent: CGVector(dx: 1, dy: 0))
        }
        segment -= horizontalLength
        if cornerLength > 0, segment < cornerLength {
            return arcSample(center: CGPoint(x: rect.maxX - radius, y: rect.minY + radius), angle: -.pi * 0.5 + segment / radius)
        }
        segment -= cornerLength
        if verticalLength > 0, segment < verticalLength {
            return WalletReceiveRingPerimeterSample(point: CGPoint(x: rect.maxX, y: rect.minY + radius + segment), tangent: CGVector(dx: 0, dy: 1))
        }
        segment -= verticalLength
        if cornerLength > 0, segment < cornerLength {
            return arcSample(center: CGPoint(x: rect.maxX - radius, y: rect.maxY - radius), angle: segment / radius)
        }
        segment -= cornerLength
        if horizontalLength > 0, segment < horizontalLength {
            return WalletReceiveRingPerimeterSample(point: CGPoint(x: rect.maxX - radius - segment, y: rect.maxY), tangent: CGVector(dx: -1, dy: 0))
        }
        segment -= horizontalLength
        if cornerLength > 0, segment < cornerLength {
            return arcSample(center: CGPoint(x: rect.minX + radius, y: rect.maxY - radius), angle: .pi * 0.5 + segment / radius)
        }
        segment -= cornerLength
        if verticalLength > 0, segment < verticalLength {
            return WalletReceiveRingPerimeterSample(point: CGPoint(x: rect.minX, y: rect.maxY - radius - segment), tangent: CGVector(dx: 0, dy: -1))
        }
        segment -= verticalLength
        if cornerLength > 0, segment < cornerLength {
            return arcSample(center: CGPoint(x: rect.minX + radius, y: rect.minY + radius), angle: .pi + segment / radius)
        }
        return WalletReceiveRingPerimeterSample(point: CGPoint(x: rect.minX + radius, y: rect.minY), tangent: CGVector(dx: 1, dy: 0))
    }
}

private struct WalletReceiveRingGlyphItem {
    let glyph: CGGlyph
    let position: CGPoint
    let advance: CGFloat
    let font: CTFont
}

private struct WalletReceiveRingLayout {
    let perimeter: WalletReceiveRingPerimeter
    let glyphs: [(item: WalletReceiveRingGlyphItem, distance: CGFloat)]
    let glyphScale: CGFloat
}

private func walletReceiveRingGlyphLayout(text: String, font: NSFont) -> (items: [WalletReceiveRingGlyphItem], width: CGFloat)? {
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
    var items: [WalletReceiveRingGlyphItem] = []
    let glyphRuns = CTLineGetGlyphRuns(line) as NSArray
    for runValue in glyphRuns {
        let run = runValue as! CTRun
        let glyphCount = CTRunGetGlyphCount(run)
        if glyphCount == 0 {
            continue
        }
        var glyphs = [CGGlyph](repeating: 0, count: glyphCount)
        var positions = [CGPoint](repeating: .zero, count: glyphCount)
        var advances = [CGSize](repeating: .zero, count: glyphCount)
        let range = CFRangeMake(0, glyphCount)
        CTRunGetGlyphs(run, range, &glyphs)
        CTRunGetPositions(run, range, &positions)
        CTRunGetAdvances(run, range, &advances)
        let attributes = CTRunGetAttributes(run) as NSDictionary
        guard let runFont = attributes[kCTFontAttributeName] as! CTFont? else {
            continue
        }
        for index in 0 ..< glyphCount {
            items.append(WalletReceiveRingGlyphItem(glyph: glyphs[index], position: positions[index], advance: max(0, advances[index].width), font: runFont))
        }
    }
    items.sort { $0.position.x < $1.position.x }
    guard !items.isEmpty else {
        return nil
    }
    var width: CGFloat = 0
    for item in items {
        width = max(width, item.position.x + item.advance)
    }
    guard width.isFinite, width > 0 else {
        return nil
    }
    return (items, width)
}

private func walletReceiveRingLayout(text: String, size: NSSize) -> WalletReceiveRingLayout? {
    guard !text.isEmpty, size.width > 1, size.height > 1 else {
        return nil
    }

    let baseFontSize = max(8.0, min(11.0, size.width / 31.0)) * 1.2
    let baseFont: NSFont = .semiboldMonospace(baseFontSize)

    let bounds = CGRect(origin: .zero, size: size)
    let cardRect = CGRect(x: bounds.midX - receiveCardSize.width * 0.5, y: bounds.midY - receiveCardSize.height * 0.5, width: receiveCardSize.width, height: receiveCardSize.height)
    let desiredPathRect = cardRect.insetBy(dx: -receiveRingPathOffset, dy: -receiveRingPathOffset)
    let glyphInset = ceil((baseFont.ascender + abs(baseFont.descender)) * 0.5)
    let safeBounds = bounds.insetBy(dx: min(glyphInset, (bounds.width - 1) * 0.5), dy: min(glyphInset, (bounds.height - 1) * 0.5))
    let pathRect = desiredPathRect.intersection(safeBounds)
    guard !pathRect.isNull, !pathRect.isEmpty else {
        return nil
    }
    guard let perimeter = WalletReceiveRingPerimeter(rect: pathRect, radius: receiveCardRadius + receiveRingPathOffset) else {
        return nil
    }
    let halfLength = perimeter.length * 0.5
    guard halfLength > 0 else {
        return nil
    }

    guard let glyphLayout = walletReceiveRingGlyphLayout(text: text, font: baseFont) else {
        return nil
    }
    let glyphScale: CGFloat = glyphLayout.width > halfLength ? halfLength / glyphLayout.width * 0.99 : 1.0
    guard glyphScale > 0 else {
        return nil
    }
    let tracking = max(0, (halfLength - glyphLayout.width * glyphScale) / CGFloat(glyphLayout.items.count))
    guard let firstItem = glyphLayout.items.first else {
        return nil
    }
    let firstCenter = (firstItem.position.x + firstItem.advance * 0.5) * glyphScale
    let glyphs = (0 ..< 2).flatMap { copyIndex in
        glyphLayout.items.enumerated().map { itemIndex, item in
            let centerOffset = (item.position.x + item.advance * 0.5) * glyphScale - firstCenter
            return (item, CGFloat(copyIndex) * halfLength + centerOffset + CGFloat(itemIndex) * tracking)
        }
    }
    return WalletReceiveRingLayout(perimeter: perimeter, glyphs: glyphs, glyphScale: glyphScale)
}

private func walletReceiveAddressRingImage(text: String, size: NSSize, scale: CGFloat) -> CGImage? {
    guard let layout = walletReceiveRingLayout(text: text, size: size) else { return nil }
    return generateImage(size, scale: scale, rotatedContext: { size, ctx in
        ctx.clear(CGRect(origin: .zero, size: size))
        ctx.setFillColor(receiveRingColor.cgColor)
        ctx.setTextDrawingMode(.fill)
        for (item, distance) in layout.glyphs {
            let sample = layout.perimeter.sample(at: distance)
            let angle = atan2(sample.tangent.dy, sample.tangent.dx)

            ctx.saveGState()
            ctx.translateBy(x: sample.point.x, y: sample.point.y)
            ctx.rotate(by: angle)
            ctx.scaleBy(x: layout.glyphScale, y: -layout.glyphScale)
            ctx.textMatrix = .identity

            var glyph = item.glyph
            var glyphPosition = CGPoint(x: -item.advance * 0.5, y: (CTFontGetDescent(item.font) - CTFontGetAscent(item.font)) * 0.5)
            CTFontDrawGlyphs(item.font, &glyph, &glyphPosition, 1, ctx)
            ctx.restoreGState()
        }
    })
}

private final class WalletReceiveAddressRingLayer: LoomHostedLayer {
    private static let speed: CGFloat = 18

    let layer = CALayer()
    let playsMedia = true

    private let text: String
    private var size: CGSize = .zero
    private var scale: CGFloat = 0
    private var playable = false
    private var playbackStart: CFTimeInterval?
    private var perimeter: WalletReceiveRingPerimeter?
    private var glyphLayers: [(layer: CAShapeLayer, distance: CGFloat)] = []

    init(text: String) {
        self.text = text
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        if self.scale != scale {
            self.scale = scale
            for glyph in glyphLayers { glyph.layer.contentsScale = scale }
        }
        guard self.size != size else { return }
        self.size = size
        for glyph in glyphLayers { glyph.layer.removeFromSuperlayer() }
        glyphLayers.removeAll()
        perimeter = nil
        guard let layout = walletReceiveRingLayout(text: text, size: size) else { return }
        perimeter = layout.perimeter
        for (item, distance) in layout.glyphs {
            var transform = CGAffineTransform(scaleX: layout.glyphScale, y: -layout.glyphScale)
                .translatedBy(x: -item.advance * 0.5, y: (CTFontGetDescent(item.font) - CTFontGetAscent(item.font)) * 0.5)
            guard let path = CTFontCreatePathForGlyph(item.font, item.glyph, &transform) else { continue }
            let glyph = CAShapeLayer()
            glyph.path = path
            glyph.fillColor = receiveRingColor.cgColor
            glyph.bounds = CGRect(x: -16, y: -16, width: 32, height: 32)
            glyph.contentsScale = scale
            layer.addSublayer(glyph)
            glyphLayers.append((glyph, distance))
        }
        updatePlayback()
    }

    func setPlayable(_ playable: Bool) {
        guard self.playable != playable else { return }
        self.playable = playable
        if playable, playbackStart == nil {
            playbackStart = CACurrentMediaTime()
        }
        updatePlayback()
    }

    private func updatePlayback() {
        guard let perimeter else { return }
        let path = playable ? perimeter.path : nil
        let duration = perimeter.length / Self.speed
        let elapsed = playbackStart.map { CACurrentMediaTime() - $0 } ?? 0
        let distanceTravelled = elapsed * Self.speed
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (glyph, distance) in glyphLayers {
            glyph.removeAnimation(forKey: "ring")
            if let path {
                glyph.setAffineTransform(.identity)
                let animation = CAKeyframeAnimation(keyPath: "position")
                animation.path = path
                animation.calculationMode = .paced
                animation.rotationMode = .rotateAuto
                animation.duration = duration
                animation.repeatCount = .infinity
                animation.timeOffset = (distance + distanceTravelled).truncatingRemainder(dividingBy: perimeter.length) / Self.speed
                glyph.add(animation, forKey: "ring")
            } else {
                let sample = perimeter.sample(at: distance + distanceTravelled)
                glyph.position = sample.point
                glyph.setAffineTransform(CGAffineTransform(rotationAngle: atan2(sample.tangent.dy, sample.tangent.dx)))
            }
        }
        CATransaction.commit()
    }
}

private final class WalletReceiveQrState {
    private struct Entry {
        let moduleCount: Int
        let image: CGImage
    }

    #if arch(arm64)
    weak var visuals: WalletReceiveQrVisualLayer?
    #endif
    private var entries: [String: Entry] = [:]
    private var revealedAddresses: Set<String> = []
    private var listeners: [Int: (String, Int, CGImage) -> Void] = [:]
    private var nextListener = 0

    func record(address: String, moduleCount: Int, image: CGImage) {
        entries[address] = Entry(moduleCount: moduleCount, image: image)
        for listener in listeners.values {
            listener(address, moduleCount, image)
        }
    }

    func cached(address: String) -> (moduleCount: Int, image: CGImage)? {
        guard let entry = entries[address] else {
            return nil
        }
        return (entry.moduleCount, entry.image)
    }

    func hasRevealed(_ address: String) -> Bool {
        revealedAddresses.contains(address)
    }

    func markRevealed(_ address: String) {
        revealedAddresses.insert(address)
    }

    func subscribe(_ listener: @escaping (String, Int, CGImage) -> Void) -> () -> Void {
        let id = nextListener
        nextListener += 1
        listeners[id] = listener
        return { [weak self] in
            self?.listeners[id] = nil
        }
    }
}

private final class WalletReceiveImageSource: LoomImageSource {
    private let qrState: WalletReceiveQrState
    var ringTexts: [String: String] = [:]
    var qrPayloads: [String: String] = [:]

    init(qrState: WalletReceiveQrState) {
        self.qrState = qrState
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(receiveQrPrefix) || name.hasPrefix(receiveRingPrefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(receiveRingPrefix) {
            let image = ringTexts[name].flatMap { walletReceiveAddressRingImage(text: $0, size: size, scale: scale) }
            update(image, false)
            return nil
        }
        guard name.hasPrefix(receiveQrPrefix) else {
            return nil
        }
        let address = String(name.dropFirst(receiveQrPrefix.count))
        guard let payload = qrPayloads[name], !payload.isEmpty, size.width > 0, size.height > 0 else {
            update(nil, false)
            return nil
        }
        #if arch(arm64)
        let icon: QrCodeIcon = .cutout
        #else
        let icon: QrCodeIcon = .custom(NSImage(named: "Wallet_QrGram")?.precomposed())
        #endif
        let disposable = (qrCode(string: payload, color: .black, backgroundColor: .white, icon: icon, ecl: "Q")
        |> map { moduleCount, generator in
            return (moduleCount, generator(TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets(), scale: scale))?.generateImage())
        }
        |> deliverOnMainQueue).start(next: { [weak qrState] moduleCount, image in
            if let image {
                qrState?.record(address: address, moduleCount: moduleCount, image: image)
            }
            update(image, false)
        })
        return LoomImageRequest(cancel: { disposable.dispose() })
    }
}

#if arch(arm64)
private final class WalletReceiveQrVisualLayer: LoomHostedLayer {
    let layer: CALayer = SimpleLayer()
    let diamondContainer = SimpleLayer()

    init() {
        layer.addSublayer(diamondContainer)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
}

private final class WalletReceiveQrDiamondHostView: NSView {
    private let qrState: WalletReceiveQrState
    private let qrDiamondView = InteractiveDiamondView(frame: NSZeroRect)
    private var qrDiamondFrame: NSRect = .zero
    private weak var visuals: WalletReceiveQrVisualLayer?
    private var qrRevealLayer: CALayer?
    private var qrRevealStartTime: CFTimeInterval?
    private var qrRevealAnimator: ConstantDisplayLinkAnimator?
    private var qrDidAnimateIn = false
    private var qrRefractionImage: CGImage?
    private var qrRefractionTexture: MTLTexture?
    private var qrAddress: String = ""
    private var qrImage: CGImage?
    private var qrModuleCount: Int?
    private var isDark = false
    private var unsubscribe: (() -> Void)?

    init(qrState: WalletReceiveQrState) {
        self.qrState = qrState
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        qrDiamondView.onExpansionChanged = { [weak self] expanded in
            guard let self else {
                return
            }
            if expanded, self.qrRevealStartTime != nil {
                self.finishQrReveal()
            }
            self.updateQrDiamondRefraction()
        }
        qrDiamondView.layer?.masksToBounds = false
        addSubview(qrDiamondView)
        unsubscribe = qrState.subscribe { [weak self] address, moduleCount, image in
            guard let self, self.qrAddress == address else {
                return
            }
            self.qrModuleCount = moduleCount
            self.qrImage = image
            self.updateQrDiamond()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        unsubscribe?()
        qrRevealAnimator?.invalidate()
        qrRevealLayer?.removeFromSuperlayer()
        qrDiamondView.setRenderingContainer(nil)
    }

    override var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard qrDiamondView.frame.contains(local) else {
            return nil
        }
        return qrDiamondView.hitTest(local)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            finishQrReveal()
            visuals = nil
            qrDiamondView.setRenderingContainer(nil)
        }
        updateQrDiamond()
    }

    override func layout() {
        super.layout()
        qrRevealLayer?.frame = bounds
        updateQrDiamond()
    }

    func update(address: String, isDark: Bool) {
        self.isDark = isDark
        if qrAddress != address {
            qrAddress = address
            qrModuleCount = nil
            qrImage = nil
            finishQrReveal()
            qrDidAnimateIn = qrState.hasRevealed(address)
            qrRefractionImage = nil
            qrRefractionTexture = nil
            qrDiamondView.updateRefractionSource(nil)
            if let cached = qrState.cached(address: address) {
                qrModuleCount = cached.moduleCount
                qrImage = cached.image
            }
        }
        updateQrDiamond()
    }

    private func updateQrDiamond() {
        guard let qrModuleCount, bounds.width > 0, bounds.height > 0 else {
            qrDiamondView.isRenderingEnabled = false
            return
        }
        if window != nil, visuals !== qrState.visuals {
            finishQrReveal()
            visuals = qrState.visuals
            qrDiamondView.setRenderingContainer(visuals?.diamondContainer)
        }
        let scale = window?.backingScaleFactor ?? System.backingScale
        let cutoutFrame = walletReceiveQrCutoutFrame(moduleCount: qrModuleCount, qrSize: bounds.size, scale: scale)
        qrDiamondFrame = cutoutFrame
        positionQrDiamond(qrDiamondFrame)
        qrDiamondView.update(size: cutoutFrame.size, diamondWidth: cutoutFrame.width * walletReceiveQrDiamondWidthRatio, isVisible: window != nil, lightBackground: !isDark, animationMode: .continuous)
        updateQrDiamondIntro()
        updateQrReveal()
        updateQrDiamondRefraction()
    }

    private func finishQrReveal() {
        qrRevealAnimator?.invalidate()
        qrRevealAnimator = nil
        qrRevealStartTime = nil
        qrRevealLayer?.removeFromSuperlayer()
        qrRevealLayer = nil
        qrDiamondView.updateOpeningScale(nil)
        positionQrDiamond(qrDiamondFrame)
    }

    private func positionQrDiamond(_ frame: CGRect) {
        if qrDiamondView.frame != frame {
            qrDiamondView.frame = frame
        }
        if let container = visuals?.diamondContainer, container.frame != frame {
            container.frame = frame
        }
    }

    private func updateQrDiamondIntro() {
        guard let startTime = qrRevealStartTime else {
            return
        }
        guard let frame = walletReceiveQrDiamondIntroFrame(elapsed: CACurrentMediaTime() - startTime),
              window != nil,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            finishQrReveal()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        positionQrDiamond(qrDiamondFrame.offsetBy(dx: 0, dy: frame.lift))
        qrDiamondView.updateOpeningScale(frame.openingScale)
        CATransaction.commit()
    }

    private func updateQrDiamondRefraction() {
        guard qrDiamondView.isExpanded, let image = qrImage else {
            qrDiamondView.updateRefractionSource(nil)
            return
        }
        if qrRefractionImage !== image {
            qrRefractionImage = nil
            qrRefractionTexture = walletReceiveQrRefractionTexture(image)
            if qrRefractionTexture != nil {
                qrRefractionImage = image
            }
        }
        guard let texture = qrRefractionTexture else {
            qrDiamondView.updateRefractionSource(nil)
            return
        }
        let rect = bounds.offsetBy(dx: -qrDiamondView.frame.midX, dy: -qrDiamondView.frame.midY)
        qrDiamondView.updateRefractionSource(InteractiveDiamondView.RefractionSource(texture: texture, uv: SIMD4(0, 0, 1, 1), rect: rect, preservesColors: true))
    }

    private func updateQrReveal() {
        guard window != nil, let visuals else {
            finishQrReveal()
            return
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            qrDidAnimateIn = true
            qrState.markRevealed(qrAddress)
            finishQrReveal()
            return
        }
        guard !qrDidAnimateIn, let image = qrImage, let qrModuleCount, bounds.width > 0 else {
            return
        }
        qrDidAnimateIn = true
        qrState.markRevealed(qrAddress)

        let reveal = SimpleLayer()
        reveal.frame = bounds
        reveal.backgroundColor = NSColor.white.cgColor
        visuals.layer.insertSublayer(reveal, below: visuals.diamondContainer)
        qrRevealLayer = reveal
        qrRevealStartTime = CACurrentMediaTime()
        WalletReceiveQrRevealView.animateIn(on: reveal, imageSize: bounds.size, image: image, moduleCount: qrModuleCount, delay: walletReceiveQrIntroDelay, duration: walletReceiveQrRevealDuration)
        updateQrDiamondIntro()
        let animator = ConstantDisplayLinkAnimator(framesPerSecond: .max, update: { [weak self] _ in
            self?.updateQrDiamondIntro()
        })
        animator.isPaused = false
        qrRevealAnimator = animator
    }
}

private final class WalletReceiveQrDiamondControl: LoomNativeControl {
    private let host: WalletReceiveQrDiamondHostView

    init(qrState: WalletReceiveQrState) {
        self.host = WalletReceiveQrDiamondHostView(qrState: qrState)
    }

    var view: NSView { host }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let address = String(element.style.image.dropFirst(receiveDiamondPrefix.count))
        host.update(address: address, isDark: theme.isDark)
    }
}
#endif

public func walletReceiveLoomEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
    let wallet = walletLoomEnvironment(base)
    return base.derived {
        var context = wallet.refresh()
        context.theme.colors["receiveBackground"] = receiveBackgroundColor.cgColor
        let fallback = context.theme.images
        let closeIcon = NSImage(named: "Icon_Pip_Close")?.precomposed(NSColor.black)
        let copyIcon = NSImage(named: "Wallet_ReceiveCopy")?.precomposed(receiveAccentColor)
        let buyIcon = NSImage(named: "Wallet_ButtonBuy")?.precomposed(receiveAccentColor)
        context.theme.images = { name in
            switch name {
            case "icon.walletReceiveClose":
                return closeIcon
            case "icon.walletReceiveCopy":
                return copyIcon
            case "icon.walletReceiveBuy":
                return buyIcon
            default:
                return fallback?(name)
            }
        }
        return context
    }
}

@available(macOS 10.15, *)
private final class WalletReceiveLoomFlow {
    private let context: any AccountContextProtocol
    private let environment: WalletUIEnvironment
    private let walletContext: WalletContext?
    private let availabilityDisposable = MetaDisposable()
    private weak var screen: LoomScreenController?
    private var pendingOnrampNavigation: (() -> Void)?
    private var appeared: (() -> Void)?
    private var closed: (() -> Void)?

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext?, appeared: (() -> Void)?, closed: (() -> Void)?) {
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        self.appeared = appeared
        self.closed = closed
    }

    deinit {
        availabilityDisposable.dispose()
    }

    func attach(_ call: LoomCall) {
        if screen == nil, let view = call.origin as? NSView {
            screen = LoomScreenController.owner(of: view)
        }
    }

    func didAppear() {
        let completion = appeared
        appeared = nil
        completion?()
    }

    func close() {
        availabilityDisposable.dispose()
        let completion = closed
        closed = nil
        completion?()
    }

    private var window: Window {
        walletUIWindow(context, screen)
    }

    func copy(_ address: String) {
        environment.copyToClipboard(address)
    }

    func alert(title: String, info: String) {
        environment.alert(for: window, header: title, info: info)
    }

    func buy(address: String, event: String, call: LoomCall) {
        attach(call)
        let analyticsContext = screen?.analyticsContext ?? Analytics.shared.unresolvedContext()
        let presentation = analyticsContext.beginPresentation()
        defer { withExtendedLifetime(presentation) {} }
        let signal = showModalProgress(signal: walletReceiveOnrampSession(context: context, walletContext: walletContext, address: address), for: window)
        |> deliverOnMainQueue
        availabilityDisposable.set(analyticsContext.preservingPresentation(signal).start(next: { [weak self] result in
            guard let self else {
                return
            }
            switch result {
            case .unavailable:
                call.send(event, [.string("unavailable")])
            case .failed:
                call.send(event, [.string("failed")])
            case let .session(url):
                guard let navigate = self.environment.prepareOnrampNavigation(url) else {
                    call.send(event, [.string("failed")])
                    return
                }
                self.pendingOnrampNavigation = navigate
                call.send(event, [.string("ready")])
            }
        }))
    }

    func openOnramp() {
        let navigate = pendingOnrampNavigation
        pendingOnrampNavigation = nil
        navigate?()
    }
}

@available(macOS 10.15, *)
enum WalletReceiveLoomLibrary {
    struct Configuration {
        let environment: LoomUIEnvironment
        let state: [String: Value]
        let libraries: LoomLibraries
        let images: LoomImageSource
        let media: LoomNativeControlFactory
        let layers: LoomHostedLayerFactory
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
        let onClose: () -> Void
    }

    static func make(context: any AccountContextProtocol, baseEnvironment: LoomUIEnvironment, environment: WalletUIEnvironment, walletContext: WalletContext?, address: String, isOwnWallet: Bool, appeared: (() -> Void)?, closed: (() -> Void)?) -> Configuration {
        let flow = WalletReceiveLoomFlow(context: context, environment: environment, walletContext: walletContext, appeared: appeared, closed: closed)
        let qrState = WalletReceiveQrState()
        let images = WalletReceiveImageSource(qrState: qrState)
        let libraries = LoomLibraries([LoomTelegramLibraries.walletReceive])
        libraries.implement("walletReceive.artwork") { args in
            guard args.count == 3 else { return .null }
            let address = args[0].text
            let ring = receiveRingPrefix + address
            let qr = receiveQrPrefix + address
            images.ringTexts[ring] = args[1].text
            images.qrPayloads[qr] = args[2].text
            return .record(["ring": .string(ring), "qr": .string(qr)])
        }
        libraries.implementAction("walletReceive.copy") { args, call in
            flow.attach(call)
            flow.copy(args.first?.text ?? "")
        }
        libraries.implementAction("walletReceive.buy") { args, call in
            guard args.count >= 2 else { return }
            flow.buy(address: args[1].text, event: args[0].text, call: call)
        }
        libraries.implementAction("walletReceive.openOnramp") { _, _ in
            flow.openOnramp()
        }
        libraries.implementAction("walletReceive.alert") { args, call in
            guard args.count >= 2 else { return }
            flow.attach(call)
            flow.alert(title: args[0].text, info: args[1].text)
        }
        return Configuration(
            environment: walletReceiveLoomEnvironment(baseEnvironment),
            state: [
                "address": .string(address),
                "isOwnWallet": .bool(isOwnWallet),
            ],
            libraries: libraries,
            images: images,
            media: makeMedia(qrState: qrState),
            layers: makeLayer(qrState: qrState, images: images),
            modal: { screen, interactions, size in
                let modal = WalletLoomModalController(screen, modalInteractions: interactions, size: size)
                modal.onAppear = { _ in
                    flow.didAppear()
                }
                return modal
            },
            onClose: {
                flow.close()
            }
        )
    }

    private static func makeMedia(qrState: WalletReceiveQrState) -> LoomNativeControlFactory {
        return { element, _ in
            #if arch(arm64)
            guard element.style.image.hasPrefix(receiveDiamondPrefix) else { return nil }
            return WalletReceiveQrDiamondControl(qrState: qrState)
            #else
            return nil
            #endif
        }
    }

    private static func makeLayer(qrState: WalletReceiveQrState, images: WalletReceiveImageSource) -> LoomHostedLayerFactory {
        return { element in
            let name = element.style.image
            if let text = images.ringTexts[name] {
                return WalletReceiveAddressRingLayer(text: text)
            }
            #if arch(arm64)
            if name.hasPrefix(receiveQrVisualsPrefix) {
                let visuals = WalletReceiveQrVisualLayer()
                qrState.visuals = visuals
                return visuals
            }
            #endif
            return nil
        }
    }
}
