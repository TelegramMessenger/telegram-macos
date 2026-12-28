import TelegramCore

private let registeredTelegramMediaResources: Void = {
    engineDeclareEncodable(VideoLibraryMediaResource.self, f: { VideoLibraryMediaResource(decoder: $0) })
    engineDeclareEncodable(LocalFileVideoMediaResource.self, f: { LocalFileVideoMediaResource(decoder: $0) })
    engineDeclareEncodable(LocalFileGifMediaResource.self, f: { LocalFileGifMediaResource(decoder: $0) })
    engineDeclareEncodable(LottieSoundMediaResource.self, f: { LottieSoundMediaResource(decoder: $0) })
    engineDeclareEncodable(LocalFileArchiveMediaResource.self, f: { LocalFileArchiveMediaResource(decoder: $0) })
    engineDeclareEncodable(ExternalMusicAlbumArtResource.self, f: { ExternalMusicAlbumArtResource(decoder: $0) })
    engineDeclareEncodable(LocalBundleResource.self, f: { LocalBundleResource(decoder: $0) })
}()

public func registerTelegramMediaResources() {
    _ = registeredTelegramMediaResources
}
