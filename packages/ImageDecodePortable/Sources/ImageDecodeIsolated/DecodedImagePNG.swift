import Foundation
import PlatformServices

public extension DecodedImage {
    func png() -> Data {
        PlatformPNG.encode(width: width, height: height, premultipliedRGBA: pixels) ?? Data()
    }
}
