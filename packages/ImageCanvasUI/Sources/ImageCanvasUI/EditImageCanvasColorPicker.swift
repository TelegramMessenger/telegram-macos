import Foundation; import LoomCore; import PlatformServices

struct EditImageCanvasEyedropperHover {
    let location: NSPoint
    let x: Int
    let y: Int
    let color: EditImageCanvasColor
}

struct EditImageCanvasEyedropperSampler {
    let snapshot: LoomPixelImage
    let contentRect: CGRect
    private let pixels: [UInt8]

    init(snapshot: LoomPixelImage, contentRect: CGRect) {
        self.snapshot = snapshot
        self.contentRect = contentRect
        self.pixels = PlatformImage(snapshot).pixels(width: snapshot.width, height: snapshot.height, colorSpace: .sRGB).map { [UInt8]($0.premultipliedRGBA) } ?? []
    }

    private func pixel(at point: NSPoint) -> (x: Int, y: Int)? {
        guard !pixels.isEmpty, contentRect.contains(point) else {
            return nil
        }
        let x = Int((point.x - contentRect.minX) / contentRect.width * CGFloat(snapshot.width))
        let y = Int((point.y - contentRect.minY) / contentRect.height * CGFloat(snapshot.height))
        return (max(0, min(snapshot.width - 1, x)), max(0, min(snapshot.height - 1, y)))
    }

    private func color(x: Int, y: Int) -> EditImageCanvasColor {
        let offset = (y * snapshot.width + x) * 4
        let alpha = CGFloat(pixels[offset + 3]) / 255.0
        guard alpha > 0 else {
            return EditImageCanvasColor.black
        }
        return EditImageCanvasColor(red: CGFloat(pixels[offset]) / 255.0 / alpha, green: CGFloat(pixels[offset + 1]) / 255.0 / alpha, blue: CGFloat(pixels[offset + 2]) / 255.0 / alpha, alpha: 1.0)
    }

    func hover(at point: NSPoint) -> EditImageCanvasEyedropperHover? {
        pixel(at: point).map { EditImageCanvasEyedropperHover(location: point, x: $0.x, y: $0.y, color: color(x: $0.x, y: $0.y)) }
    }
}
