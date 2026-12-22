import CoreGraphics
import Foundation
import LoomCore
import TelegramCore

public struct EditImageCanvasLink: Equatable, Codable, EditImageCanvasBadgeAppearance {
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
        let size = link.layout(referenceSize: referenceSize).size
        let scale = min(coordinates.width / 100 * referenceSize.width / size.width,
                        coordinates.height / 100 * referenceSize.height / size.height)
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

    var icon: CGImage? {
        visiblePreview.map { $0.image } ?? editCanvasImage("Icon_EditImageStoryLink")?._cgImage
    }

    func layout(referenceSize: CGSize) -> EditImageCanvasBadgePlan {
        guard let preview = visiblePreview else {
            return .measure("link", [.string(displayTitle.localizedUppercase), .int(url.count)], referenceSize: referenceSize)
        }
        return .measure("card", [.string(displayTitle), preview.page, preview.pictureSize], referenceSize: referenceSize)
    }

    public func previewImage(width: CGFloat, dark: Bool) -> CGImage? {
        guard visiblePreview != nil, width.isFinite, width > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var card = self
        card.style = dark ? .black : .white
        let layout = card.layout(referenceSize: CGSize(width: width * 1080 / 620, height: width * 1920 / 620))
        return layout.image(card, icon: icon, size: CGSize(width: ceil(layout.size.width * 2), height: ceil(layout.size.height * 2)), scale: 2, colorSpace: space)
    }
}
