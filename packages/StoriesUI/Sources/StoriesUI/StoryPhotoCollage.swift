import CoreGraphics
import Foundation
import ImageIO

struct StoryCollageFraming: Codable, Equatable {
    var zoom: CGFloat = 1
    var offset: CGPoint = .zero

    func constrained(imageSize: CGSize, in viewport: CGSize) -> Self {
        guard imageSize.width > 0, imageSize.height > 0, viewport.width > 0, viewport.height > 0 else { return .init() }
        let zoom = zoom.isFinite ? min(4, max(1, zoom)) : 1
        let size = Self.scaledSize(imageSize, in: viewport, zoom: zoom)
        let limitX = max(0, (size.width / viewport.width - 1) / 2)
        let limitY = max(0, (size.height / viewport.height - 1) / 2)
        return .init(zoom: zoom, offset: CGPoint(x: offset.x.isFinite ? min(limitX, max(-limitX, offset.x)) : 0,
                                                 y: offset.y.isFinite ? min(limitY, max(-limitY, offset.y)) : 0))
    }

    func imageFrame(size: CGSize, in bounds: CGRect, topDown: Bool) -> CGRect {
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

struct StoryPhotoCollage {
    static let defaultRows = [2, 2]
    let rows: [Int]

    var count: Int {
        return rows.reduce(0, +)
    }

    func frames(in bounds: CGRect) -> [CGRect] {
        return rows.enumerated().flatMap { row, columns in
            let height = bounds.height / CGFloat(rows.count)
            let width = bounds.width / CGFloat(columns)
            return (0 ..< columns).map { column in
                CGRect(x: bounds.minX + CGFloat(column) * width, y: bounds.minY + CGFloat(row) * height, width: width, height: height)
            }
        }
    }

    func dividers(for tiles: [CGRect], in bounds: CGRect) -> CGPath {
        let path = CGMutablePath()
        for tile in tiles {
            if tile.minY > bounds.minY {
                path.move(to: CGPoint(x: tile.minX, y: tile.minY))
                path.addLine(to: CGPoint(x: tile.maxX, y: tile.minY))
            }
            if tile.minX > bounds.minX {
                path.move(to: CGPoint(x: tile.minX, y: tile.minY))
                path.addLine(to: CGPoint(x: tile.minX, y: tile.maxY))
            }
        }
        return path
    }

    func write(_ tiles: [StoryCollageTile]) -> StoryDraftFile? {
        let canvas = CGRect(x: 0, y: 0, width: 1080, height: 1920)
        guard tiles.count == count,
              let context = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            return nil
        }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(canvas)
        context.interpolationQuality = .high
        for (tile, frame) in zip(tiles, frames(in: canvas)) {
            let bounds = CGRect(x: frame.minX, y: canvas.maxY - frame.maxY, width: frame.width, height: frame.height)
            context.saveGState()
            context.clip(to: bounds)
            context.draw(tile.poster, in: tile.framing.imageFrame(size: tile.displaySize, in: bounds, topDown: false))
            context.restoreGState()
        }
        let result = StoryDraftFile.temporary("jpg")
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(result.url as CFURL, "public.jpeg" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? result : nil
    }
}
