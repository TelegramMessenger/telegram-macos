import Foundation
import LoomCore

package struct StoryCollageFraming: Codable, Equatable {
    package var zoom: CGFloat, offset: CGPoint

    package init(zoom: CGFloat = 1, offset: CGPoint = .zero) { (self.zoom, self.offset) = (zoom, offset) }
    package var values: [Value] { [.double(zoom), .double(offset.x), .double(offset.y)] }

    package func constrained(imageSize: CGSize, in viewport: CGSize) -> Self {
        guard imageSize.width > 0, imageSize.height > 0, viewport.width > 0, viewport.height > 0 else { return .init() }
        let zoom = zoom.isFinite ? min(4, max(1, zoom)) : 1
        let size = Self.scaledSize(imageSize, in: viewport, zoom: zoom)
        let limitX = max(0, (size.width / viewport.width - 1) / 2)
        let limitY = max(0, (size.height / viewport.height - 1) / 2)
        return .init(zoom: zoom, offset: CGPoint(x: offset.x.isFinite ? min(limitX, max(-limitX, offset.x)) : 0,
                                                 y: offset.y.isFinite ? min(limitY, max(-limitY, offset.y)) : 0))
    }

    package func moved(by delta: CGPoint, scale: CGFloat, anchor: CGPoint, imageSize: CGSize, in viewport: CGSize) -> Self {
        let old = constrained(imageSize: imageSize, in: viewport)
        let zoom = min(4, max(1, old.zoom * scale))
        let factor = zoom / old.zoom
        let x = anchor.x + (old.offset.x - anchor.x) * factor + delta.x, y = anchor.y + (old.offset.y - anchor.y) * factor + delta.y
        return Self(zoom: zoom, offset: CGPoint(x: x, y: y)).constrained(imageSize: imageSize, in: viewport)
    }

    package func imageFrame(size: CGSize, in bounds: CGRect, topDown: Bool) -> CGRect {
        guard size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let framing = constrained(imageSize: size, in: bounds.size)
        let display = Self.scaledSize(size, in: bounds.size, zoom: framing.zoom)
        return CGRect(x: bounds.midX - display.width / 2 + framing.offset.x * bounds.width,
                      y: bounds.midY - display.height / 2 + framing.offset.y * bounds.height * (topDown ? 1 : -1),
                      width: display.width, height: display.height)
    }

    private static func scaledSize(_ size: CGSize, in viewport: CGSize, zoom: CGFloat) -> CGSize {
        let scale = max(viewport.width / size.width, viewport.height / size.height) * zoom
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

package struct StoryPhotoCollage {
    package static let defaultRows = [2, 2]
    package let rows: [Int]

    package init(rows: [Int]) { self.rows = rows }
    package init(rowsKey: String) { rows = rowsKey.split(separator: "-").compactMap { Int($0) } }

    package var count: Int { rows.reduce(0, +) }

    package func holds(_ tiles: Int) -> Bool { (1...3).contains(rows.count) && rows.allSatisfy { (1...3).contains($0) } && count == tiles && count <= 6 }

    package func frames(in bounds: CGRect) -> [CGRect] {
        return rows.enumerated().flatMap { row, columns in
            let height = bounds.height / CGFloat(rows.count)
            let width = bounds.width / CGFloat(columns)
            return (0 ..< columns).map { column in
                CGRect(x: bounds.minX + CGFloat(column) * width, y: bounds.minY + CGFloat(row) * height, width: width, height: height)
            }
        }
    }

    package func guides(filled: Int, trim: Int?, dragTarget: Int?, framing: StoryCollageFraming? = nil) -> Value {
        .record(["rows": .list(rows.map { .int($0) }), "count": .int(filled),
                 "trim": trim.map { .int($0) } ?? .null, "dragTarget": dragTarget.map { .int($0) } ?? .null, "framing": framing.map { .list($0.values) } ?? .null])
    }

    package static func state(filling collage: Self?, tiles: Int, finished: Self?) -> [String: Value] {
        ["hasCollage": .bool(collage != nil), "collageIsEditorMode": .bool(finished != nil), "collageTotalCount": .int(collage?.count ?? 0),
         "hasCollageTiles": .bool(tiles > 0), "collageTileCount": .int(tiles), "collageRows": .list(((finished ?? collage)?.rows ?? defaultRows).map { .int($0) })]
    }
}
