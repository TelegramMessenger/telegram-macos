import Strings
import TelegramCore

public struct InstantPageUrlItem: Hashable {
    public let url: String
    public let webpageId: EngineMedia.Id?
    public let tonAddress: String?

    public init(url: String, webpageId: EngineMedia.Id?, tonAddress: String? = nil) {
        self.url = url
        self.webpageId = webpageId
        self.tonAddress = tonAddress
    }
}

public struct InstantPageMedia: ValueEquatable {
    public let index: Int
    public let media: EngineRawMedia
    public let webpage:TelegramMediaWebpage
    public let url: InstantPageUrlItem?
    public let caption: RichText?
    public let credit: RichText?

    public init(index: Int, media: EngineRawMedia, webpage: TelegramMediaWebpage, url: InstantPageUrlItem?, caption: RichText?, credit: RichText?) {
        self.index = index
        self.media = media
        self.webpage = webpage
        self.url = url
        self.caption = caption
        self.credit = credit
    }

    public var stableId: Int {
        return index
    }
    
    public func withUpdatedIndex(_ index: Int) -> InstantPageMedia {
        return InstantPageMedia(index: index, media: self.media, webpage: webpage, url: self.url, caption: self.caption, credit: self.credit)
    }
    
    
    public func isValueEqual(to rhs: InstantPageMedia) -> Bool {
        return self.index == rhs.index && self.media.isEqual(to: rhs.media) && self.url == rhs.url && self.caption == rhs.caption && self.credit == rhs.credit
    }
}
