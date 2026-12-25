import Colors
import Foundation
import LoomCore
import PlatformServices
import TelegramTheme
import TelegramUtils

extension StoryPhotoCollage {
    static let canvas = CGRect(x: 0, y: 0, width: 1080, height: 1920)

    func artwork(_ tiles: [StoryCollageTile]) -> (state: [String: Value], images: [String: LoomPixelImage])? {
        let canvas = Self.canvas
        guard tiles.count == count else { return nil }
        var images: [String: LoomPixelImage] = [:]
        for (index, tile) in tiles.enumerated() {
            guard let image = tile.poster.cgImage else { return nil }
            images[String(index)] = image
        }
        let placed = zip(tiles, frames(in: canvas)).enumerated().map { index, pair -> Value in
            let (tile, frame) = pair
            let picture = tile.framing.imageFrame(size: tile.displaySize, in: CGRect(origin: .zero, size: frame.size), topDown: true)
            return ["image": .string(String(index)), "x": .double(frame.minX), "y": .double(frame.minY), "w": .double(frame.width), "h": .double(frame.height),
                    "px": .double(picture.minX), "py": .double(picture.minY), "pw": .double(picture.width), "ph": .double(picture.height)]
        }
        return (["tiles": .list(placed), "width": .double(canvas.width), "height": .double(canvas.height)], images)
    }

    package func write(_ tiles: [StoryCollageTile]) -> StoryDraftFile? {
        guard let (state, images) = artwork(tiles) else { return nil }
        let result = StoryDraftFile.temporary("jpg")
        guard let image = TelegramThemeInk.storyCollage.renderIfPossible(state: state, theme: .light, images: images, size: Self.canvas.size, { $0.renderedImage(scale: 1) }),
              let data = compressImageToJPEG(image, quality: 0.92), !data.isEmpty,
              (try? data.write(to: result.url, options: .atomic)) != nil else { return nil }
        return result
    }
}
