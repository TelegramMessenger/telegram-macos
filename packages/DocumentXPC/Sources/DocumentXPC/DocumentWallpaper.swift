import AppKit

public struct DocumentWallpaperInput: Codable {
    public let data: Data
    public let size: CGSize
    public let pattern: DocumentImagePreview?
    public let render: Bool
    public let scale: CGFloat

    public init(data: Data, size: CGSize, pattern: DocumentImagePreview?, render: Bool, scale: CGFloat = 1) {
        self.data = data
        self.size = size
        self.pattern = pattern
        self.render = render
        self.scale = scale
    }

    public var isValid: Bool {
        !data.isEmpty && data.count <= 8 * 1024 * 1024 && scale.isFinite && scale >= 1 && scale <= 3 && size.width.isFinite && size.height.isFinite && size.width >= 1 && size.height >= 1 && size.width * scale <= 4096 && size.height * scale <= 4096 && (pattern?.isValid ?? true)
    }
}

public struct DocumentWallpaperMetadata: Codable {
    public struct Size: Codable { public let w: Double; public let h: Double }
    public struct Point: Codable { public let x: Double; public let y: Double }
    public struct Rect: Codable { public let x: Double; public let y: Double; public let w: Double; public let h: Double }
    public struct Slot: Codable { public let i: Int; public let pixel: Rect }
    public let version: Int
    public let imageSize: Size
    public let scale: Double
    public let offset: Point
    public let slots: [Slot]
    public let neatSpot: Int

    public var isValid: Bool {
        guard version == 1, imageSize.w.isFinite, imageSize.h.isFinite, imageSize.w >= 1, imageSize.h >= 1, imageSize.w <= 8192, imageSize.h <= 8192,
              scale.isFinite, scale > 0, scale <= 8192, offset.x.isFinite, offset.y.isFinite, abs(offset.x) <= 1_000_000, abs(offset.y) <= 1_000_000,
              !slots.isEmpty, slots.count <= 4096, slots.indices.contains(neatSpot) else { return false }
        return slots.enumerated().allSatisfy { index, slot in
            slot.i == index && [slot.pixel.x, slot.pixel.y, slot.pixel.w, slot.pixel.h].allSatisfy { $0.isFinite && abs($0) <= 1_000_000 } && slot.pixel.w >= 0 && slot.pixel.h >= 0
        }
    }

    public func jsonData() -> Data? { isValid ? try? JSONEncoder().encode(self) : nil }
}

public struct DocumentWallpaperResult: Codable {
    public let image: DocumentImagePreview?
    public let metadata: DocumentWallpaperMetadata?

    public init(image: DocumentImagePreview?, metadata: DocumentWallpaperMetadata?) {
        self.image = image
        self.metadata = metadata
    }

    public var isValid: Bool { (image?.isValid ?? true) && (metadata?.isValid ?? true) }
}

extension DocumentClient {
    @discardableResult
    public func preparedSVG(data: Data, size: CGSize, scale: CGFloat, completion: @escaping (DocumentImagePreview?) -> Void) -> DocumentCancellation {
        let input = DocumentFaviconInput(data: data, size: size, scale: scale, allowSVG: true)
        return parseNative(data: DocumentWire.encode(input) ?? Data(), kind: DocumentNativeKind.preparedSVG.rawValue, validate: { DocumentWire.decode(DocumentImagePreview.self, data: $0)?.isValid == true }) { reply in
            completion(DocumentWire.decode(DocumentImagePreview.self, data: reply))
        }
    }

    @discardableResult
    public func wallpaperSVG(data: Data, size: CGSize, pattern: DocumentImagePreview? = nil, render: Bool = true, scale: CGFloat = 1, completion: @escaping (DocumentWallpaperResult?) -> Void) -> DocumentCancellation {
        let input = DocumentWallpaperInput(data: data, size: size, pattern: pattern, render: render, scale: scale)
        guard input.isValid, let bytes = DocumentWire.encode(input) else {
            let cancellation = DocumentCancellation()
            DispatchQueue.global(qos: .userInitiated).async { if !cancellation.isCancelled { completion(nil) } }
            return cancellation
        }
        return parseNative(data: bytes, kind: DocumentNativeKind.wallpaper.rawValue, validate: { DocumentWire.decode(DocumentWallpaperResult.self, data: $0)?.isValid == true }) { reply in
            let result = DocumentWire.decode(DocumentWallpaperResult.self, data: reply)
            completion(result?.isValid == true ? result : nil)
        }
    }
}
