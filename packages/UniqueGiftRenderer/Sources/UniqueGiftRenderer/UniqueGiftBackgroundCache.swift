import Foundation

public struct UniqueGiftBackgroundRequest<Space: Hashable>: Hashable {
    public let geometry: UniqueGiftBackgroundGeometry
    public let colors: UniqueGiftColors
    public let glyphId: Int64?
    public let scale: CGFloat
    public let colorSpace: Space

    public init(geometry: UniqueGiftBackgroundGeometry, colors: UniqueGiftColors, glyphId: Int64?, scale: CGFloat, renderSpace: Space) {
        (self.geometry, self.colors, self.glyphId) = (geometry, colors, glyphId)
        (self.scale, self.colorSpace) = (scale, renderSpace)
    }

    var placeholder: Self? {
        guard glyphId != nil else { return nil }
        return Self(geometry: geometry, colors: colors, glyphId: nil, scale: scale, renderSpace: colorSpace)
    }
}

extension UniqueGiftImageCache {
    public func background<Space>(for key: Key, byteCost: (Image) -> Int, render: () -> Image?) -> Image? where Key == UniqueGiftBackgroundRequest<Space> {
        if let image = cachedImage(for: key) { return image }
        guard let image = render() else { return nil }
        storeBackground(image, for: key, cost: byteCost(image))
        return image
    }

    public func storeBackground<Space>(_ image: Image, for key: Key, cost: Int) where Key == UniqueGiftBackgroundRequest<Space> {
        store(image, for: key, cost: cost, replacing: key.placeholder)
    }
}
