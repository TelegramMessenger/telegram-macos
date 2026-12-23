import Cocoa
import NeuralActivityMotion
import PlatformMac

struct ChatNeuralTint {
    static let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    let components: SIMD4<Float>
    let space: CGColorSpace
    let srgb: SIMD4<Float>

    private static func components(_ color: NSColor) -> SIMD4<Float> {
        return SIMD4(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent), Float(color.alphaComponent))
    }

    init(_ color: NSColor, space: CGColorSpace?) {
        let srgb = ChatNeuralTint.components(color.usingColorSpace(.sRGB) ?? NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        self.srgb = srgb
        if let space, space.model == .rgb, let target = NSColorSpace(cgColorSpace: space), let converted = color.usingColorSpace(target) {
            self.components = ChatNeuralTint.components(converted)
            self.space = space
        } else {
            self.components = srgb
            self.space = ChatNeuralTint.srgbSpace
        }
    }
}

struct ChatNeuralRasterOutput {
    let image: CGImage?
    let rect: NSRect
}

enum ChatNeuralBitmap {
    static func mask(_ glyph: CGImage, rect: CGRect, pixelSize: CGSize, scale: CGFloat) -> ChatNeuralMask? {
        let width = max(1, Int(pixelSize.width)), height = max(1, Int(pixelSize.height))
        let target = CGRect(x: rect.minX, y: CGFloat(height) / scale - rect.maxY, width: rect.width, height: rect.height)
        return MacPlatform.rasterRows(of: glyph, in: target, width: width, height: height, channels: 1, scale: scale, space: CGColorSpace(name: CGColorSpace.linearGray)!, alpha: .alphaOnly).flatMap {
            ChatNeuralMask(width: width, height: height, bytes: $0)
        }
    }

    static func pixels(of image: CGImage, space: CGColorSpace) -> NeuralPixels? {
        let width = image.width, height = image.height
        guard let bytes = MacPlatform.rasterRows(of: image, in: CGRect(x: 0, y: 0, width: width, height: height), width: width, height: height, channels: 4, space: space, alpha: .premultipliedLast) else {
            return nil
        }
        return NeuralPixels(bytes: bytes, width: width, height: height)
    }

    static func image(_ pixels: NeuralPixels, space: CGColorSpace) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels.bytes) as CFData) else {
            return nil
        }
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        return CGImage(width: pixels.width, height: pixels.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pixels.width * 4, space: space, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

class ChatNeuralFrameDriver<Output> {
    let lock = NSLock()
    private(set) var size: NSSize = .zero
    private(set) var scale: CGFloat = 2
    var generation = 0
    private var timer: DispatchSourceTimer?
    var isRunning: Bool { timer != nil }
    private var pending: (output: Output, built: Int)?
    var show: ((Output) -> Void)?

    func configureGeometry(size: NSSize?, scale: CGFloat?) {
        if let size, size != self.size {
            self.size = size
            generation += 1
        }
        if let scale, scale != self.scale {
            self.scale = scale
            generation += 1
        }
    }

    func updateTimer(running: Bool, on queue: DispatchQueue, draw: @escaping () -> Void) {
        guard running else {
            stop()
            return
        }
        guard timer == nil else {
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1.0 / 60, leeway: .milliseconds(2))
        timer.setEventHandler(handler: draw)
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    func deliver(_ output: Output, built: Int) {
        lock.lock()
        let schedule = pending == nil
        pending = (output, built)
        lock.unlock()
        if schedule {
            DispatchQueue.main.async { [weak self] in
                self?.apply()
            }
        }
    }

    private func apply() {
        lock.lock()
        let item = pending
        pending = nil
        let current = generation
        let show = self.show
        lock.unlock()
        guard let item, item.built == current else {
            return
        }
        show?(item.output)
    }

    deinit {
        timer?.cancel()
    }
}

private final class ChatNeuralDriver: ChatNeuralFrameDriver<ChatNeuralRasterOutput> {
    static let queue = DispatchQueue(label: "chat.neural.render", qos: .userInteractive)

    private var cloud = ChatNeuralCloud(seed: UInt64.random(in: 1 ... UInt64.max))
    private let started = CACurrentMediaTime() - Double.random(in: 0 ... 10)
    private var color: NSColor = .labelColor
    private var space: CGColorSpace?
    private var tint: ChatNeuralTint?
    private var mask: ChatNeuralMask?
    private var skips = false
    private var holds = 0
    private var engaged = false
    private let raster = NeuralRaster()
    var settled: (() -> Void)?
    var burst: (() -> Void)?
    var tore: (() -> Void)?
    var landed: (() -> Void)?

    var now: Double {
        return CACurrentMediaTime() - started
    }

    func setSide(_ value: CGFloat?) {
        lock.lock()
        cloud.side = value.flatMap { $0 > 0 ? Float($0) : nil }
        lock.unlock()
    }

    func setReach(_ value: CGFloat?) {
        lock.lock()
        cloud.reach = value.flatMap { $0 > 0 ? Float($0) : nil }
        lock.unlock()
    }

    func setAnchor(_ value: CGPoint?) {
        lock.lock()
        cloud.anchor = value.map { SIMD2(Float($0.x), Float($0.y)) }
        generation += 1
        holds = 2
        lock.unlock()
    }

    func flush() -> ChatNeuralRasterOutput? {
        var output: ChatNeuralRasterOutput?
        ChatNeuralDriver.queue.sync {
            output = draw(step: false, synced: true)
        }
        return output
    }

    func calm() {
        lock.lock()
        cloud.calm()
        engaged = false
        lock.unlock()
    }

    func grab(at point: CGPoint) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let grabbed = cloud.grab(at: SIMD2(Float(point.x), Float(point.y)), time: now, size: size)
        if grabbed {
            engaged = true
        }
        return grabbed
    }

    func drag(to point: CGPoint) -> Float? {
        lock.lock()
        defer { lock.unlock() }
        return cloud.drag(to: SIMD2(Float(point.x), Float(point.y)), size: size)
    }

    func release() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        cloud.release(at: now)
        engaged = cloud.engaged
        return engaged
    }

    func configure(color: NSColor? = nil, space: CGColorSpace? = nil, size: NSSize? = nil, scale: CGFloat? = nil) {
        lock.lock()
        if let color {
            self.color = color
            tint = nil
        }
        if let space, space != self.space {
            self.space = space
            tint = nil
        }
        configureGeometry(size: size, scale: scale)
        lock.unlock()
    }

    func setQuiet(_ value: Bool) {
        lock.lock()
        cloud.quiet = value
        lock.unlock()
    }

    func excite() {
        lock.lock()
        cloud.excite(at: now)
        lock.unlock()
    }

    func beginMorph(radius: Float, mask: ChatNeuralMask?) {
        lock.lock()
        self.mask = mask
        cloud.beginMorph(at: now, radius: radius)
        lock.unlock()
    }

    func updateTimer(running: Bool) {
        updateTimer(running: running, on: Self.queue) { [weak self] in
            self?.draw(step: true)
        }
    }

    func redraw() {
        ChatNeuralDriver.queue.async { [weak self] in
            self?.draw(step: false)
        }
    }

    @discardableResult
    private func draw(step: Bool, synced: Bool = false) -> ChatNeuralRasterOutput? {
        lock.lock()
        let time = now
        if synced {
            holds = 2
        }
        if step {
            let tears = cloud.tears
            let bursts = cloud.bursts
            let landings = cloud.landings
            cloud.step(to: time, size: size)
            if cloud.tears != tears, let tore {
                DispatchQueue.main.async(execute: tore)
            }
            if cloud.bursts != bursts, let burst {
                DispatchQueue.main.async(execute: burst)
            }
            if cloud.landings != landings, let landed {
                DispatchQueue.main.async(execute: landed)
            }
            if engaged, !cloud.engaged {
                engaged = false
                if let settled {
                    DispatchQueue.main.async(execute: settled)
                }
            }
            if holds > 0 {
                holds -= 1
                lock.unlock()
                return nil
            }
            if cloud.quiet, cloud.resting {
                skips.toggle()
                if skips {
                    lock.unlock()
                    return nil
                }
            }
        }
        let size = self.size
        let built = generation
        let frame = cloud.frame(time: time, size: size)
        let tint = self.tint ?? ChatNeuralTint(color, space: space)
        self.tint = tint
        let scale = self.scale, mask = self.mask
        lock.unlock()
        guard size.width > 0, size.height > 0 else {
            return nil
        }
        let result = raster.render(frame, components: tint.components, srgb: tint.srgb, size: size, scale: scale, mask: mask)
        let output = ChatNeuralRasterOutput(image: result.pixels.flatMap { ChatNeuralBitmap.image($0, space: result.usesSRGB ? ChatNeuralTint.srgbSpace : tint.space) }, rect: result.rect)
        if synced {
            return output
        }
        deliver(output, built: built)
        return nil
    }
}

public class ChatNeuralSurface {
    public let layer = CALayer()
    let canvas = CALayer()

    init() {
        canvas.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "contentsScale": NSNull(), "hidden": NSNull()]
        canvas.contentsGravity = .resize
        layer.addSublayer(canvas)
    }
}

public final class ChatNeuralActivitySurface: ChatNeuralSurface {
    private var centersInkOnResize: Bool
    private let driver = ChatNeuralDriver()
    private var color: NSColor?
    private var space: CGColorSpace?
    private var size: CGSize = .zero
    private var scale: CGFloat = 2
    private var boundsOfInk: CGRect?
    private var playing = false
    private lazy var windowWatch = PlatformWindowWatch([.occlusion]) { [weak self] _ in self?.updateTimer() }
    var isAnimating: Bool { driver.isRunning }

    public override convenience init() {
        self.init(cloudSide: nil)
    }

    public convenience init(cloudSide: CGFloat) {
        self.init(cloudSide: Optional(cloudSide))
    }

    private init(cloudSide: CGFloat?) {
        centersInkOnResize = cloudSide != nil
        super.init()
        driver.setSide(cloudSide)
        driver.show = { [weak self] output in
            self?.show(output)
        }
    }

    private func show(_ output: ChatNeuralRasterOutput) {
        canvas.contents = output.image
        boundsOfInk = output.image == nil ? nil : output.rect
        placeInk()
    }

    public func update(size: CGSize, scale: CGFloat, tint: CGColor, space: CGColorSpace) {
        update(size: size, scale: scale, color: NSColor(cgColor: tint) ?? .black, space: space)
    }

    public func update(size: CGSize, scale: CGFloat, color: NSColor, space: CGColorSpace?) {
        let oldSize = self.size
        guard oldSize != size || self.scale != scale || self.color != color || self.space != space else { return }
        let changedColor = self.color != color
        self.size = size
        self.scale = scale
        self.color = color
        self.space = space
        driver.configure(color: changedColor ? color : nil, space: space, size: size, scale: scale)
        canvas.contentsScale = scale
        if oldSize != size, let rect = boundsOfInk {
            if centersInkOnResize {
                boundsOfInk = rect.offsetBy(dx: (size.width - oldSize.width) / 2, dy: (size.height - oldSize.height) / 2)
            } else if rect.origin == .zero, rect.size == oldSize {
                boundsOfInk = CGRect(origin: .zero, size: size)
            }
            placeInk()
        }
        driver.redraw()
    }

    public func setPlaying(_ playing: Bool, in window: AnyObject?) {
        self.playing = playing
        windowWatch.watch(window)
        updateTimer()
    }

    public var cloudSide: CGFloat? {
        didSet {
            centersInkOnResize = (cloudSide ?? 0) > 0
            driver.setSide(cloudSide)
        }
    }

    public var settled: (() -> Void)? {
        get { driver.settled }
        set { driver.settled = newValue }
    }

    public var burst: (() -> Void)? {
        get { driver.burst }
        set { driver.burst = newValue }
    }

    public var tore: (() -> Void)? {
        get { driver.tore }
        set { driver.tore = newValue }
    }

    public var landed: (() -> Void)? {
        get { driver.landed }
        set { driver.landed = newValue }
    }

    public func setQuiet(_ quiet: Bool) {
        driver.setQuiet(quiet)
    }

    public func excite() {
        driver.excite()
    }

    public func setReach(_ reach: CGFloat?) {
        driver.setReach(reach)
    }

    public func setAnchor(_ center: CGPoint?) {
        driver.setAnchor(center)
    }

    public func flush() {
        if let output = driver.flush() {
            show(output)
        }
    }

    public func grab(at point: CGPoint) -> Bool {
        driver.grab(at: point)
    }

    public func drag(to point: CGPoint) -> Float? {
        driver.drag(to: point)
    }

    public func release() -> Bool {
        driver.release()
    }

    public func calm() {
        driver.calm()
    }

    public func setPlaying(_ playing: Bool) {
        self.playing = playing
        windowWatch.watch(nil)
        driver.updateTimer(running: playing)
    }

    public func morph(radius: CGFloat, mark: CGImage, markSize: CGSize, completion: @escaping () -> Void) {
        driver.morph(in: size, scale: scale, radius: radius, mark: mark, markSize: markSize, completion: completion)
    }

    private func placeInk() {
        guard let rect = boundsOfInk else { return }
        let y = layer.contentsAreFlipped() ? rect.minY : size.height - rect.maxY
        canvas.frame = CGRect(x: rect.minX, y: y, width: rect.width, height: rect.height)
    }

    private func updateTimer() {
        driver.updateTimer(running: playing && windowWatch.state.isVisible)
    }

    deinit {
        driver.stop()
    }
}

private extension ChatNeuralDriver {
    func morph(in size: CGSize, scale: CGFloat, radius: CGFloat, mark: CGImage, markSize: CGSize, completion: @escaping () -> Void) {
        let badge = radius * 2
        let badgeOrigin = CGPoint(x: (size.width - badge) / 2, y: (size.height - badge) / 2)
        let rect = CGRect(x: badgeOrigin.x + round((badge - markSize.width) / 2), y: badgeOrigin.y + round((badge - markSize.height) / 2), width: markSize.width, height: markSize.height)
        let mask = ChatNeuralBitmap.mask(mark, rect: rect, pixelSize: CGSize(width: size.width * scale, height: size.height * scale), scale: scale)
        beginMorph(radius: Float(radius), mask: mask)
        DispatchQueue.main.asyncAfter(deadline: .now() + ChatNeuralCloud.morphDuration, execute: completion)
    }
}

public final class ChatNeuralMosaicSurface: ChatNeuralSurface {
    private let driver: ChatNeuralMosaicDriver
    private let image: CGImage
    private var space: CGColorSpace?

    public init(image: CGImage, radiusFactor: CGFloat = 0.46, tilesPerRadius: CGFloat = 8) {
        self.image = image
        driver = ChatNeuralMosaicDriver(radiusFactor: Float(radiusFactor), tilesPerRadius: Float(tilesPerRadius))
        super.init()
        driver.show = { [weak self] pixels in
            guard let self, let space = self.space else { return }
            self.canvas.contents = pixels.flatMap { ChatNeuralBitmap.image($0, space: space) }
        }
    }

    public func update(size: CGSize, scale: CGFloat, space: CGColorSpace) {
        let target = space.model == .rgb ? space : self.space ?? ChatNeuralTint.srgbSpace
        if self.space != target {
            self.space = target
            driver.setSource(ChatNeuralBitmap.pixels(of: image, space: target))
        }
        driver.configure(size: size, scale: scale)
        canvas.contentsScale = scale
        canvas.frame = CGRect(origin: .zero, size: size)
    }

    public func setPlaying(_ playing: Bool) {
        driver.updateTimer(running: playing)
    }

    public func settle(completion: @escaping () -> Void) {
        driver.settle()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: completion)
    }

    deinit {
        driver.stop()
    }
}
