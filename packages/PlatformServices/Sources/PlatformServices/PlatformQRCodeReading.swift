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

    private var places: [CGFloat] { [topLeft, topRight, bottomLeft, bottomRight].flatMap { [$0.x, $0.y] } }

    public static func == (a: PlatformQRCode, b: PlatformQRCode) -> Bool { a.text == b.text && a.bytes == b.bytes && a.places == b.places }
}

public protocol PlatformQRCodeReading: AnyObject {
    func codes(in image: PlatformImage) -> [PlatformQRCode]
}

public extension PlatformServicing {
    var qrCodes: PlatformQRCodeReading { PortableQRCodeReading.shared }
}
