import Foundation

public struct PlatformQRCode: Equatable {
    public let text: String
    public let bytes: Data
    public let topLeft: CGPoint
    public let topRight: CGPoint
    public let bottomLeft: CGPoint
    public let bottomRight: CGPoint

    public init(text: String, bytes: Data, topLeft: CGPoint, topRight: CGPoint, bottomLeft: CGPoint, bottomRight: CGPoint) {
        (self.text, self.bytes) = (text, bytes)
        (self.topLeft, self.topRight, self.bottomLeft, self.bottomRight) = (topLeft, topRight, bottomLeft, bottomRight)
    }
}

public protocol PlatformQRCodeReading: AnyObject {
    func codes(in image: PlatformImage) -> [PlatformQRCode]
}

public extension PlatformServicing {
    var qrCodes: PlatformQRCodeReading { PortableQRCodeReading.shared }
}
