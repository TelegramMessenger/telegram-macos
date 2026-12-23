import Foundation
import CoreGraphics
import LoomUI

final class AIDuckFrost {
    static let erosion: CGFloat = 3
    static let threshold: CGFloat = 0.12
    static let imagePrefix = "duck-frost:"

    private static let maskQueue = DispatchQueue(label: "telegram.ai-duck.frost-mask", qos: .userInitiated)

    var stillSource: (AIDuckStyle, AIDuckPose) -> CGImage? = { style, pose in
        return AIDuckRigStore.shared.still(style, pose)
    }
    var onChange: (() -> Void)?

    let size: CGSize
    private var applied: String?
    private(set) var pending: String?
    private var ready: (request: String, mask: CGImage?)?
    private var generation: UInt64 = 0
    private var last: (style: AIDuckStyle, pose: AIDuckPose, mirrored: Bool)?
    private var observer: NSObjectProtocol?
    private(set) var mask: CGImage?
    private(set) var imageName = ""
    var isHidden = true {
        didSet {
            publish()
        }
    }

    init(size: CGSize) {
        self.size = size
        observer = NotificationCenter.default.addObserver(forName: AIDuckRigStore.stillsChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, let last = self.last else {
                return
            }
            self.update(style: last.style, pose: last.pose, mirrored: last.mirrored)
        }
    }

    deinit {
        observer.map(NotificationCenter.default.removeObserver)
    }

    private func apply(_ mask: CGImage, request: String) {
        self.mask = mask
        applied = request
        publish()
    }

    private func publish() {
        let name = isHidden || mask == nil ? "" : AIDuckFrost.imagePrefix + (applied ?? "")
        guard name != imageName else {
            return
        }
        imageName = name
        onChange?()
    }

    func image(named name: String) -> CGImage? {
        return name == imageName && !name.isEmpty ? mask : nil
    }

    static func usesFrost(_ style: AIDuckStyle) -> Bool {
        return style != .yellow
    }

    func update(style: AIDuckStyle, pose: AIDuckPose, mirrored: Bool) {
        last = (style, pose, mirrored)
        guard AIDuckFrost.usesFrost(style), size.width > 0, size.height > 0 else {
            cancelPendingMask()
            isHidden = true
            return
        }
        let suffix = "@\(size.width)x\(size.height)"
        let direction = mirrored ? "-mirrored" : ""
        let key = pose.key(style)
        if applied == key + direction + suffix {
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
        let base = exact == nil ? AIDuckPose.rest.key(style) : key
        let request = base + direction + suffix
        if let ready = self.ready, ready.request == request {
            self.ready = nil
            guard let mask = ready.mask else {
                isHidden = true
                return
            }
            apply(mask, request: request)
            isHidden = false
            return
        }
        if applied == base + (mirrored ? "" : "-mirrored") + suffix,
           let current = mask,
           let flipped = AIDuckFrost.mirrored(current) {
            cancelPendingMask()
            apply(flipped, request: request)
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

    private func requestMask(_ still: CGImage, request: String, size: CGSize, mirrored: Bool) {
        guard pending != request else {
            return
        }
        pending = request
        ready = nil
        generation &+= 1
        let token = generation
        AIDuckFrost.maskQueue.async { [weak self] in
            let mask = AIDuckFrost.mask(still, size: size, mirrored: mirrored)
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

    static func mirrored(_ mask: CGImage) -> CGImage? {
        let width = mask.width
        let height = mask.height
        let row = mask.bytesPerRow
        guard mask.bitsPerPixel == 32, row >= width * 4, let data = mask.dataProvider?.data as Data?, data.count >= row * height else {
            return nil
        }
        let source = [UInt8](data)
        var pixels = [UInt8](repeating: 0, count: row * height)
        for y in 0 ..< height {
            let base = y * row
            for x in 0 ..< width {
                let to = base + x * 4
                let from = base + (width - 1 - x) * 4
                pixels[to] = source[from]
                pixels[to + 1] = source[from + 1]
                pixels[to + 2] = source[from + 2]
                pixels[to + 3] = source[from + 3]
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData), let space = mask.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        return CGImage(width: width, height: height, bitsPerComponent: mask.bitsPerComponent, bitsPerPixel: 32, bytesPerRow: row, space: space, bitmapInfo: mask.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func alpha(of image: CGImage) -> [UInt8]? {
        let width = image.width
        let height = image.height
        guard let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = context.makeImage()?.dataProvider?.data.map({ Array($0 as Data) }), pixels.count >= width * height * 4 else {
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

    static func mask(_ still: CGImage, size: CGSize, mirrored: Bool = false) -> CGImage? {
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
        guard let provider = CGDataProvider(data: Data(pixels) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

final class AIDuckImages: LoomImageSource {
    private let prefix: String
    private let image: (String) -> CGImage?
    private let fallback: LoomImageSource?

    init(prefix: String, image: @escaping (String) -> CGImage?, fallback: LoomImageSource? = nil) {
        self.prefix = prefix
        self.image = image
        self.fallback = fallback
    }

    func handles(_ name: String) -> Bool {
        return name.hasPrefix(prefix) || fallback?.handles(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        return fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(prefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        update(image(name), false)
        return nil
    }
}
