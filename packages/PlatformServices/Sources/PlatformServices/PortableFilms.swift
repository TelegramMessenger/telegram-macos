import Foundation

public protocol PlatformFilms: AnyObject {
    var mediaEditing: PlatformMediaEditing { get }
    var makeVideoMedia: (IsolatedBackend) -> PlatformVideoMedia? { get }
    func makeMediaPlayer() -> PlatformMediaPlayer
    func makeLoopingVideoPlayer(url: URL, range: PlatformMediaRange?) -> PlatformLoopingVideoPlayer
    func makeVideoEditSession(url: URL) -> PlatformVideoEditSession?
    func makeVideoFileExport(_ request: PlatformVideoFileExportRequest) -> PlatformVideoFileExport?
}

public final class PortableFilms: PlatformFilms {
    public let mediaEditing: PlatformMediaEditing
    public let makeVideoMedia: (IsolatedBackend) -> PlatformVideoMedia?
    private let decoder: PlatformMediaDecoding
    private let pictures: PlatformPictures
    private let openMovie: MediaMovieOpener
    private let makeSurface: () -> PlatformVideoSurface

    public init(decoder: PlatformMediaDecoding, pictures: PlatformPictures? = nil, encoders: PlatformMovieEncoders,
                makeVideoMedia: @escaping (IsolatedBackend) -> PlatformVideoMedia?, makeSurface: @escaping () -> PlatformVideoSurface) {
        let pictures = pictures ?? HeadlessPictures(), openMovie: MediaMovieOpener = { PortableMovieWriter($0, $1, encoders.forExport?($2) ?? encoders) }
        let samples = PlatformMediaSampleMaker(picture: encoders.sample, sound: { PlatformAudioSample(samples: $0, channels: $1, sampleRate: $2, time: $3) })
        (self.decoder, self.pictures, self.openMovie, self.makeSurface) = (decoder, pictures, openMovie, makeSurface)
        self.makeVideoMedia = makeVideoMedia
        mediaEditing = PortableMediaEditing(decoder: decoder, pictures: pictures, samples: samples, opener: openMovie, makeSurface: makeSurface)
    }

    public func makeMediaPlayer() -> PlatformMediaPlayer { PortableMediaPlayer(surface: makeSurface(), decoder: decoder, pictures: pictures) }

    public func makeLoopingVideoPlayer(url: URL, range: PlatformMediaRange?) -> PlatformLoopingVideoPlayer {
        PortableLoopingVideoPlayer(url: url, range: range, surface: makeSurface(), decoder: decoder)
    }

    public func makeVideoEditSession(url: URL) -> PlatformVideoEditSession? {
        PortableVideoEditSession(url: url, decoder: decoder, pictures: pictures, player: makeMediaPlayer())
    }

    public func makeVideoFileExport(_ request: PlatformVideoFileExportRequest) -> PlatformVideoFileExport? { PortableVideoFileExport(request, opener: openMovie) }
}
