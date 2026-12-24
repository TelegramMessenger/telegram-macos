import Foundation
import LoomCore
import LoomUI
import NeuralActivityMotion
#if !LOOM_PORTABLE
import PlatformMac
#endif
import PlatformServices

struct ChatNeuralTint {
    let components: SIMD4<Float>
    let space: LoomColorSpace
    let srgb: SIMD4<Float>

    init(_ color: LoomColor, space: LoomColorSpace) {
        func rgba(in space: LoomColorSpace) -> SIMD4<Float>? {
            #if canImport(CoreGraphics)
            let parts = color.converted(to: space, intent: .defaultIntent, options: nil)?.components
            #else
            let parts = color.components
            #endif
            guard let values = parts, values.count == 4 else { return nil }
            return SIMD4(Float(values[0]), Float(values[1]), Float(values[2]), Float(values[3]))
        }
        srgb = rgba(in: LoomRasterSpace.sRGB) ?? SIMD4(0, 0, 0, 1)
        let target = ChatNeuralBitmap.target(space)
        if target != LoomRasterSpace.sRGB, let converted = rgba(in: target) {
            components = converted
            self.space = target
        } else {
            components = srgb
            self.space = LoomRasterSpace.sRGB
        }
    }
}

struct ChatNeuralRasterOutput {
    let image: LoomPixelImage?
    let rect: CGRect
}

enum ChatNeuralBitmap {
    static func target(_ space: LoomColorSpace, fallback: LoomColorSpace? = nil) -> LoomColorSpace {
        #if LOOM_PORTABLE
        return LoomRasterSpace.sRGB
        #else
        return space.model == .rgb ? space : fallback ?? LoomRasterSpace.sRGB
        #endif
    }

    static func mask(_ glyph: LoomPixelImage, rect: CGRect, pixelSize: CGSize, scale: CGFloat) -> ChatNeuralMask? {
        guard let (width, height) = LoomRuntimeLimits.bitmap(width: pixelSize.width, height: pixelSize.height, scale: 1, rounding: .towardZero),
              scale.isFinite, scale > 0, LoomRuntimeLimits.isSane(rect), !rect.isEmpty else { return nil }
        let target = CGRect(x: rect.minX * scale, y: CGFloat(height) - rect.maxY * scale, width: rect.width * scale, height: rect.height * scale)
        guard LoomRuntimeLimits.isSane(target) else { return nil }
        #if LOOM_PORTABLE
        var drawing = LoomPictureDrawing(size: CGSize(width: width, height: height))
        drawing.draw(glyph, in: target)
        var alpha: [UInt8] = []
        _ = drawing.image { bytes, w, h, stride in
            alpha.reserveCapacity(w * h)
            for y in 0 ..< h {
                for x in 0 ..< w { alpha.append(bytes[y * stride + x * 4 + 3]) }
            }
        }
        return ChatNeuralMask(width: width, height: height, bytes: alpha)
        #else
        guard let gray = LoomColorSpace(name: LoomColorSpace.linearGray) else { return nil }
        return MacPlatform.rasterRows(of: glyph, in: target, width: width, height: height, channels: 1, space: gray, alpha: .alphaOnly).flatMap {
            ChatNeuralMask(width: width, height: height, bytes: $0)
        }
        #endif
    }

    #if LOOM_PORTABLE
    static func pixels(of image: LoomPixelImage, space: LoomColorSpace) -> NeuralPixels? {
        guard LoomRuntimeLimits.bitmap(width: CGFloat(image.width), height: CGFloat(image.height), scale: 1) != nil else { return nil }
        func rgba(_ bytes: [UInt8], stride: Int) -> NeuralPixels? {
            var result = [UInt8]()
            result.reserveCapacity(image.width * image.height * 4)
            for y in 0 ..< image.height {
                for x in 0 ..< image.width {
                    let i = y * stride + x * 4
                    result.append(bytes[i + 2])
                    result.append(bytes[i + 1])
                    result.append(bytes[i])
                    result.append(bytes[i + 3])
                }
            }
            return NeuralPixels(bytes: result, width: image.width, height: image.height)
        }
        #if canImport(CoreGraphics)
        var drawing = LoomPictureDrawing(size: image.pixelSize)
        drawing.draw(image, in: drawing.bounds, quality: .none)
        var result: NeuralPixels?
        _ = drawing.image { bytes, _, _, stride in result = rgba(bytes, stride: stride) }
        return result
        #else
        return rgba(image.pixels, stride: image.bytesPerRow)
        #endif
    }

    static func image(_ pixels: NeuralPixels, space: LoomColorSpace) -> LoomPixelImage? {
        #if canImport(CoreGraphics)
        let drawing = LoomPictureDrawing(size: CGSize(width: pixels.width, height: pixels.height))
        return drawing.image { bytes, w, h, stride in
            for y in 0 ..< h {
                let offset = y * w * 4
                bytes.replaceSubrange(y * stride ..< y * stride + w * 4, with: pixels.bytes[offset ..< offset + w * 4])
            }
        }
        #else
        return LoomPixelImage(width: pixels.width, height: pixels.height, bytesPerRow: pixels.width * 4, pixels: pixels.bytes)
        #endif
    }
    #else
    static func pixels(of image: LoomPixelImage, space: LoomColorSpace) -> NeuralPixels? {
        PlatformImage(image).pixels(width: image.width, height: image.height, colorSpace: PlatformColorSpace(space)).flatMap {
            NeuralPixels(bytes: Array($0.premultipliedRGBA), width: image.width, height: image.height)
        }
    }

    static func image(_ pixels: NeuralPixels, space: LoomColorSpace) -> LoomPixelImage? {
        LoomBitmap.image(pixels.bytes, width: pixels.width, height: pixels.height, bytesPerRow: pixels.width * 4, space: space)
    }
    #endif
}

class ChatNeuralFrameDriver<Output> {
    let lock = NSLock()
    private(set) var size: CGSize = .zero
    private(set) var scale: CGFloat = 2
    var generation = 0
    private var timer: DispatchSourceTimer?
    var isRunning: Bool { timer != nil }
    private var pending: (output: Output, built: Int)?
    var show: ((Output) -> Void)?

    func configureGeometry(size: CGSize, scale: CGFloat) {
        guard size != self.size || scale != self.scale else { return }
        self.size = size
        self.scale = scale
        generation += 1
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
    private let started = PlatformClock.now - Double.random(in: 0 ... 10)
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
        return PlatformClock.now - started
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
        Self.queue.sync { draw(step: false, synced: true) }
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

    func configure(tint: ChatNeuralTint?, size: CGSize, scale: CGFloat) {
        lock.lock()
        if let tint {
            self.tint = tint
            generation += 1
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
        let tint = self.tint, scale = self.scale, mask = self.mask
        lock.unlock()
        guard let tint, size.width > 0, size.height > 0 else {
            return nil
        }
        let result = raster.render(frame, components: tint.components, srgb: tint.srgb, size: size, scale: scale, mask: mask)
        let output = ChatNeuralRasterOutput(image: result.pixels.flatMap { ChatNeuralBitmap.image($0, space: result.usesSRGB ? LoomRasterSpace.sRGB : tint.space) }, rect: result.rect)
        if synced {
            return output
        }
        deliver(output, built: built)
        return nil
    }
}

public class ChatNeuralSurface {
    public struct Frame {
        public let image: LoomPixelImage
        public let rect: CGRect
        public let scale: CGFloat
    }

    public private(set) var frame: Frame?
    public var onFrame: ((Frame?) -> Void)?
    fileprivate private(set) var size: CGSize = .zero
    fileprivate private(set) var scale: CGFloat = 2

    #if !LOOM_PORTABLE
    public let layer = SimpleLayer()
    let canvas = SimpleLayer()

    init() {
        layer.addSublayer(canvas)
    }
    #endif

    fileprivate func resize(to size: CGSize, scale: CGFloat, rect: CGRect?) {
        let resized = size != self.size || scale != self.scale
        self.size = size
        self.scale = scale
        #if !LOOM_PORTABLE
        canvas.contentsScale = scale
        #endif
        if resized, let rect { place(frame?.image, in: rect) }
    }

    fileprivate func present(_ image: LoomPixelImage?, in rect: CGRect) {
        #if !LOOM_PORTABLE
        canvas.contents = image
        #endif
        place(image, in: rect)
    }

    private func place(_ image: LoomPixelImage?, in rect: CGRect) {
        #if !LOOM_PORTABLE
        let y = layer.contentsAreFlipped() ? rect.minY : size.height - rect.maxY
        canvas.frame = CGRect(x: rect.minX, y: y, width: rect.width, height: rect.height)
        #endif
        guard image != nil || frame != nil else { return }
        frame = image.map { Frame(image: $0, rect: rect, scale: scale) }
        onFrame?(frame)
    }
}

public final class ChatNeuralActivitySurface: ChatNeuralSurface {
    private var centersInkOnResize: Bool
    private let driver = ChatNeuralDriver()
    private var color: LoomColor?
    private var space: LoomColorSpace?
    private var playing = false
    private lazy var windowWatch = PlatformWindowWatch([.occlusion]) { [weak self] _ in self?.updateTimer() }
    var isAnimating: Bool { driver.isRunning }

    public init(cloudSide: CGFloat? = nil) {
        centersInkOnResize = cloudSide != nil
        super.init()
        driver.setSide(cloudSide)
        driver.show = { [weak self] output in
            self?.show(output)
        }
    }

    private func show(_ output: ChatNeuralRasterOutput) {
        present(output.image, in: output.rect)
    }

    public func update(size: CGSize, scale: CGFloat, tint: LoomColor, space: LoomColorSpace) {
        let oldSize = self.size
        let changedColor = color != tint || self.space != space
        guard oldSize != size || self.scale != scale || changedColor else { return }
        color = tint
        self.space = space
        driver.configure(tint: changedColor ? ChatNeuralTint(tint, space: space) : nil, size: size, scale: scale)
        var boundsOfInk = frame?.rect
        if oldSize != size, let rect = boundsOfInk {
            if centersInkOnResize {
                boundsOfInk = rect.offsetBy(dx: (size.width - oldSize.width) / 2, dy: (size.height - oldSize.height) / 2)
            } else if rect.origin == .zero, rect.size == oldSize {
                boundsOfInk = CGRect(origin: .zero, size: size)
            }
        }
        resize(to: size, scale: scale, rect: boundsOfInk)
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

    public func morph(radius: CGFloat, mark: LoomPixelImage, markSize: CGSize, completion: @escaping () -> Void) {
        let badge = radius * 2
        let badgeOrigin = CGPoint(x: (size.width - badge) / 2, y: (size.height - badge) / 2)
        let rect = CGRect(x: badgeOrigin.x + round((badge - markSize.width) / 2), y: badgeOrigin.y + round((badge - markSize.height) / 2), width: markSize.width, height: markSize.height)
        let mask = ChatNeuralBitmap.mask(mark, rect: rect, pixelSize: CGSize(width: size.width * scale, height: size.height * scale), scale: scale)
        driver.beginMorph(radius: Float(radius), mask: mask)
        DispatchQueue.main.asyncAfter(deadline: .now() + ChatNeuralCloud.morphDuration, execute: completion)
    }

    private func updateTimer() {
        driver.updateTimer(running: playing && windowWatch.state.isVisible)
    }

    deinit {
        driver.stop()
    }
}

public final class ChatNeuralMosaicSurface: ChatNeuralSurface {
    private let driver: ChatNeuralMosaicDriver
    private let image: LoomPixelImage
    private var space: LoomColorSpace?

    public init(image: LoomPixelImage, radiusFactor: CGFloat = 0.46, tilesPerRadius: CGFloat = 8) {
        self.image = image
        driver = ChatNeuralMosaicDriver(radiusFactor: Float(radiusFactor), tilesPerRadius: Float(tilesPerRadius))
        super.init()
        driver.show = { [weak self] pixels in
            guard let self, let space = self.space else { return }
            self.present(pixels.flatMap { ChatNeuralBitmap.image($0, space: space) }, in: CGRect(origin: .zero, size: self.size))
        }
    }

    public func update(size: CGSize, scale: CGFloat, space: LoomColorSpace) {
        let target = ChatNeuralBitmap.target(space, fallback: self.space)
        if self.space != target {
            self.space = target
            driver.setSource(ChatNeuralBitmap.pixels(of: image, space: target))
        }
        driver.configure(size: size, scale: scale)
        resize(to: size, scale: scale, rect: CGRect(origin: .zero, size: size))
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
