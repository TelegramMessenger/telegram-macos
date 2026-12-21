import Cocoa
import LoomCore
import TelegramMediaImages
import TelegramCore
import Postbox
import TelegramContext
import InputDataUI

func storyAlbumScreen(context: any AccountContextProtocol, window: NSWindow, folderId: Int64, peerId: PeerId, listContext: PeerStoryListContext?, albumContext: PeerStoryListContext? = nil, callback: @escaping ([EngineStoryItem], [EngineStoryItem]) -> Void) -> LoomScreenConfiguration? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let thumbnails = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    let tiles = StoryTileImages(account: context.account, thumbnails: thumbnails)
    let input = StoryAlbumInput(peerId: peerId, folderId: folderId, list: listContext, album: albumContext, tiles: tiles.update, submit: callback)
    guard let source = StoriesHooks.shared.storyAlbum?(context, input) else { return nil }
    let lifetime = StorySourceLifetime(close: source.close)
    let state: [String: Value] = ["source": .string(source.key), "backingScale": .double(Double(window.backingScaleFactor))]
    return LoomScreenConfiguration(environment: environment, state: state, images: StoryTiles.TileThumbnails(thumbnails),
        onClose: { lifetime.stop() }, configure: { controller in
        guard let screen = (controller as? LoomScreenModal)?.screen else { return }
        lifetime.observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeBackingPropertiesNotification, object: window, queue: .main) { [weak window, weak screen] _ in
            if let window { screen?.set("backingScale", .double(Double(window.backingScaleFactor))) }
        }
    })
}

public struct StoryAlbumInput {
    public let peerId: PeerId
    public let folderId: Int64
    public let list: PeerStoryListContext?
    public let album: PeerStoryListContext?
    public let tiles: StoryImageBindings
    public let submit: ([EngineStoryItem], [EngineStoryItem]) -> Void
}
