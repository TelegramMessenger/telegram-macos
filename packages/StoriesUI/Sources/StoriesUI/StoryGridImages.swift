import Foundation
import LoomCore
import InputDataUI
import LoomUI
import Postbox
import TelegramCore
import TelegramMediaImages
import TelegramMedia

import TelegramTheme
import TelegramUtils

public struct StoryMediaColors: Equatable {
    public let text: String
    public let grayText: String
    public let accent: String
    public let background: String
    public let selectedImage: LoomPixelImage

    public init(text: String, grayText: String, accent: String, background: String, selectedImage: LoomPixelImage) {
        self.text = text
        self.grayText = grayText
        self.accent = accent
        self.background = background
        self.selectedImage = selectedImage
    }
}

final class StoryGridImages {
    let tiles: StoryTileImages
    let source: LoomImageSource
    let menuImages: LoomImageSource
    private let previews: LoomMediaImages
    private var previewKeys: [String] = []
    private let selectionImages = LoomPickedImages(limit: 2)
    private var selectedImageName: String?

    init(account: Account, fallback: LoomImageSource?) {
        let images = LoomMediaImages(fallback: fallback)
        self.tiles = StoryTileImages(account: account, thumbnails: images)
        self.source = StoryTiles.TileThumbnails(images)
        previews = LoomMediaImages(fallback: fallback)
        menuImages = StoryTiles.TileThumbnails(previews, kind: .album)
    }

    func selection(_ theme: StoryMediaColors?) -> String? {
        if selectedImageName.flatMap(selectionImages.image) !== theme?.selectedImage {
            selectedImageName = theme.map { selectionImages.add($0.selectedImage) }
        }
        return selectedImageName
    }

    func environment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        var language = ObjectIdentifier(appAppearance.language)
        return base.derived { [selectionImages] in
            let currentLanguage = ObjectIdentifier(appAppearance.language)
            var context = language == currentLanguage ? base.refreshTheme() : base.refresh()
            language = currentLanguage
            let fallback = context.theme.images
            context.theme.images = { selectionImages.image($0) ?? fallback?($0) }
            return context
        }
    }

    func albumPreviews(_ folders: [Int64: (peer: PeerReference, story: EngineStoryItem)]) -> [Int64: String] {
        previews.remove(previewKeys)
        var items: [String: LoomMediaImages.Item] = [:]
        var names: [Int64: String] = [:]
        for (album, preview) in folders {
            let story = preview.story
            let media = story.media._asMedia()
            guard let item = StoryTiles.thumbnail(account: tiles.account, storyId: story.id, peer: preview.peer, image: media as? TelegramMediaImage, file: media as? TelegramMediaFile) else { continue }
            let key = "\(album)_\(story.id)"
            items[key] = item
            names[album] = StoryTiles.TileThumbnails.Kind.album.rawValue + key
        }
        previewKeys = Array(items.keys)
        previews.update(items)
        return names
    }
}
