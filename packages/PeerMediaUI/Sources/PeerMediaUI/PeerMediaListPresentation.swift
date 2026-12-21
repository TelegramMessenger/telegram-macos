import AppAnalytics
import TelegramMedia
import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import ChatModeTypes
import Postbox
import SwiftSignalKit
import LoomAppKit; import Colors
import TelegramContext
import TelegramCore
import TelegramMediaImages

import TelegramTheme
import TelegramUtils

public extension AppAction where Input == RichText, Output == Bool {
    static var peerMediaHasNonEmptyRichText: Self { .init("peerMedia.hasNonEmptyRichText") }
}

final class PeerMediaListPresentation {
    let images: LoomMediaImages
    private let context: any AccountContextProtocol
    private let tags: MessageTags
    private var artwork = ArtworkChanges<LoomMediaImages.Item>()
    private var chromeCache = PeerMediaListChromeCache()
    private var lastPeer: Peer?
    private var lastCachedData: CachedPeerData?
    private var rowsRevision = 0
    private var rowCache: [String: CachedRow] = [:]

    private struct RowSignature: Equatable {
        let stableId: UInt32
        let stableVersion: UInt32
        let status: MediaResourceStatus?
        let complete: Bool
        let hasVideo: Bool
        let position: PeerMediaRowPosition
        let hasNext: Bool
        let selected: Bool
        let revision: Int
        let rowsRevision: Int
    }

    private struct CachedRow {
        let signature: RowSignature
        let value: Value
        let artworkKey: String?
    }

    struct ArtworkChanges<Item> {
        private(set) var updates: [String: Item] = [:]
        private var retained: Set<String> = []
        private var previous: Set<String> = []

        mutating func begin() {
            updates.removeAll(keepingCapacity: true)
        }

        mutating func retain(_ key: String) {
            if retained.isEmpty { retained.reserveCapacity(previous.count) }
            retained.insert(key)
        }

        mutating func store(_ key: String, _ item: Item) {
            updates[key] = item
        }

        mutating func finish() -> [String] {
            if retained.isEmpty {
                retained = Set(updates.keys)
            } else {
                retained.formUnion(updates.keys)
            }
            let removed = Array(previous.subtracting(retained))
            previous = retained
            retained = []
            return removed
        }
    }

    init(context: any AccountContextProtocol, tags: MessageTags) {
        self.context = context
        self.tags = tags
        images = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    var analytics: AnalyticsScreen {
        switch tags {
        case .file: return .peerInfoMediaFiles
        case .webPage: return .peerInfoMediaLinks
        case .music: return .peerInfoMediaMusic
        default: return .peerInfoMediaVoice
        }
    }

    func record(entries: [PeerMediaSharedEntry], status: (String) -> MediaResourceStatus?, complete: (String) -> Bool, hasVideo: (String) -> Bool, onStage: Bool, interface: any PeerMediaChatInteraction, theme: TelegramPresentationTheme, profile: PeerMediaProfileColors?, ready: Bool, loading: Bool, provider: String, search: SearchState) -> Value {
        let peer = interface.presentation.peer
        let cachedData = interface.presentation.cachedData
        if !PeerMediaHistorySupport.samePeer(lastPeer, peer) || !PeerMediaHistorySupport.sameCachedData(lastCachedData, cachedData) {
            rowsRevision += 1
            lastPeer = peer
            lastCachedData = cachedData
        }
        artwork.begin()
        let chrome = chromeCache.prepare(theme: theme, profile: profile, tags: tags, artwork: &artwork)
        var nextCache: [String: CachedRow] = [:]
        nextCache.reserveCapacity(entries.count)

        let rows: [Value] = entries.enumerated().map { index, entry in
            switch entry {
            case let .date(date):
                return chromeCache.dateRow(id: date.id, timestamp: date.timestamp)
            case let .messageEntry(message, type):
                let id = LoomMediaImages.key(message.id)
                let hasNext = index + 1 < entries.count && entries[index + 1].message != nil
                let signature = RowSignature(stableId: message.stableId, stableVersion: message.stableVersion, status: status(id), complete: complete(id), hasVideo: hasVideo(id),
                                             position: type, hasNext: hasNext, selected: interface.presentation.isSelectedMessageId(message.id),
                                             revision: chrome.revision, rowsRevision: rowsRevision)
                if let cached = rowCache[id], cached.signature == signature {
                    if let key = cached.artworkKey { artwork.retain(key) }
                    nextCache[id] = cached
                    return cached.value
                }
                var fields = row(message, id: id, status: signature.status, complete: signature.complete, hasVideo: signature.hasVideo,
                                 interface: interface, theme: theme, profile: profile)
                fields["position"] = .string(type.rawValue)
                fields["hasNext"] = .bool(hasNext)
                let value: Value = .record(fields)
                let artworkKey = artworkKey(id)
                nextCache[id] = CachedRow(signature: signature, value: value, artworkKey: artwork.updates[artworkKey] == nil ? nil : artworkKey)
                return value
            }
        }

        var fields = chrome.baseRecord
        fields["ready"] = .bool(ready)
        fields["loading"] = .bool(loading)
        fields["mode"] = .string(provider)
        fields["search"] = .list([.string(search.request), .bool(search.state == .Focus), .bool(search.responder)])
        fields["rows"] = .list(rows)
        fields["selecting"] = .bool(interface.presentation.isSelecting)
        fields["onStage"] = .bool(onStage)
        fields["plain"] = .bool(PeerMediaRowPosition.isPlainMode)
        let value: Value = .record(fields)
        rowCache = nextCache
        let removed = artwork.finish()
        if !removed.isEmpty {
            images.remove(removed)
        }
        if !artwork.updates.isEmpty {
            images.update(artwork.updates)
        }
        return value
    }

    func copyProtected(_ message: Message, interface: any PeerMediaChatInteraction) -> Bool {
        message.isCopyProtected() || message.peers[message.id.peerId]?.isCopyProtected(cachedData: interface.presentation.cachedData) == true
    }

    private func row(_ message: Message, id: String, status: MediaResourceStatus?, complete: Bool, hasVideo: Bool, interface: any PeerMediaChatInteraction, theme: TelegramPresentationTheme, profile: PeerMediaProfileColors?) -> [String: Value] {
        let file = message.anyMedia as? TelegramMediaFile
        var fields: [String: Value] = [
            "id": .string(id),
            "fileProtected": file.map { _ in .bool(copyProtected(message, interface: interface)) } ?? .null,
            "complete": .bool(complete),
            "canForward": .bool(canForwardMessage(message, chatInteraction: interface)),
            "canDelete": .bool(canDeleteMessage(message, account: context.account, chatLocation: interface.chatLocation, mode: .history) && !isRichSharedMediaItem(message)),
            "selected": .bool(interface.presentation.isSelectedMessageId(message.id)),
            "uploadFlags": .int(Int(message.flags.intersection([.Unsent, .Failed]).rawValue)),
            "status": .string(""),
            "hasVideo": .bool(hasVideo),
            "progress": .int(0),
            "title": .string(""),
            "subtitle": .string(""),
            "thumb": .string(""),
        ]
        switch status {
        case .Local?: fields["status"] = .string("local")
        case .Remote?: fields["status"] = .string("remote")
        case .Paused?: fields["status"] = .string("paused")
        case let .Fetching(_, progress)?:
            fields["status"] = .string("fetching")
            fields["progress"] = .double(Double(progress))
        case nil: break
        }

        if tags == .webPage {
            return fields.merging(linkRow(message, id: id, interface: interface)) { _, value in value }
        }
        guard let file else {
            fields["kind"] = .string("unsupported")
            return fields
        }
        let date = Date(timeIntervalSince1970: TimeInterval(message.timestamp) - context.timeDifference)
        switch tags {
        case .file:
            fields["kind"] = .string("file")
            fields["title"] = file.fileName.map(Value.string)
            fields["bytes"] = .int(Int(file.size ?? 0))
            fields["date"] = .string(DateSelectorUtil.mediaFileDate.string(from: date))
            if let thumb = LoomMediaImages.Item.messageThumbnail(account: context.account, message: message) {
                fields["thumb"] = .string(store(id, thumb))
                fields["hasDimensions"] = .bool(thumb.dimensions != nil)
            }
        case .music:
            fields["kind"] = .string("music")
            let (title, performer) = file.musicText
            fields["title"] = .string(title)
            if !performer.isEmpty {
                fields["subtitle"] = .string(performer)
                fields["durationText"] = file.duration.map { .string(timerText(Int($0))) }
            } else if let size = file.size {
                fields["subtitle"] = .string(String.prettySized(with: size))
            }
            let placeholder = profile == nil ? theme.icons[.playerMusicPlaceholder] : nil
            if let resource = peerMediaMusicArtworkResource(file) {
                let reference = peerMediaMusicArtworkReference(file, message: message, resource: resource)
                fields["thumb"] = .string(store(id, .init(media: file, dimensions: CGSize(width: 40, height: 40), placeholder: placeholder, signal: { [account = context.account] scale in
                    chatMessageImageFile(account: account, fileReference: reference, scale: scale)
                })))
            } else if let placeholder {
                fields["thumb"] = .string(store(id, Self.staticImageItem(placeholder)))
            }
        default:
            fields["kind"] = .string("voice")
            fields["title"] = .string(DateSelectorUtil.mediaMediumDate.string(from: date))
            var author = message.chatPeer(context.peerId)?.displayTitle ?? ""
            if let channel = coreMessageMainPeer(message) as? TelegramChannel, case .broadcast = channel.info {
                author = channel.displayTitle
            }
            fields["subtitle"] = .string(author)
            fields["consumed"] = message.attributes.lazy.compactMap { $0 as? ConsumableContentMessageAttribute }.first.map { .bool($0.consumed) }
            fields["instantVideo"] = .bool(file.isInstantVideo)
            if file.isInstantVideo, let representation = file.previewRepresentations.first {
                let image = TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
                fields["thumb"] = .string(store(id, .init(media: image, dimensions: representation.dimensions.size, signal: { [account = context.account] scale in
                    chatMessagePhoto(account: account, imageReference: reference, scale: scale)
                })))
            }
        }
        return fields
    }

    func links(_ message: Message) -> [String] { linkEntries(message).map(\.url) }
    private func linkEntries(_ message: Message) -> [(url: String, label: String)] {
        let text = message.text as NSString
        return (message.attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.first?.entities ?? []).compactMap { entity in
            func label() -> String? {
                guard entity.range.lowerBound >= 0, entity.range.upperBound <= text.length, !entity.range.isEmpty else { return nil }
                return text.substring(with: NSRange(entity.range))
            }
            switch entity.type {
            case let .TextUrl(url): return (url, label() ?? url)
            case .Email, .Url: return label().map { ($0, $0) }
            default: return nil
            }
        }
    }

    func hasInstantPage(_ message: Message) -> Bool {
        guard let webpage = message.anyMedia as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content,
              let page = content.instantPage, content.type != "telegram_album",
              !["instagram", "twitter", "telegram"].contains(content.websiteName?.lowercased() ?? "") else { return false }
        let blocks = page._parse().blocks
        if blocks.count == 3 {
            switch blocks[2] {
            case let .collage(_, caption), let .slideshow(_, caption):
                return AppActions.perform(.peerMediaHasNonEmptyRichText, context, caption.text) ?? false
            default:
                break
            }
        }
        return true
    }

    private func linkRow(_ message: Message, id: String, interface: any PeerMediaChatInteraction) -> [String: Value] {
        let links = linkEntries(message)
        let instant = hasInstantPage(message)
        var title = ""
        var subtitle = ""
        var initial = "H"
        var thumb: String?
        var previewLinks = false
        if let webpage = message.anyMedia as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
            previewLinks = true
            let host = URL(string: content.url)?.host ?? ""
            title = content.title ?? content.websiteName ?? host
            subtitle = content.text ?? ""
            initial = String((host.isEmpty ? content.url : host).prefix(1))
            let representations = content.image?.representations ?? content.file?.previewRepresentations ?? []
            if let representation = largestImageRepresentation(representations) {
                let image = TelegramMediaImage(imageId: webpage.webpageId, representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
                thumb = store(id, .init(media: image, dimensions: representation.dimensions.size, signal: { [account = context.account] scale in
                    chatWebpageSnippetPhoto(account: account, imageReference: reference, scale: scale, small: true)
                }))
            }
        } else if let url = links.first?.url {
            let host = URL(string: url)?.host
            title = host ?? url
            subtitle = message.text == url ? "" : message.text
            initial = host.map { String($0.prefix(1)) } ?? "L"
        }
        let records: [Value] = links.enumerated().map { index, entry in
            let link = chatLink(entry.url, interface: interface)
            var webURL: String?
            if let address = link.externalUrl,
               let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil {
                webURL = address
            }
            return .record(["id": .int(index), "url": .string(entry.url), "label": .string(entry.label), "webURL": webURL.map(Value.string) ?? .null])
        }

        let entities = previewLinks && !subtitle.isEmpty ? PeerMediaUIHooks.shared.previewLinks(subtitle, context, interface.openInfo).map(\.entity) : []
        return ["kind": .string("link"), "postedAt": .int(Int(message.timestamp)), "message": .string(message.text), "hasPage": .bool(previewLinks), "title": .string(title), "subtitle": .string(subtitle), "entities": LoomInputRichText.displayRecords(entities),
                "initial": .string(initial), "thumb": .string(thumb ?? ""), "instant": .bool(instant), "links": .list(records)]
    }

    func chatLink(_ url: String, interface: any PeerMediaChatInteraction) -> PeerMediaInAppLink {
        PeerMediaUIHooks.shared.inAppLink(
            url,
            context,
            interface.peerId,
            { id, toChat, postId, action in
                interface.openInfo(id, toChat, postId, action)
            },
            { settings in
                interface.applyProxy(settings)
            }
        )
    }

    func previewLink(_ url: String, message: Message, interface: any PeerMediaChatInteraction) -> Any? {
        guard let webpage = message.anyMedia as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content,
              let subtitle = content.text else { return nil }
        return PeerMediaUIHooks.shared.previewLinks(subtitle, context, interface.openInfo).first { $0.url == url }?.link
    }

    private func artworkKey(_ id: String) -> String {
        "peerMedia_\(chromeCache.revision)_\(id)"
    }

    private func store(_ key: String, _ item: LoomMediaImages.Item) -> String {
        let key = artworkKey(key)
        artwork.store(key, item)
        return LoomMediaImages.name(key)
    }

    static func staticImageItem(_ image: CGImage) -> LoomMediaImages.Item {
        let marker = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        return .init(media: marker, dimensions: nil, placeholder: image, signal: { _ in .complete() })
    }

    static func hex(_ color: NSColor) -> Value {
        .string(color.loomSRGBHex(uppercase: false, fallback: "clear"))
    }
}

struct PeerMediaListChromeCache {
    private struct Snapshot {
        let baseRecord: [String: Value]
        let artworkKeys: [String]
    }

    private struct DateRowKey: Hashable {
        let id: MessageId
        let timestamp: Int32
    }

    private(set) var revision = 0
    private var lastTheme: TelegramPresentationTheme?
    private var lastProfile: PeerMediaProfileColors?
    private var lastScale: CGFloat = 0
    private var snapshot: Snapshot?
    private var dateRowCache: [DateRowKey: Value] = [:]
    private var dateCache = PeerMediaDateCache()

    mutating func prepare(
        theme: TelegramPresentationTheme,
        profile: PeerMediaProfileColors?,
        tags: MessageTags,
        scale: CGFloat = System.backingScale,
        artwork: inout PeerMediaListPresentation.ArtworkChanges<LoomMediaImages.Item>
    ) -> (changed: Bool, revision: Int, baseRecord: [String: Value]) {
        let changed = snapshot == nil || lastTheme !== theme || lastProfile != profile || lastScale != scale
        if changed {
            revision += 1
            lastTheme = theme
            lastProfile = profile
            lastScale = scale
            snapshot = buildSnapshot(theme: theme, profile: profile, tags: tags, revision: revision, artwork: &artwork)
        } else if let snapshot {
            for key in snapshot.artworkKeys { artwork.retain(key) }
        }
        return (changed, revision, snapshot?.baseRecord ?? [:])
    }

    mutating func dateRow(id: MessageId, timestamp: Int32) -> Value {
        let key = DateRowKey(id: id, timestamp: timestamp)
        if let cached = dateRowCache[key] { return cached }
        if dateRowCache.count >= 512 { dateRowCache.removeAll(keepingCapacity: true) }
        let row: Value = .record([
            "id": .string("date_" + LoomMediaImages.key(id)),
            "kind": .string("date"),
            "title": .string(dateCache.title(for: timestamp)),
        ])
        dateRowCache[key] = row
        return row
    }

    private func buildSnapshot(
        theme: TelegramPresentationTheme,
        profile: PeerMediaProfileColors?,
        tags: MessageTags,
        revision: Int,
        artwork: inout PeerMediaListPresentation.ArtworkChanges<LoomMediaImages.Item>
    ) -> Snapshot {
        let (icon, kind): (CGImage, String) = switch tags {
        case .file: (theme.icons[.mediaEmptyFiles], "file")
        case .webPage: (theme.icons[.mediaEmptyLinks], "link")
        case .music: (theme.icons[.mediaEmptyMusic], "music")
        default: (theme.icons[.mediaEmptyMusic], "voice")
        }
        let searching = theme.icons[.emptySearch]
        let colors = theme.colors
        let voiceInk = profile?.backgroundColor ?? colors.fileActivityForeground

        var artworkKeys: [String] = []
        artworkKeys.reserveCapacity(8)
        func storeIcon(_ name: String, _ image: CGImage) -> String {
            let key = "peerMedia_\(revision)_\(name)"
            artwork.store(key, PeerMediaListPresentation.staticImageItem(image))
            artworkKeys.append(key)
            return LoomMediaImages.name(key)
        }
        let hex = PeerMediaListPresentation.hex

        let emptyImage = profile.map { LoomImageTransform.tinted(icon, color: $0.grayTextColor, space: deviceColorSpace) } ?? icon
        let searchImage = profile.map { LoomImageTransform.tinted(searching, color: $0.grayTextColor, space: deviceColorSpace) } ?? searching
        let selectedImage = profile?.selectedImage ?? theme.icons[.chatToggleSelected]
        let unselectedImage = profile?.unselectedImage ?? theme.icons[.chatToggleUnselected]
        let fileDownloadImage = profile.map { LoomImageTransform.tinted(theme.icons[.peerMediaDownloadFileStart], color: $0.accentColor, space: deviceColorSpace) } ?? theme.icons[.peerMediaDownloadFileStart]
        let filePauseImage = profile.map { LoomImageTransform.tinted(theme.icons[.peerMediaDownloadFilePause], color: $0.accentColor, space: deviceColorSpace) } ?? theme.icons[.peerMediaDownloadFilePause]
        let voicePauseImage = profile.map { _ in LoomImageTransform.tinted(theme.icons[.chatMusicPause], color: voiceInk, space: deviceColorSpace) } ?? theme.icons[.chatMusicPause]
        let instantImage = profile.map { LoomImageTransform.tinted(theme.icons[.chatInstantView], color: $0.grayTextColor, space: deviceColorSpace) } ?? theme.icons[.chatInstantView]

        var baseRecord: [String: Value] = [
            "background": profile.map { hex($0.backgroundColor) } ?? .string("card"),
            "emptyBackground": profile == nil ? .string("background") : hex(.clear),
            "dateBackground": profile == nil ? .string("background@0.8") : hex(.clear),
            "tinted": .bool(profile != nil),
            "text": profile.map { hex($0.textColor) } ?? .string("text"),
            "secondary": profile.map { hex($0.grayTextColor) } ?? .string("secondary"),
            "section": profile.map { hex($0.grayTextColor) } ?? .string("listGray"),
            "link": profile.map { hex($0.grayTextColor) } ?? .string("link"),
            "decimalSeparator": .string(NumberFormatter().decimalSeparator ?? "."),
            "captionHeight": .double(Double(TextSystem.singleLineHeight(for: theme.fonts.normal(12.5)))),
            "border": profile.map { hex($0.borderColor) } ?? .string("separator"),
            "accent": profile.map { hex($0.accentColor) } ?? .string("accent"),
            "voiceBackground": hex(profile?.accentColor ?? colors.fileActivityBackground),
            "voiceInk": hex(voiceInk),
            "instantBackground": hex(.blackTransparent),
            "hairline": .double(Double(CGFloat.borderSize)),
            "kind": .string(kind),
            "unsentFlag": .int(Int(MessageFlags.Unsent.rawValue)),
            "emptyIcon": .string(storeIcon("empty", emptyImage)),
            "emptyWidth": .double(Double(icon.backingSize.width)),
            "emptyHeight": .double(Double(icon.backingSize.height)),
            "searchIcon": .string(storeIcon("search", searchImage)),
            "searchWidth": .double(Double(searching.backingSize.width)),
            "searchHeight": .double(Double(searching.backingSize.height)),
            "selectedImage": .string(storeIcon("selected", selectedImage)),
            "unselectedImage": .string(storeIcon("unselected", unselectedImage)),
            "fileDownload": .string(storeIcon("download", fileDownloadImage)),
            "filePause": .string(storeIcon("downloadPause", filePauseImage)),
            "voicePause": .string(storeIcon("voicePause", voicePauseImage)),
            "instantIcon": .string(storeIcon("instant", instantImage)),
        ]
        if kind == "music", let profile {
            let note = TelegramThemeHooks.shared.image(.iconMusicPlayerSmallAlbumArtPlaceholder)
            if let image = note._cgImage {
                baseRecord["note"] = .string(storeIcon("note", image))
                baseRecord["noteWidth"] = .double(note.size.width)
                baseRecord["noteHeight"] = .double(note.size.height)
            }
            baseRecord["thumbFill"] = hex(profile.grayForeground)
        } else if kind == "link" {
            baseRecord["thumbFill"] = profile.map { hex($0.grayForeground) } ?? .string("background")
        }
        return Snapshot(baseRecord: baseRecord, artworkKeys: artworkKeys)
    }
}
