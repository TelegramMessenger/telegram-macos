import Foundation

public protocol PlatformBitmap {
    var width: Int { get }
    var height: Int { get }
    func pixels() -> PlatformPixels?
}

public struct PlatformPixels: PlatformBitmap, Equatable {
    public let width: Int
    public let height: Int
    public let premultipliedSRGBA8: Data

    public init?(width: Int, height: Int, premultipliedSRGBA8: Data) {
        guard width > 0, height > 0, width <= Int.max / 4 / height,
              premultipliedSRGBA8.count == width * height * 4 else { return nil }
        self.width = width
        self.height = height
        self.premultipliedSRGBA8 = premultipliedSRGBA8
    }

    public func pixels() -> PlatformPixels? { self }
}
