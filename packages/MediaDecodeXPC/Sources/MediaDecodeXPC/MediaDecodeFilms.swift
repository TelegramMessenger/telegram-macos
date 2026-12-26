#if !canImport(MacVideoPixels)
import PlatformServices

public extension PortableFilms {
    convenience init(client: MediaDecodeClient = .shared, encoders: PlatformMovieEncoders = MediaEncoders.movies(), makeSurface: @escaping () -> PlatformVideoSurface) {
        self.init(decoder: MediaDecodeEditingSource(client: client), encoders: encoders, makeVideoMedia: { helpers in
            helpers.has(.mediaDecode) ? MediaDecodeVideoMedia(client: client, encoders: encoders) : nil
        }, makeSurface: makeSurface)
    }
}
#endif
