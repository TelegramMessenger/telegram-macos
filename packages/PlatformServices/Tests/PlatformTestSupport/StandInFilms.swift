import Foundation
import PlatformServices

public final class StandInFilms: PlatformFilms, PlatformMediaDecoding {
    public let composed = StandInScreen(), ordinary = StandInScreen()
    public private(set) var players: [StandInScreen] = []
    public var film: (URL) -> PlatformMediaContents? = { _ in nil }
    private lazy var films = PortableFilms(decoder: self, encoders: .init(picture: { _ in nil }, sound: { _ in nil }, sample: { _, _ in self }), makeVideoMedia: { _ in nil }, makeSurface: { self.give(self.composed) })
    public var mediaEditing: PlatformMediaEditing { films.mediaEditing }
    public var makeVideoMedia: (IsolatedBackend) -> PlatformVideoMedia? { films.makeVideoMedia }

    public init() {}
    public func makeMediaPlayer() -> PlatformMediaPlayer { PortableMediaPlayer(surface: give(ordinary), open: { _, _, _, _ in nil }) }
    public func makeLoopingVideoPlayer(url: URL, range: PlatformMediaRange?) -> PlatformLoopingVideoPlayer { films.makeLoopingVideoPlayer(url: url, range: range) }
    public func makeVideoEditSession(url: URL) -> PlatformVideoEditSession? { nil }
    public func makeVideoFileExport(_ request: PlatformVideoFileExportRequest) -> PlatformVideoFileExport? { nil }
    public func contents(of url: URL) -> PlatformMediaContents? { film(url) }
    public func openPictures(of url: URL) -> PlatformMediaPictureReader? { nil }
    public func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? { nil }

    private func give(_ screen: StandInScreen) -> StandInScreen {
        players.append(screen)
        return screen
    }
}
