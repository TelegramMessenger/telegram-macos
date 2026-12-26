import Foundation

public struct DocumentWallpaperInput: Codable {
    private enum CodingKeys: String, CodingKey { case data, size, pattern, render, density = "scale" }
    public let data: Data
    @DocumentCoded public private(set) var size: CGSize
    public let pattern: DocumentImagePreview?
    public let render: Bool
    private let density: Double
    public var scale: CGFloat { CGFloat(density) }

    public init(data: Data, size: CGSize, pattern: DocumentImagePreview?, render: Bool, scale: CGFloat = 1) {
        self.data = data
        self.size = size
        self.pattern = pattern
        self.render = render
        density = Double(scale)
    }

    public static let maximumDataBytes = 8 * 1024 * 1024

    public var isValid: Bool {
        !data.isEmpty && data.count <= Self.maximumDataBytes && scale.isFinite && scale >= 1 && scale <= 3 && size.width.isFinite && size.height.isFinite && size.width >= 1 && size.height >= 1 && size.width * scale <= 4096 && size.height * scale <= 4096 && (pattern?.isValid ?? true)
    }

    public func decompressedData(using inflate: (Data, Int) -> Data?) -> Data? {
        data.starts(with: [0x1f, 0x8b]) ? inflate(data, Self.maximumDataBytes) : data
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

    public static let maximumJSONBytes = 2 * 1024 * 1024

    public func jsonData() -> Data? { isValid ? try? JSONEncoder().encode(self) : nil }

    public static func decode(jsonObject value: Any) -> Self? {
        guard JSONSerialization.isValidJSONObject(value), let bytes = try? JSONSerialization.data(withJSONObject: value),
              bytes.count <= maximumJSONBytes, let decoded = try? JSONDecoder().decode(Self.self, from: bytes), decoded.isValid else { return nil }
        return decoded
    }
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
