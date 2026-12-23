import BoundedMemory
import CommonCrypto
import DocumentNative
import DocumentRecords
import Foundation
import IOSurface

struct DocumentIdentity {
    let request: Data
    let source: Data

    init(request: Data, source: Data? = nil) {
        self.request = request
        self.source = source ?? request
    }
}

final class DocumentPoison {
    private let lock = NSLock()
    private let file: URL?
    private var loaded: DocumentFailurePolicy?

    init(file: URL?) { self.file = file }

    private func withPolicy<T>(_ body: (inout DocumentFailurePolicy) -> T) -> T {
        lock.withLock {
            var policy = loaded ?? DocumentFailurePolicy(file: file)
            defer { loaded = policy }
            loaded = nil
            return body(&policy)
        }
    }

    func denies(_ identity: () -> DocumentIdentity?) -> Bool {
        guard withPolicy({ $0.hasAnyPoison }) else { return false }
        guard let identity = identity() else { return true }
        return withPolicy { $0.contains(identity.request) || $0.contains(identity.source) }
    }

    func record(_ key: Data) { withPolicy { $0.record(key) } }
}

extension DocumentRequest.Kind {
    private static let sharedSourceKinds: Set<DocumentNativeKind> = [.sizedImage, .favicon, .wallpaper, .preparedSVG, .boundedImage]

    func identity(_ data: Data, image: CGImage?) -> DocumentIdentity? {
        switch self {
        case .warmUp: return nil
        case .receivedPDF:
            return DocumentIdentity(request: DocumentDigest.bytes(data, prefix: "received-pdf"), source: DocumentDigest.bytes(data, prefix: "pdf"))
        case let .naturalPDF(page, includeText):
            let source = DocumentDigest.bytes(data, prefix: "pdf")
            return DocumentIdentity(request: DocumentDigest.bytes(source, prefix: "pdf-request:\(page):0:0" + (includeText ? "" : ":image")), source: source)
        case let .text(format, _):
            return DocumentIdentity(request: DocumentDigest.bytes(data, prefix: "text:\(format.rawValue)"), source: DocumentDigest.bytes(data, prefix: "text"))
        case let .native(kind):
            let content = kind.content(of: data), digest = DocumentDigest.bytes(content, prefix: "native:\(kind.rawValue)")
            guard let image else {
                return DocumentIdentity(request: digest, source: Self.sharedSourceKinds.contains(kind) ? DocumentDigest.bytes(content, prefix: "pdf") : nil)
            }
            return DocumentDigest.pixels(image, prefix: "native-pixels:\(image.width):\(image.height)").map {
                DocumentIdentity(request: DocumentDigest.bytes($0 + digest, prefix: "native:\(kind.rawValue)"))
            }
        case .recognize: return image.flatMap { DocumentDigest.pixels($0, prefix: "vision:\($0.width):\($0.height)") }.map { DocumentIdentity(request: $0) }
        case .liftSubject: return image.flatMap { DocumentDigest.pixels($0, prefix: "subject:\($0.width):\($0.height)") }.map { DocumentIdentity(request: $0) }
        }
    }
}

extension DocumentNativeKind {
    func content(of data: Data) -> Data {
        switch self {
        case .favicon, .sizedImage, .preparedSVG, .boundedImage:
            guard let input = DocumentWire.decode(DocumentFaviconInput.self, data: data), input.isValid else { return data }
            return input.data
        case .wallpaper:
            guard let input = DocumentWire.decode(DocumentWallpaperInput.self, data: data), input.isValid else { return data }
            return input.data
        case .contact, .passport, .phone: return data
        }
    }
}

enum DocumentDigest {
    private static func digest(prefix: String, update: (inout CC_SHA256_CTX) -> Bool) -> Data? {
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        let tag = Array(prefix.utf8CString)
        _ = CC_SHA256_Update(&context, tag, CC_LONG(tag.count))
        guard update(&context) else { return nil }
        var result = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = CC_SHA256_Final(&result, &context)
        return Data(result)
    }

    static func bytes(_ data: Data, prefix: String) -> Data {
        guard let result = digest(prefix: prefix, update: { document_digest_data(&$0, data as CFData) }) else { preconditionFailure("digest input exceeds CC_LONG") }
        return result
    }

    static func scratchBytes(_ image: CGImage) -> Int { IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, image.width * 4) * min(64, image.height) }

    static func pixels(_ image: CGImage, prefix: String) -> Data? {
        let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, image.width * 4)
        guard DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: row),
              let context = [min(64, image.height), 1].lazy.compactMap({ height in
                  CGContext(data: nil, width: image.width, height: height, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
              }).first(where: document_bitmap_ready) else { return nil }
        context.setBlendMode(.copy)
        return digest(prefix: prefix) { hash in
            for top in stride(from: 0, to: image.height, by: context.height) {
                guard document_bitmap_fill(context, 0) else { return false }
                context.draw(image, in: CGRect(x: 0, y: context.height - image.height + top, width: image.width, height: image.height))
                guard document_digest_bitmap(&hash, context, row * min(context.height, image.height - top)) else { return false }
            }
            return true
        }
    }
}
