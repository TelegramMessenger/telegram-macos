package struct GalleryFileFacts {
    let isVideo, isAnimated, isGraphicFile, isVideoFile: Bool

    package init(isVideo: Bool = false, isAnimated: Bool = false, isGraphicFile: Bool = false, isVideoFile: Bool = false) {
        self.isVideo = isVideo
        self.isAnimated = isAnimated
        self.isGraphicFile = isGraphicFile
        self.isVideoFile = isVideoFile
    }

    var isShown: Bool { isGraphicFile || isVideo || isAnimated }
    package var isEligible: Bool { isShown || isVideoFile }
}

package enum GallerySource<Media> {
    case photo(Media)
    case file(Media, GalleryFileFacts, isAllowed: Bool)
    case webpage(isPlayable: Bool, file: Media?, isFileAllowed: Bool, image: Media?)
    case paid(Media?)
    case service(photo: Media?)
    case other
}

package func galleryMedia<Item, Media>(in items: [Item], source: (Item) -> GallerySource<Media>, isDownloaded: (Media) -> Bool) -> Media? {
    for item in items {
        switch source(item) {
        case let .photo(photo):
            return photo
        case let .file(file, facts, isAllowed):
            if isAllowed, facts.isShown || (facts.isVideoFile && isDownloaded(file)) { return file }
        case let .webpage(isPlayable, file, isFileAllowed, image):
            guard !isPlayable else { return nil }
            return isFileAllowed ? file ?? image : image
        case let .paid(media), let .service(media):
            return media
        case .other:
            continue
        }
    }
    return nil
}
