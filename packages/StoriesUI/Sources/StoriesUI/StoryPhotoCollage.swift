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

    func dividers(in bounds: CGRect) -> CGPath {
        let path = CGMutablePath()
        for tile in frames(in: bounds) {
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

    func selectionOutline(for tile: CGRect, in bounds: CGRect, cornerRadius: CGFloat, lineWidth: CGFloat) -> CGPath {
        let inset = lineWidth / 2
        let top = tile.minY <= bounds.minY
        let bottom = tile.maxY >= bounds.maxY - 0.001
        let left = tile.minX <= bounds.minX
        let right = tile.maxX >= bounds.maxX - 0.001
        let minX = tile.minX + (left ? inset : 0)
        let minY = tile.minY + (top ? inset : 0)
        let maxX = tile.maxX - (right ? inset : 0)
        let maxY = tile.maxY - (bottom ? inset : 0)
        let path = CGMutablePath()
        guard maxX > minX, maxY > minY else { return path }
        let rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        let radius = max(0, min(cornerRadius - inset, rect.width / 2, rect.height / 2))
        let topLeft = CGPoint(x: rect.minX, y: rect.minY)
        let topRight = CGPoint(x: rect.maxX, y: rect.minY)
        let bottomRight = CGPoint(x: rect.maxX, y: rect.maxY)
        let bottomLeft = CGPoint(x: rect.minX, y: rect.maxY)
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        for (corner, next, rounded) in [(topRight, bottomRight, top && right), (bottomRight, bottomLeft, bottom && right),
                                         (bottomLeft, topLeft, bottom && left), (topLeft, topRight, top && left)] {
            if rounded, radius > 0 {
                path.addArc(tangent1End: corner, tangent2End: next, radius: radius)
            } else {
                path.addLine(to: corner)
            }
        }
        path.closeSubpath()
        return path
    }

    func write(_ images: [CGImage], framing: [StoryCollageFraming] = []) -> StoryDraftFile? {
        let canvas = CGRect(x: 0, y: 0, width: 1080, height: 1920)
        guard images.count == count,
              let context = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            return nil
        }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(canvas)
        context.interpolationQuality = .high
        for (index, item) in zip(images, frames(in: canvas)).enumerated() {
            let (image, frame) = item
            let tile = CGRect(x: frame.minX, y: canvas.maxY - frame.maxY, width: frame.width, height: frame.height)
            let crop = framing.indices.contains(index) ? framing[index] : .init()
            let size = CGSize(width: image.width, height: image.height)
            context.saveGState()
            context.clip(to: tile)
            context.draw(image, in: crop.imageFrame(size: size, in: tile, topDown: false))
            context.restoreGState()
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("jpg")
        let result = StoryDraftFile(url, owned: true)
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? result : nil
    }
}
