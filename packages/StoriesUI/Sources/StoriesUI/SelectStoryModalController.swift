import Foundation
import PlatformServices
import LoomAppKit; import LoomCore; import LoomUI
import TelegramMediaImages
import TelegramCore
import Postbox
import TelegramContext
import InputDataUI

final class StoryAlbumPicker: LoomScreenLibrary {
    private let source: (key: String, close: () -> Void)?
    private let images: LoomImageSource
    private let lifetime: StorySourceLifetime
    private weak var window: PlatformWindow?

    init(context: any AccountContextProtocol, window: Window, folderId: Int64, peerId: PeerId, listContext: PeerStoryListContext?, albumContext: PeerStoryListContext?, callback: @escaping ([EngineStoryItem], [EngineStoryItem]) -> Void) {
        let thumbnails = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let tiles = StoryTileImages(account: context.account, thumbnails: thumbnails)
        source = StoriesHooks.shared.storyAlbum?(context, StoryAlbumInput(peerId: peerId, folderId: folderId, list: listContext, album: albumContext, tiles: tiles.update, submit: callback))
        (images, lifetime, self.window) = (StoryTiles.TileThumbnails(thumbnails), StorySourceLifetime(close: source?.close ?? {}), window)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.images = images
        if let source { screen.state["source"] = .string(source.key) }
        if let window { screen.state["backingScale"] = .double(Double(window.backingScaleFactor)) }
    }

    func attach(_ screen: LoomScreenController) {
        lifetime.observer = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowDidChangeBacking), object: window, queue: .main) { [weak window, weak screen] _ in
            if let window { screen?.set("backingScale", .double(Double(window.backingScaleFactor))) }
        }
    }

    func close() { lifetime.stop() }
}

public struct StoryAlbumInput {
    public let peerId: PeerId
    public let folderId: Int64
    public let list: PeerStoryListContext?
    public let album: PeerStoryListContext?
    public let tiles: StoryImageBindings
    public let submit: ([EngineStoryItem], [EngineStoryItem]) -> Void
}
