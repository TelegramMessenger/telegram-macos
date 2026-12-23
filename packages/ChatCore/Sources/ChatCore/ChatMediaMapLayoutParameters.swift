import Postbox
import TelegramCore
import InAppSettings
import InlineStickerLayer
import Foundation; import InputTextView
import TelegramTheme
import TelegramUtils
import TelegramMedia
import LoomUI

public final class ChatMediaMapLayoutParameters : ChatMediaLayoutParameters {
    public let map:TelegramMediaMap
    public let resource:TelegramMediaResource
    public private(set) var venueText: TelegramTextLayout?
    private var venueWidth: CGFloat = 0
    private let venueString: LoomCoreTextBackend.Label?
    public let isVenue:Bool
    public let defaultImageSize:NSSize
    
    public let execute: ()->Void
    
    public var arguments:TransformImageArguments
    public init(map:TelegramMediaMap, resource:TelegramMediaResource, presentation: ChatMediaPresentation, automaticDownload: Bool, execute: @escaping() -> Void, imageSize: NSSize? = nil, cornerRadius: CGFloat = 8) {
        self.map = map
        self.isVenue = map.venue != nil
        self.resource = resource
        self.execute = execute
        self.defaultImageSize = imageSize ?? (isVenue ? NSMakeSize(60, 60) : NSMakeSize(320, 120))
        self.arguments = TransformImageArguments(corners: LoomImageOptions(radius: cornerRadius), imageSize: defaultImageSize, boundingSize: defaultImageSize)
        if let venue = map.venue {
            let address = venue.address.map { [LoomCoreTextBackend.Label.Span($0, font: .normal(.text), color: presentation.grayText.cgColor)] } ?? []
            venueString = LoomCoreTextBackend.Label(spans: [.init(venue.title, font: .normal(.text), color: presentation.text.cgColor), .init("\n", font: .normal(.text))] + address, color: nil)
        } else {
            venueString = nil
        }
        super.init(presentation: presentation, media: map, automaticDownload: automaticDownload, autoplayMedia: AutoplayMediaPreferences.defaultSettings)
    }

    public func measureVenue(width: CGFloat) {
        guard let venueString, venueText == nil || venueWidth != width else { return }
        venueWidth = width
        venueText = TelegramTextLayout(venueString, width: width, lineLimit: 4, truncation: .middle).selectable(replacing: venueText)
    }
}
