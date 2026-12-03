import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

public struct StoryMediaColors: Equatable {
    public let textColor: NSColor
    public let grayTextColor: NSColor
    public let accentColor: NSColor
    public let backgroundColor: NSColor
    public let selectedImage: CGImage

    public init(textColor: NSColor, grayTextColor: NSColor, accentColor: NSColor, backgroundColor: NSColor, selectedImage: CGImage) {
        self.textColor = textColor
        self.grayTextColor = grayTextColor
        self.accentColor = accentColor
        self.backgroundColor = backgroundColor
        self.selectedImage = selectedImage
    }
}

enum StoryGridPosition: Equatable {
    case first
    case inner
    case last
    case single

    struct Corners: OptionSet {
        let rawValue: Int
        static let topLeft = Corners(rawValue: 1 << 0)
        static let topRight = Corners(rawValue: 1 << 1)
        static let bottomLeft = Corners(rawValue: 1 << 2)
        static let bottomRight = Corners(rawValue: 1 << 3)
    }

    init(index: Int, count: Int) {
        if count <= 1 {
            self = .single
        } else if index == 0 {
            self = .first
        } else if index == count - 1 {
            self = .last
        } else {
            self = .inner
        }
    }

    var corners: Corners {
        switch self {
        case .first:
            return [.topLeft, .topRight]
        case .inner:
            return []
        case .last:
            return [.bottomLeft, .bottomRight]
        case .single:
            return [.topLeft, .topRight, .bottomRight, .bottomLeft]
        }
    }
}

final class StoryMediaGrid {
    enum Empty: String {
        case none = ""
        case own = "self"
        case archive
        case album
    }

    struct Input {
        var items: [StoryListContextState.Item] = []
        var pinnedIds: [Int32] = []
        var selected: Set<StoryId>?
        var peerReference: PeerReference?
        var accountPeerId: PeerId
        var standalone = false
        var archive = false
        var isMy = false
        var albums = false
        var album = false
        var width: CGFloat = 0
        var rowCount = 4
        var transparent = false
        var plain = false
        var loading = false
        var theme: StoryMediaColors?
    }

    struct Layout: Equatable {
        let columns: Int
        let tileWidth: CGFloat
        let tileHeight: CGFloat
        let block: CGFloat
        let left: CGFloat
    }

    let images: LoomMediaImages
    let source: LoomImageSource
    let menuImages: AlbumPreviews
    private let account: Account
    private let selectionImages = LoomPickedImages(limit: 2)
    private var selectedImageName: String?
    private var thumbnails: [String: EngineStoryItem] = [:]
    private(set) var stories: [String: StoryListContextState.Item] = [:]

    init(account: Account, fallback: LoomImageSource?) {
        self.account = account
        let images = LoomMediaImages(fallback: fallback)
        self.images = images
        self.source = StoryFoundListLoomLibrary.TileThumbnails(images)
        self.menuImages = AlbumPreviews(account: account, fallback: fallback)
    }

    func environment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        var language = ObjectIdentifier(appAppearance.language)
        return base.derived { [selectionImages] in
            let currentLanguage = ObjectIdentifier(appAppearance.language)
            var context = language == currentLanguage ? base.refreshTheme() : base.refresh()
            language = currentLanguage
            let fallback = context.theme.images
            context.theme.images = { selectionImages.image($0) ?? fallback?($0) }
            return context
        }
    }

    final class AlbumPreviews: LoomImageSource {
        static let prefix = "storyAlbumPreview:"
        private let account: Account
        private let media: LoomMediaImages
        private var keys: [String] = []

        init(account: Account, fallback: LoomImageSource?) {
            self.account = account
            self.media = LoomMediaImages(fallback: fallback)
        }

        func set(_ previews: [Int64: (peer: PeerReference, story: EngineStoryItem)]) -> [Int64: String] {
            media.remove(keys)
            var items: [String: LoomMediaImages.Item] = [:]
            var names: [Int64: String] = [:]
            for (album, preview) in previews {
                let story = preview.story
                guard let item = StoryFoundListLoomLibrary.thumbnail(account: account, storyId: story.id, peer: preview.peer, image: story.media._asMedia() as? TelegramMediaImage, file: story.media._asMedia() as? TelegramMediaFile) else { continue }
                let key = "\(album)_\(story.id)"
                items[key] = item
                names[album] = Self.prefix + key
            }
            keys = Array(items.keys)
            media.update(items)
            return names
        }

        func handles(_ name: String) -> Bool {
            name.hasPrefix(Self.prefix) || media.handles(name)
        }

        func appliesTransforms(_ name: String) -> Bool {
            name.hasPrefix(Self.prefix) || media.appliesTransforms(name)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            loadImage(name, size: size, scale: scale, options: LoomImageOptions(), update: update)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            guard name.hasPrefix(Self.prefix) else {
                return media.appliesTransforms(name) ? media.loadImage(name, size: size, scale: scale, options: options, update: update) : media.loadImage(name, size: size, scale: scale, update: update)
            }
            return media.loadImage(LoomMediaImages.name(String(name.dropFirst(Self.prefix.count))), size: size, scale: scale, options: LoomImageOptions(radius: 4, contentMode: "fill"), update: update)
        }
    }

    static func key(_ id: StoryId) -> String {
        LoomMediaImages.key(MessageId(peerId: id.peerId, namespace: 0, id: id.id))
    }

    static func rowCount(width: CGFloat) -> Int {
        var count = 6
        while count > 1, (width - CGFloat(count * 2)) / CGFloat(count) < 100 {
            count -= 1
        }
        return count
    }

    static func layout(width: CGFloat, standalone: Bool, rowCount: Int) -> Layout {
        let block = standalone ? min(600, width - 40) : width
        var count = max(1, rowCount)
        var per = (block - CGFloat(count * 2)) / CGFloat(count)
        while count > 1, per < 90 {
            count -= 1
            per = (block - CGFloat(count * 2)) / CGFloat(count)
        }
        let left = standalone ? floorToScreenPixels(System.backingScale, (width - block) / 2) : 0
        return Layout(columns: count, tileWidth: ceil(per) + 2, tileHeight: ceil(per * 1.36) + 2, block: block, left: left)
    }

    func record(_ input: Input) -> Value {
        let layout = StoryMediaGrid.layout(width: input.width, standalone: input.standalone, rowCount: input.rowCount)
        let items = input.items.uniqueElements
        var nextStories: [String: StoryListContextState.Item] = [:]
        var nextThumbnails: [String: EngineStoryItem] = [:]
        var changed: [String: LoomMediaImages.Item] = [:]
        var rows: [Value] = []
        var empty: Empty = .none
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        var header = ""

        if let peerReference = input.peerReference, !items.isEmpty {
            let chunks = items.chunks(layout.columns)
            for (i, chunk) in chunks.enumerated() {
                let position = StoryGridPosition(index: i, count: chunks.count)
                let next = i + 1 < chunks.count ? chunks[i + 1].count : nil
                var records: [Value] = []
                for (j, item) in chunk.enumerated() {
                    let key = StoryMediaGrid.key(item.id)
                    nextStories[key] = item
                    let reference = item.peer.flatMap { peer -> PeerReference? in
                        peer.id == item.id.peerId ? PeerReference(peer._asPeer()) : nil
                    } ?? peerReference
                    let story = item.storyItem
                    if thumbnails[key] != story, let thumbnail = StoryFoundListLoomLibrary.thumbnail(account: account, storyId: story.id, peer: reference, image: story.media._asMedia() as? TelegramMediaImage, file: story.media._asMedia() as? TelegramMediaFile) {
                        changed[key] = thumbnail
                    }
                    nextThumbnails[key] = story
                    records.append(record(item, key: key, index: j, count: chunk.count, columns: layout.columns, position: position, input: input))
                }
                rows.append(row(chunk, records: records, position: position, next: next, layout: layout, input: input))
            }
            if input.standalone {
                if input.archive, input.isMy {
                    header = L.storyMedia.archiveText
                    bottom = 40
                } else if input.isMy {
                    top = 20
                    bottom = 20
                } else {
                    bottom = 20
                }
            }
        } else {
            if input.standalone {
                top = 20
            }
            if input.isMy && !input.loading {
                empty = input.album ? .album : (input.archive ? .archive : .own)
            }
        }

        images.remove(Array(thumbnails.keys.filter { nextThumbnails[$0] == nil }))
        images.update(changed)
        thumbnails = nextThumbnails
        stories = nextStories

        var selected: [String: Value] = [:]
        if let current = input.selected {
            for id in current {
                selected[StoryMediaGrid.key(id)] = .bool(true)
            }
        }
        let theme = input.theme
        let previousImage = selectedImageName.flatMap(selectionImages.image)
        if previousImage !== theme?.selectedImage {
            selectedImageName = theme.map { selectionImages.add($0.selectedImage) }
        }
        let selectedImage: Value = selectedImageName.map(Value.string) ?? .null
        let radius: Double = input.plain ? 0 : 20
        let ink: String = theme.map { theme -> String in StoryMediaLoomLibrary.hex(theme.textColor) } ?? "text"
        let gray: String = theme.map { theme -> String in StoryMediaLoomLibrary.hex(theme.grayTextColor) } ?? "secondary"
        let accent: String = theme.map { theme -> String in StoryMediaLoomLibrary.hex(theme.accentColor) } ?? "accent"
        let fill: String = theme.map { theme -> String in StoryMediaLoomLibrary.hex(theme.backgroundColor) } ?? "card"
        let accentText: String = theme.map { theme -> String in StoryMediaLoomLibrary.hex(theme.backgroundColor) } ?? "accentText"
        return .record([
            "standalone": .bool(input.standalone),
            "transparent": .bool(input.transparent),
            "albums": .bool(input.albums),
            "header": .string(header),
            "top": .double(Double(top)),
            "bottom": .double(Double(bottom)),
            "empty": .string(empty.rawValue),
            "selecting": .bool(input.selected != nil),
            "selected": .record(LoomRecord(selected)),
            "selectedImage": selectedImage,
            "block": .double(Double(layout.block)),
            "left": .double(Double(layout.left)),
            "tileWidth": .double(Double(layout.tileWidth)),
            "tileHeight": .double(Double(layout.tileHeight)),
            "columns": .int(layout.columns),
            "loading": .bool(input.loading),
            "radius": .double(radius),
            "ink": .string(ink),
            "gray": .string(gray),
            "accent": .string(accent),
            "fill": .string(fill),
            "accentText": .string(accentText),
            "rows": .list(rows),
        ])
    }

    private func row(_ chunk: [StoryListContextState.Item], records: [Value], position: StoryGridPosition, next: Int?, layout: Layout, input: Input) -> Value {
        let posts = CGFloat(chunk.count) * layout.tileWidth - 1
        var corners: StoryGridPosition.Corners
        let width: CGFloat
        let height: CGFloat
        if !input.standalone, !input.plain {
            corners = position.corners
            if let next, next < chunk.count {
                corners.insert(.bottomRight)
            }
            width = min(layout.block, posts)
            height = layout.tileHeight
        } else {
            corners = input.plain ? [] : position.corners
            width = layout.block
            height = layout.tileHeight + 1
        }
        let radius: Double = 20
        return .record([
            "id": .string("row.\(StoryMediaGrid.key(chunk[0].id))"),
            "width": .double(Double(width)),
            "height": .double(Double(height)),
            "tl": .double(corners.contains(.topLeft) ? radius : 0),
            "tr": .double(corners.contains(.topRight) ? radius : 0),
            "bl": .double(corners.contains(.bottomLeft) ? radius : 0),
            "br": .double(corners.contains(.bottomRight) ? radius : 0),
            "items": .list(records),
        ])
    }

    private func record(_ item: StoryListContextState.Item, key: String, index: Int, count: Int, columns: Int, position: StoryGridPosition, input: Input) -> Value {
        let radius: Double = 5
        var tl = 0.0, tr = 0.0, bl = 0.0, br = 0.0
        if position != .first, position != .inner {
            if index == 0 {
                if position != .last { tl = radius }
                bl = radius
            } else if count == columns, index == count - 1 {
                if position != .last { tr = radius }
                br = radius
            }
        }
        let story = item.storyItem
        let media = story.media._asMedia()
        let file = media as? TelegramMediaFile
        let image = media as? TelegramMediaImage
        let supported = (image.flatMap { largestImageRepresentation($0.representations) } != nil) || file != nil
        var privacy: Value = .null
        if let value = story.privacy, input.accountPeerId == item.id.peerId, input.selected == nil {
            if input.pinnedIds.contains(story.id) {
                privacy = .string("icon.storyMediaPinned")
            } else {
                switch value.base {
                case .closeFriends: privacy = .string("icon.storySearchCloseFriends")
                case .contacts: privacy = .string("icon.storySearchContacts")
                case .nobody: privacy = .string("icon.storySearchSelectedContacts")
                case .everyone: privacy = .string("")
                }
            }
        }
        return .record([
            "id": .string(key),
            "art": .string(supported ? StoryFoundListLoomLibrary.TileThumbnails.prefix + key : ""),
            "duration": .string(file.map { String.durationTransformed(elapsed: Int($0.videoDuration)) } ?? ""),
            "streamable": .bool(file?.isStreamable == true),
            "live": .bool(file == nil && image?.video != nil),
            "views": .string(story.views.map { $0.seenCount.prettyNumber } ?? ""),
            "privacy": privacy,
            "tl": .double(tl),
            "tr": .double(tr),
            "bl": .double(bl),
            "br": .double(br),
            "label": .string(L.voiceOver.commonStory + ", " + stringForFullDate(timestamp: story.timestamp)),
            "value": .string(StoryMediaGrid.accessibilityValue(story)),
        ])
    }

    static func accessibilityValue(_ story: EngineStoryItem) -> String {
        var parts: [String] = []
        let duration = (story.media._asMedia() as? TelegramMediaFile)?.attributes.compactMap { attribute -> Double? in
            if case let .Video(duration, _, _, _, _, _) = attribute {
                return duration
            }
            return nil
        }.first
        if let duration, duration >= 1 {
            let seconds = Int(duration)
            let formatter = DateComponentsFormatter()
            formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute, .second] : [.minute, .second]
            formatter.unitsStyle = .full
            if let text = formatter.string(from: TimeInterval(seconds)) {
                parts.append(text)
            }
        }
        if let seen = story.views?.seenCount {
            parts.append(L.story.myInputViews(seen))
        }
        return parts.joined(separator: ", ")
    }
}

final class StoryMediaHostedView: LoomNativeControl {
    let view: NSView

    init(_ view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        view.frame = CGRect(origin: view.frame.origin, size: element.frame.size)
    }
}
