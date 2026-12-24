import Foundation
import Postbox
import TelegramCore

extension PixelDimensions {
    public var size: CGSize {
        return CGSize(width: CGFloat(self.width), height: CGFloat(self.height))
    }
    public init(_ size: CGSize) {
        self.init(width: Int32(abs(size.width)), height: Int32(abs(size.height)))
    }
    public init(_ width: Int32, _ height: Int32) {
        self.init(width: width, height: height)
    }
}
extension CGSize {
    public var pixel: PixelDimensions {
        return PixelDimensions(self)
    }
}
