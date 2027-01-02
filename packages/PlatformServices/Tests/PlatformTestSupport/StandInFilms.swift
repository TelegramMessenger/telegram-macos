import Foundation
import PlatformServices

public final class StandInFilms: PlatformMediaDecoding {
    public let screen = StandInScreen()
    public var film: (URL) -> PlatformMediaContents? = { _ in nil }
    public private(set) lazy var films = PortableFilms(decoder: self, encoders: .init(picture: { _ in nil }, sound: { _ in nil }, sample: { _, _ in self }), makeVideoMedia: { _ in nil }, makeSurface: { self.screen })

    public init() {}
    public func contents(of url: URL) -> PlatformMediaContents? { film(url) }
    public func openPictures(of url: URL) -> PlatformMediaPictureReader? { nil }
    public func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? { nil }
}
