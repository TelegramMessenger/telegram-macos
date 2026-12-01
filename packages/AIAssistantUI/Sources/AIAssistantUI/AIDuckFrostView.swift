import AppKit

final class AIDuckFrostView: NSVisualEffectView {
    static let erosion: CGFloat = 3
    static let threshold: CGFloat = 0.12

    private static let maskQueue = DispatchQueue(label: "telegram.ai-duck.frost-mask", qos: .userInitiated)

    var stillSource: (AIDuckStyle, AIDuckPose) -> CGImage? = { style, pose in
        return AIDuckRigStore.shared.still(style, pose)
    }

    private var applied: String?
    private var appliedMask: (base: String, mirrored: Bool, image: CGImage)?
    private(set) var pending: String?
    private var ready: (request: String, mask: NSImage?)?
    private var generation: UInt64 = 0
    private var last: (style: AIDuckStyle, pose: AIDuckPose, mirrored: Bool)?
    private var observer: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        isHidden = true
        setAccessibilityElement(false)
        observer = NotificationCenter.default.addObserver(forName: AIDuckRigStore.stillsChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, let last = self.last else {
                return
            }
            self.update(style: last.style, pose: last.pose, mirrored: last.mirrored)
        }
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        observer.map(NotificationCenter.default.removeObserver)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    static func usesFrost(_ style: AIDuckStyle) -> Bool {
        return style != .yellow
    }

    func update(style: AIDuckStyle, pose: AIDuckPose, mirrored: Bool) {
        last = (style, pose, mirrored)
        guard AIDuckFrostView.usesFrost(style), bounds.width > 0, bounds.height > 0 else {
            cancelPendingMask()
            isHidden = true
            return
        }
        let size = bounds.size
        let suffix = (mirrored ? "-mirrored" : "") + "@\(size.width)x\(size.height)"
        let exactRequest = pose.key(style) + suffix
        if applied == exactRequest {
            cancelPendingMask()
            isHidden = false
            return
        }
        let exact = stillSource(style, pose)
        guard let still = exact ?? stillSource(style, .rest) else {
            cancelPendingMask()
            isHidden = true
            return
        }
        let request = exact == nil ? AIDuckPose.rest.key(style) + suffix : exactRequest
        let base = (exact == nil ? AIDuckPose.rest.key(style) : pose.key(style)) + "@\(size.width)x\(size.height)"
        if let ready = self.ready, ready.request == request {
            self.ready = nil
            guard let mask = ready.mask else {
                isHidden = true
                return
            }
            maskImage = mask
            applied = request
            appliedMask = mask.cgImage(forProposedRect: nil, context: nil, hints: nil).map { (base, mirrored, $0) }
            isHidden = false
            return
        }
        if applied != request, let current = appliedMask, current.base == base, current.mirrored != mirrored, let flipped = AIDuckFrostView.flipped(current.image) {
            cancelPendingMask()
            maskImage = NSImage(cgImage: flipped, size: size)
            applied = request
            appliedMask = (base, mirrored, flipped)
            isHidden = false
            return
        }
        if applied != request {
            requestMask(still, request: request, size: size, mirrored: mirrored)
        } else {
            cancelPendingMask()
        }
        isHidden = applied == nil
    }

    private func cancelPendingMask() {
        if pending != nil {
            pending = nil
            generation &+= 1
        }
        ready = nil
    }

    private func requestMask(_ still: CGImage, request: String, size: NSSize, mirrored: Bool) {
        guard pending != request else {
            return
        }
        pending = request
        ready = nil
        generation &+= 1
        let token = generation
        AIDuckFrostView.maskQueue.async { [weak self] in
            let mask = AIDuckFrostView.mask(still, size: size, mirrored: mirrored)
            DispatchQueue.main.async {
                guard let self, self.generation == token else {
                    return
                }
                self.pending = nil
                self.ready = (request, mask)
                if let last = self.last {
                    self.update(style: last.style, pose: last.pose, mirrored: last.mirrored)
                }
            }
        }
    }

    static func flipped(_ image: CGImage) -> CGImage? {
        guard let space = image.colorSpace, let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        context.setBlendMode(.copy)
        context.translateBy(x: CGFloat(image.width), y: 0)
        context.scaleBy(x: -1, y: 1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }

    static func alpha(of image: CGImage) -> [UInt8]? {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
                return false
            }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else {
            return nil
        }
        return (0 ..< width * height).map { pixels[$0 * 4 + 3] }
    }

    static func erode(_ values: [UInt8], width: Int, height: Int, radius: CGFloat) -> [UInt8] {
        let reach = Int(radius.rounded(.down))
        guard reach > 0 else {
            return values
        }
        var spans = [Int](repeating: 0, count: reach + 1)
        for dy in 0 ... reach {
            spans[dy] = Int((max(0, radius * radius - CGFloat(dy * dy))).squareRoot().rounded(.down))
        }
        var rows: [[UInt8]] = []
        for span in Set(spans).sorted() {
            var row = [UInt8](repeating: 0, count: width * height)
            for y in 0 ..< height {
                let base = y * width
                for x in 0 ..< width {
                    var low: UInt8 = 255
                    let from = x - span
                    let to = x + span
                    if from < 0 || to >= width {
                        low = 0
                    } else {
                        for index in from ... to where values[base + index] < low {
                            low = values[base + index]
                        }
                    }
                    row[base + x] = low
                }
            }
            while rows.count <= span {
                rows.append([])
            }
            rows[span] = row
        }
        var output = [UInt8](repeating: 0, count: width * height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                var low: UInt8 = 255
                for dy in -reach ... reach {
                    let row = y + dy
                    guard row >= 0, row < height else {
                        low = 0
                        break
                    }
                    let value = rows[spans[abs(dy)]][row * width + x]
                    if value < low {
                        low = value
                    }
                }
                output[y * width + x] = low
            }
        }
        return output
    }

    static func mask(_ still: CGImage, size: NSSize, mirrored: Bool = false) -> NSImage? {
        guard size.width > 0, let source = alpha(of: still) else {
            return nil
        }
        let width = still.width
        let height = still.height
        let pixelsPerPoint = CGFloat(width) / size.width
        let scale = 8 / (1 - threshold)
        var lookup = [UInt8](repeating: 0, count: 256)
        for value in 0 ..< 256 {
            let level = min(max((CGFloat(value) / 255 - threshold) * scale, 0), 1)
            lookup[value] = UInt8((level * 255).rounded())
        }
        let solid = source.map { lookup[Int($0)] }
        let eroded = erode(solid, width: width, height: height, radius: erosion * pixelsPerPoint)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let from = mirrored ? width - 1 - x : x
                pixels[(y * width + x) * 4 + 3] = eroded[y * width + from]
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB), let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            return nil
        }
        return NSImage(cgImage: image, size: size)
    }
}
