import Cocoa
import TelegramCore

public struct EditImageCanvasLink: Equatable, Codable {
    public static var chainImage: NSImage { NSImage(resource: .iconEditImageStoryLink) }

    public let url: String
    public let title: String
    public var preview: EditImageCanvasLinkPreview?
    public var usesDarkPreview: Bool { style == .black }
    var style: EditImageCanvasBadgeStyle = .white
    var customColor: EditImageCanvasColor?

    public init?(address: String, title: String) {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        let hasScheme = value.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) != nil
        let explicit = hasScheme ? value : "https://" + value
        guard let components = URLComponents(string: explicit), let scheme = components.scheme?.lowercased(),
              ["https", "http", "tonsite"].contains(scheme), let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil, let url = components.url else { return nil }
        self.url = url.absoluteString
        self.title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
    }

    private init(legacyURL: String, title: String) {
        self.url = legacyURL
        self.title = title
        self.style = .black
    }

    public static func migrate(url: String, title: String, coordinates: MediaArea.Coordinates, referenceSize: CGSize) -> EditImageCanvasEntity {
        let link = Self(legacyURL: url, title: title)
        let layout = link.layout(referenceSize: referenceSize)
        let scale = min(coordinates.width / 100 * referenceSize.width / layout.size.width,
                        coordinates.height / 100 * referenceSize.height / layout.size.height)
        return EditImageCanvasEntity(content: .link(link),
            position: CGPoint(x: referenceSize.width * coordinates.x / 100, y: referenceSize.height * coordinates.y / 100),
            scale: scale, rotation: coordinates.rotation * .pi / 180, referenceSize: referenceSize)
    }

    var displayTitle: String {
        guard title.isEmpty, let schemeEnd = url.range(of: "://") else { return title.isEmpty ? url : title }
        return String(url[schemeEnd.upperBound...])
    }

    var visiblePreview: EditImageCanvasLinkPreview? {
        return preview.flatMap { $0.isVisible ? $0 : nil }
    }

    mutating func preserveAppearance(of previous: EditImageCanvasLink) {
        style = previous.style
        customColor = previous.customColor
        if visiblePreview != nil, style != .black { style = .white }
    }

    mutating func cycleStyle() {
        if visiblePreview != nil {
            style = style == .white ? .black : .white
        } else {
            style = style.next(customColor: customColor)
        }
    }

    mutating func setColor(_ color: EditImageCanvasColor) {
        customColor = color == .white ? nil : color
        style = customColor == nil ? .white : .custom
    }

    var color: EditImageCanvasColor { customColor ?? .white }

    private var badge: EditImageCanvasBadge {
        let blue = NSColor(srgbRed: 10.0 / 255, green: 132.0 / 255, blue: 1, alpha: 1)
        let cyan = NSColor(srgbRed: 100.0 / 255, green: 210.0 / 255, blue: 1, alpha: 1)
        return EditImageCanvasBadge(title: displayTitle, fontLength: url.count, flag: nil,
            textColor: style.foreground(customColor: customColor, light: blue, dark: cyan),
            backgroundColor: style.background(customColor: customColor))
    }

    func layout(referenceSize: CGSize) -> EditImageCanvasBadge.Layout {
        return badge.layout(referenceSize: referenceSize)
    }

    func geometry(referenceSize: CGSize) -> (size: CGSize, radius: CGFloat) {
        if let preview = visiblePreview {
            let layout = preview.layout(label: displayTitle, referenceSize: referenceSize, dark: usesDarkPreview)
            return (layout.size, layout.radius)
        }
        let layout = self.layout(referenceSize: referenceSize)
        return (layout.size, layout.radius)
    }

    public func previewImage(width: CGFloat, dark: Bool) -> CGImage? {
        guard let preview = visiblePreview, width.isFinite, width > 0 else { return nil }
        let reference = CGSize(width: width * 1080 / 620, height: width * 1920 / 620)
        let layout = preview.layout(label: displayTitle, referenceSize: reference, dark: dark)
        let pixelWidth = Int(ceil(layout.size.width * 2))
        let pixelHeight = Int(ceil(layout.size.height * 2))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: CGFloat(pixelWidth) / 2, y: CGFloat(pixelHeight) / 2)
        context.scaleBy(x: 2, y: -2)
        preview.draw(layout, dark: dark, in: context)
        return context.makeImage()
    }

    func draw(in context: CGContext, referenceSize: CGSize) {
        if let preview = visiblePreview {
            let layout = preview.layout(label: displayTitle, referenceSize: referenceSize, dark: usesDarkPreview)
            preview.draw(layout, dark: usesDarkPreview, in: context)
            return
        }
        let badge = self.badge
        let iconColor = style == .white || style == .black ? badge.textColor : NSColor.white.cgColor
        badge.draw(in: context, referenceSize: referenceSize, icon: Self.chainImage, colors: [iconColor])
    }
}
