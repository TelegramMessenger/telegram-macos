import Cocoa

public final class InlineStickerItemLayer: CALayer {
    public struct Key: Hashable {
        public var id: Int64
        public var index: Int
        public var color: NSColor? = nil
        public init(id: Int64, index: Int, color: NSColor? = nil) {
            self.id = id
            self.index = index
            self.color = color
        }
    }
}
import Cocoa

public struct InlineStickerKeyCollection {
    @usableFromInline var keys: [InlineStickerItemLayer.Key] = []
    @usableFromInline var isSequential = true
    @usableFromInline var firstIndex = 0

    @inlinable public init() {
    }

    @inlinable public mutating func append(_ key: InlineStickerItemLayer.Key) {
        if keys.isEmpty {
            firstIndex = key.index
        } else if isSequential {
            let (offset, overflow) = key.index.subtractingReportingOverflow(firstIndex)
            isSequential = !overflow && offset == keys.count
        }
        keys.append(key)
    }

    @inlinable public func contains(_ key: InlineStickerItemLayer.Key) -> Bool {
        guard isSequential else {
            return keys.contains(key)
        }
        let (offset, overflow) = key.index.subtractingReportingOverflow(firstIndex)
        return !overflow && offset >= 0 && offset < keys.count && keys[offset] == key
    }
}

@inline(never) func bindCurrentRows(_ row: LayerRows, _ keys: [InlineStickerItemLayer.Key]) {
        var validIds = InlineStickerKeyCollection()
        for id in keys {
            validIds.append(id)
            row.ensureLayer(id)
        }
        var removeKeys: [InlineStickerItemLayer.Key] = []
        for (key, itemLayer) in row.inlineStickerItemViews {
            if !validIds.contains(key) {
                removeKeys.append(key)
                itemLayer.removeFromSuperlayer()
            }
        }
        for key in removeKeys {
            row.inlineStickerItemViews.removeValue(forKey: key)
        }
}
final class CurrentRows: LayerRows {
    override func bind(_ keys: [InlineStickerItemLayer.Key]) { bindCurrentRows(self, keys) }
}
@inline(never) func bindReferenceRows(_ row: LayerRows, _ keys: [InlineStickerItemLayer.Key]) {
        var validIds: [InlineStickerItemLayer.Key] = []
        for id in keys {
            validIds.append(id)
            row.ensureLayer(id)
        }
        var removeKeys: [InlineStickerItemLayer.Key] = []
        for (key, itemLayer) in row.inlineStickerItemViews {
            if !validIds.contains(key) {
                removeKeys.append(key)
                itemLayer.removeFromSuperlayer()
            }
        }
        for key in removeKeys {
            row.inlineStickerItemViews.removeValue(forKey: key)
        }

}
final class ReferenceRows: LayerRows {
    override func bind(_ keys: [InlineStickerItemLayer.Key]) { bindReferenceRows(self, keys) }
}
