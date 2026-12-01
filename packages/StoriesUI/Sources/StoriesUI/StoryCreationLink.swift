import CoreGraphics
import CoreText
import Foundation
import TelegramCore

public struct StoryCreationLink: Codable {
    public let url: String
    public let title: String

    private static let width = 72.0
    private static let height = 7.0
    private static let x = 50.0
    private static let y = 78.0

    public var area: MediaArea {
        return .link(coordinates: .init(x: Self.x, y: Self.y, width: Self.width, height: Self.height, rotation: 0, cornerRadius: nil), url: url)
    }

    func overlay(size: CGSize) -> CGImage? {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let width = size.width * Self.width / 100
        let height = size.height * Self.height / 100
        let center = CGPoint(x: size.width * Self.x / 100, y: size.height * (1 - Self.y / 100))
        let frame = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        let radius = height * 0.35
        context.setFillColor(CGColor(gray: 0, alpha: 0.78))
        context.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()

        let textAttributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("HelveticaNeue-Medium" as CFString, height * 0.44, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: textAttributes))
        let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: textAttributes))
        let fittedLine = CTLineCreateTruncatedLine(line, width - height * 0.7, .end, ellipsis) ?? line
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let textWidth = CTLineGetTypographicBounds(fittedLine, &ascent, &descent, nil)
        context.textPosition = CGPoint(x: center.x - textWidth / 2, y: center.y - (ascent - descent) / 2)
        CTLineDraw(fittedLine, context)
        return context.makeImage()
    }
}
