import Foundation
import PlatformServices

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

extension MemoryCache {
    public func background<Space>(for key: Key, byteCost: (Value) -> Int, render: () -> Value?) -> Value? where Key == UniqueGiftBackgroundRequest<Space> {
        if let image = value(forKey: key) { return image }
        guard let image = render() else { return nil }
        storeBackground(image, for: key, cost: byteCost(image))
        return image
    }

    public func storeBackground<Space>(_ image: Value, for key: Key, cost: Int) where Key == UniqueGiftBackgroundRequest<Space> {
        insert(image, forKey: key, cost: cost, replacing: key.placeholder)
    }
}
