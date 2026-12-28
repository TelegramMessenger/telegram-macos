import Foundation
import LoomCore; import LoomUI
import TelegramRust
import TelegramUtils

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

    private static func appendU32(_ value: Int, to out: inout [UInt8]) {
        let word = UInt32(truncatingIfNeeded: value)
        out.append(contentsOf: [UInt8(truncatingIfNeeded: word), UInt8(truncatingIfNeeded: word >> 8), UInt8(truncatingIfNeeded: word >> 16), UInt8(truncatingIfNeeded: word >> 24)])
    }

    private static func appendF64(_ value: Double, to out: inout [UInt8]) {
        let bits = value.bitPattern
        for shift in stride(from: 0, to: 64, by: 8) { out.append(UInt8(truncatingIfNeeded: bits >> shift)) }
    }

    static func erode(_ values: [UInt8], width: Int, height: Int, radius: CGFloat) -> [UInt8] {
        guard width > 0, height > 0, values.count == width * height else { return values }
        var input = [UInt8]()
        input.reserveCapacity(16 + values.count)
        appendU32(width, to: &input)
        appendU32(height, to: &input)
        appendF64(Double(radius), to: &input)
        input.append(contentsOf: values)
        var output = [UInt8](repeating: 0, count: values.count)
        guard telegram_frost_eroded(0, input, input.count, &output, output.count) == TELEGRAM_RUST_DONE else { return values }
        return output
    }

    static func mask(_ still: LoomPixelImage, size: CGSize, mirrored: Bool = false) -> LoomPixelImage? {
        guard size.width > 0 else {
            return nil
        }
        let radius = erosion * CGFloat(still.width) / size.width
        return picture(still, mirrored: mirrored).image { pixels, width, height, row in
            var input = [UInt8]()
            input.reserveCapacity(20 + pixels.count)
            appendU32(width, to: &input)
            appendU32(height, to: &input)
            appendU32(row, to: &input)
            appendF64(Double(radius), to: &input)
            input.append(contentsOf: pixels)
            var output = [UInt8](repeating: 0, count: row * height)
            if telegram_frost_mask(0, input, input.count, &output, output.count) == TELEGRAM_RUST_DONE {
                pixels = output
            }
        }
    }
}

final class AIDuckImages: LoomLayeredImageSource {
    private let prefix: String
    private let image: (String) -> LoomPixelImage?
    let fallback: LoomImageSource?

    init(prefix: String, image: @escaping (String) -> LoomPixelImage?, fallback: LoomImageSource? = nil) {
        self.prefix = prefix
        self.image = image
        self.fallback = fallback
    }

    func owns(_ name: String) -> Bool { name.hasPrefix(prefix) }

    func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        update(image(name), false)
        return nil
    }
}
