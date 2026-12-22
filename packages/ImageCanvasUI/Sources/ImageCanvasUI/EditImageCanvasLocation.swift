#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import LoomCore
import TelegramCore

public struct EditImageCanvasLocation: Equatable, Codable, EditImageCanvasBadgeAppearance {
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

    func layout(referenceSize: CGSize) -> EditImageCanvasBadgePlan {
        EditImageCanvasBadgePlan.measure("location", [.string(title.localizedUppercase), .int(title.count), flag.map { .string($0) } ?? .null], referenceSize: referenceSize)
    }
}
