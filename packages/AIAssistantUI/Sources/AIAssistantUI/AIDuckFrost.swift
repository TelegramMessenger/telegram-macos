import Foundation
import LoomCore; import LoomUI

final class AIDuckFrost {
    static let erosion: CGFloat = 3
    static let threshold: CGFloat = 0.12
    static let imagePrefix = "duck-frost:"

    private static let maskQueue = DispatchQueue(label: "telegram.ai-duck.frost-mask", qos: .userInitiated)

    var stillSource: (AIDuckStyle, AIDuckPose) -> LoomPixelImage? = { style, pose in
        return AIDuckRigStore.shared.still(style, pose)
    }
    var onChange: (() -> Void)?

    let size: CGSize
    private var applied: String?
    private(set) var pending: String?
    private var ready: (request: String, mask: LoomPixelImage?)?
    private var generation: UInt64 = 0
    private var last: (style: AIDuckStyle, pose: AIDuckPose, mirrored: Bool)?
    private var observer: NSObjectProtocol?
    private(set) var mask: LoomPixelImage?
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

    private func apply(_ mask: LoomPixelImage, request: String) {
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

    func image(named name: String) -> LoomPixelImage? {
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

    private func requestMask(_ still: LoomPixelImage, request: String, size: CGSize, mirrored: Bool) {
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

    static func mirrored(_ mask: LoomPixelImage) -> LoomPixelImage? {
        picture(mask, mirrored: true).image()
    }

    private static func picture(_ image: LoomPixelImage, mirrored: Bool = false) -> LoomPictureDrawing {
        var picture = LoomPictureDrawing(size: image.pixelSize, space: image.colorSpace ?? LoomColorSpace(name: LoomColorSpace.sRGB))
        if mirrored { picture.mirror(horizontally: true) }
        picture.draw(image, in: picture.bounds, quality: .none, blend: .copy)
        return picture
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
        var output = [UInt8](repeating: 0, count: width * height)
        guard width > 2 * reach, height > 2 * reach else {
            return output
        }
        let lanes = (width + 15) / 16, inside = reach ..< height - reach
        var low = [SIMD16<UInt8>](repeating: SIMD16(repeating: 255), count: lanes * height)
        var row = values, packed: [SIMD16<UInt8>] = [], reached = 0
        for dy in stride(from: reach, through: 0, by: -1) {
            if packed.isEmpty || reached < spans[dy] {
                while reached < spans[dy] {
                    let step = min(spans[dy] - reached, 2 * reached + 1)
                    row = narrowed(row, width: width, by: step)
                    reached += step
                }
                packed = pack(row, width: width, height: height, lanes: lanes)
            }
            for index in inside.lowerBound * lanes ..< inside.upperBound * lanes {
                low[index] = lowest(low[index], packed[index - dy * lanes], packed[index + dy * lanes])
            }
        }
        for y in inside {
            for lane in 0 ..< lanes {
                let values = low[y * lanes + lane], start = lane * 16
                for x in start ..< min(start + 16, width) {
                    output[y * width + x] = values[x - start]
                }
            }
        }
        return output
    }

    private static func lowest(_ a: SIMD16<UInt8>, _ b: SIMD16<UInt8>, _ c: SIMD16<UInt8>) -> SIMD16<UInt8> {
        let low = a.replacing(with: b, where: b .< a)
        return low.replacing(with: c, where: c .< low)
    }

    private static func narrowed(_ values: [UInt8], width: Int, by step: Int) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: values.count)
        for start in stride(from: 0, to: values.count, by: width) {
            for index in start + step ..< start + width - step {
                result[index] = min(values[index - step], values[index], values[index + step])
            }
        }
        return result
    }

    private static func pack(_ values: [UInt8], width: Int, height: Int, lanes: Int) -> [SIMD16<UInt8>] {
        var result = [SIMD16<UInt8>](repeating: .zero, count: lanes * height)
        for y in 0 ..< height {
            for lane in 0 ..< lanes {
                let start = y * width + lane * 16
                var part = SIMD16<UInt8>.zero
                for place in 0 ..< min(16, width - lane * 16) {
                    part[place] = values[start + place]
                }
                result[y * lanes + lane] = part
            }
        }
        return result
    }

    static func mask(_ still: LoomPixelImage, size: CGSize, mirrored: Bool = false) -> LoomPixelImage? {
        guard size.width > 0 else {
            return nil
        }
        let radius = erosion * CGFloat(still.width) / size.width
        let scale = 8 / (1 - threshold)
        let lookup = (0 ..< 256).map { value in
            UInt8((min(max((CGFloat(value) / 255 - threshold) * scale, 0), 1) * 255).rounded())
        }
        return picture(still, mirrored: mirrored).image { pixels, width, height, row in
            var solid = [UInt8](repeating: 0, count: width * height)
            for y in 0 ..< height {
                for x in 0 ..< width {
                    solid[y * width + x] = lookup[Int(pixels[y * row + x * 4 + 3])]
                }
            }
            let eroded = erode(solid, width: width, height: height, radius: radius)
            pixels = [UInt8](repeating: 0, count: pixels.count)
            for y in 0 ..< height {
                for x in 0 ..< width {
                    pixels[y * row + x * 4 + 3] = eroded[y * width + x]
                }
            }
        }
    }
}

final class AIDuckImages: LoomImageSource {
    private let prefix: String
    private let image: (String) -> LoomPixelImage?
    private let fallback: LoomImageSource?

    init(prefix: String, image: @escaping (String) -> LoomPixelImage?, fallback: LoomImageSource? = nil) {
        self.prefix = prefix
        self.image = image
        self.fallback = fallback
    }

    func handles(_ name: String) -> Bool {
        return name.hasPrefix(prefix) || fallback?.handles(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        return fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(prefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        update(image(name), false)
        return nil
    }
}
