import Foundation
import RichTextEditorCore

@available(macOS 12, *)
enum MediaKind: String, Equatable {
    case file
    case audio
    case map
    case image
    case video
}

@available(macOS 12, *)
struct MediaBlock: Equatable {
    var id: BlockID
    var kind: MediaKind
    var mediaID: String
    var displayWidth: CGFloat?
    var height: CGFloat?
    var caption: [RichTextEditorCore.TextRun]
    var spoiler: Bool

    init(id: BlockID, kind: MediaKind, mediaID: String, displayWidth: CGFloat? = nil, height: CGFloat? = nil,
         caption: [RichTextEditorCore.TextRun] = [], spoiler: Bool = false) {
        self.id = id
        self.kind = kind
        self.mediaID = mediaID
        self.displayWidth = displayWidth
        self.height = height
        self.caption = caption
        self.spoiler = spoiler
    }
}

@available(macOS 12, *)
enum MediaGroupKind: String, Equatable {
    case collage
    case slideshow
}

@available(macOS 12, *)
struct MediaGroupBlock: Equatable {
    var id: BlockID
    var kind: MediaGroupKind
    var mediaIDs: [String]
    var caption: [RichTextEditorCore.TextRun]
    var spoilers: [Bool]

    init(id: BlockID, kind: MediaGroupKind = .collage, mediaIDs: [String], caption: [RichTextEditorCore.TextRun] = [], spoilers: [Bool] = []) {
        self.id = id
        self.kind = kind
        let ids = Array(mediaIDs.prefix(10))
        self.mediaIDs = ids
        self.caption = caption
        self.spoilers = (0 ..< ids.count).map { $0 < spoilers.count ? spoilers[$0] : false }
    }
}

@available(macOS 12, *)
enum CanvasModelBlock: Equatable {
    case core(Block)
    case media(MediaBlock)
    case mediaGroup(MediaGroupBlock)
}
