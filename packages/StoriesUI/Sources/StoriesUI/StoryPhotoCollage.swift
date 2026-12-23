import Foundation
import LoomCore
import PlatformServices
import TelegramTheme
import TelegramUtils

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

    func write(_ tiles: [StoryCollageTile]) -> StoryDraftFile? {
        let canvas = CGRect(x: 0, y: 0, width: 1080, height: 1920)
        guard tiles.count == count else { return nil }
        var images: [String: LoomPixelImage] = [:]
        for (index, tile) in tiles.enumerated() {
            guard let image = Platform.current.nativeImage(tile.poster, as: LoomPixelImage.self) else { return nil }
            images[String(index)] = image
        }
        let placed = zip(tiles, frames(in: canvas)).enumerated().map { index, pair -> Value in
            let (tile, frame) = pair
            let picture = tile.framing.imageFrame(size: tile.displaySize, in: CGRect(origin: .zero, size: frame.size), topDown: true)
            return ["image": .string(String(index)), "x": .double(frame.minX), "y": .double(frame.minY), "w": .double(frame.width), "h": .double(frame.height),
                    "px": .double(picture.minX), "py": .double(picture.minY), "pw": .double(picture.width), "ph": .double(picture.height)]
        }
        let state: [String: Value] = ["tiles": .list(placed), "width": .double(canvas.width), "height": .double(canvas.height)]
        let result = StoryDraftFile.temporary("jpg")
        guard let image = TelegramThemeInk.storyCollage.renderIfPossible(state: state, theme: .light, images: images, size: canvas.size, { $0.renderedImage(scale: 1) }),
              let data = compressImageToJPEG(image, quality: 0.92), !data.isEmpty,
              (try? data.write(to: result.url, options: .atomic)) != nil else { return nil }
        return result
    }
}
