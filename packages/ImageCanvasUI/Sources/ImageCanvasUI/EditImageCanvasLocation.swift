import Cocoa
import TelegramCore

public struct EditImageCanvasLocation: Equatable, Codable {
    public static var pinImage: NSImage { NSImage(resource: .iconEditImageLocation) }

    public let venue: MediaArea.Venue
    public let title: String
    public let flag: String?
    var style: EditImageCanvasBadgeStyle = .white
    var customColor: EditImageCanvasColor?

    public init(venue: MediaArea.Venue, title: String, countryCode: String?) {
        self.venue = venue
        self.title = title
        if let code = countryCode?.uppercased().unicodeScalars, code.count == 2,
           code.allSatisfy({ (65...90).contains($0.value) }) {
            self.flag = String(String.UnicodeScalarView(code.compactMap { UnicodeScalar(127397 + $0.value) }))
        } else {
            self.flag = nil
        }
    }

    mutating func cycleStyle() {
        style = style.next(customColor: customColor)
    }

    mutating func setColor(_ color: EditImageCanvasColor) {
        customColor = color == .white ? nil : color
        style = customColor == nil ? .white : .custom
    }

    var color: EditImageCanvasColor { customColor ?? .white }

    private var badge: EditImageCanvasBadge {
        EditImageCanvasBadge(title: title, fontLength: title.count, flag: flag,
            textColor: style.foreground(customColor: customColor), backgroundColor: style.background(customColor: customColor))
    }

    func layout(referenceSize: CGSize) -> EditImageCanvasBadge.Layout {
        return badge.layout(referenceSize: referenceSize)
    }

    func draw(in context: CGContext, referenceSize: CGSize) {
        let colors: [NSColor]
        switch style {
        case .white:
            colors = [NSColor(srgbRed: 0.118, green: 0.741, blue: 0.369, alpha: 1),
                      NSColor(srgbRed: 0.110, green: 0.573, blue: 1, alpha: 1)]
        case .black:
            colors = [NSColor(srgbRed: 0.243, green: 0.961, blue: 0.533, alpha: 1),
                      NSColor(srgbRed: 0.310, green: 0.667, blue: 1, alpha: 1)]
        default:
            colors = [.white]
        }
        badge.draw(in: context, referenceSize: referenceSize, icon: Self.pinImage, colors: colors.map(\.cgColor))
    }
}
