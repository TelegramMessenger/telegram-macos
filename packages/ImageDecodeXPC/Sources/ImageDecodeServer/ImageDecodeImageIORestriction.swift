import PlatformRasterMac
import PlatformServices

enum ImageDecodeImageIORestriction {
    private static let formats = ImageFormatRestriction()

    static func apply(_ requested: Bool) -> Bool {
        !requested || formats.apply(using: MacRaster.restrictImageFormats)
    }
}
