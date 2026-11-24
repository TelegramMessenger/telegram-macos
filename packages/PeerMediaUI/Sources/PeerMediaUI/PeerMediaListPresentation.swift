import AppAnalytics
import AudioPlayerCore
import ChatUI
import Cocoa
import CoreText
import FoundationUtils
import InputDataUI
import Localization
import LoomCore
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils

public extension AppAction where Input == RichText, Output == Bool {
    static var peerMediaHasNonEmptyRichText: Self { .init("peerMedia.hasNonEmptyRichText") }
}

final class PeerMediaListPresentation {
    let images: LoomMediaImages
    private let context: any AccountContextProtocol
    private let tags: MessageTags
    private var artwork: [String: LoomMediaImages.Item] = [:]
    private var priorArtwork: Set<String> = []
    private var revision = 0
    private var lastTheme: TelegramPresentationTheme?
    private var lastProfile: PeerMediaProfileColors?
    private var lastPeer: Peer?
    private var lastCachedData: CachedPeerData?
    private var rowsRevision = 0
    private var rowCache: [String: CachedRow] = [:]
    private var musicPlaceholder: CGImage?

    private struct RowSignature: Equatable {
        let stableId: UInt32
        let stableVersion: UInt32
        let status: MediaResourceStatus?
        let complete: Bool
        let needsSave: Bool
        let instantReady: Bool
        let border: Bool
        let corners: Int
        let selected: Bool
        let revision: Int
        let rowsRevision: Int
    }

    private struct CachedRow {
        let signature: RowSignature
        let value: Value
        let artwork: LoomMediaImages.Item?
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

    func record(entries: [PeerMediaSharedEntry], status: (String) -> MediaResourceStatus?, complete: (String) -> Bool, needsSave: (String) -> Bool = { _ in false }, instantReady: (String) -> Bool = { _ in false }, interface: ChatInteraction, theme: TelegramPresentationTheme, profile: PeerMediaProfileColors?, ready: Bool, loading: Bool, provider: String, scrollReset: Int = 0) -> Value {
        if lastTheme !== theme || lastProfile != profile {
            revision += 1
            lastTheme = theme
            lastProfile = profile
            musicPlaceholder = nil
        }
        let peer = interface.presentation.peer
        let cachedData = interface.presentation.cachedData
        if !samePeer(lastPeer, peer) || !sameCachedData(lastCachedData, cachedData) {
            rowsRevision += 1
            lastPeer = peer
            lastCachedData = cachedData
        }
        artwork.removeAll(keepingCapacity: true)
        var nextCache: [String: CachedRow] = [:]
        nextCache.reserveCapacity(entries.count)
        let icon: CGImage
        let text: String
        switch tags {
        case .file:
            icon = theme.icons.mediaEmptyFiles
            text = L.peer.mediaSharedFilesEmptyList1
        case .webPage:
            icon = theme.icons.mediaEmptyLinks
            text = L.peer.mediaSharedLinksEmptyList
        case .music:
            icon = theme.icons.mediaEmptyMusic
            text = L.peer.mediaSharedMusicEmptyList
        default:
            icon = theme.icons.mediaEmptyMusic
            text = L.peer.mediaSharedVoiceEmptyList
        }
        let searching = theme.icons.emptySearch
        let colors = theme.colors
        let voiceInk = profile?.backgroundColor ?? colors.fileActivityForeground

        let rows: [Value] = entries.enumerated().compactMap { index, entry in
            switch entry {
            case let .date(date):
                let title = DateSelectorUtil.mediaDate.string(from: Date(timeIntervalSince1970: TimeInterval(date.timestamp))).uppercased()
                return .record(["id": .string("date_" + LoomMediaImages.key(date.id)), "kind": .string("date"), "title": .string(title)])
            case let .messageEntry(message, _, type):
                let id = LoomMediaImages.key(message.id)
                let hasNext = index + 1 < entries.count && entries[index + 1].message != nil
                let top = type.roundsTop, bottom = type.roundsBottom
                let signature = RowSignature(stableId: message.stableId, stableVersion: message.stableVersion, status: status(id), complete: complete(id), needsSave: needsSave(id), instantReady: instantReady(id),
                                             border: type.hasBorder && hasNext, corners: (top ? 1 : 0) | (bottom ? 2 : 0), selected: interface.presentation.isSelectedMessageId(message.id),
                                             revision: revision, rowsRevision: rowsRevision)
                let artworkKey = artworkKey(id)
                if let cached = rowCache[id], cached.signature == signature {
                    if let item = cached.artwork { artwork[artworkKey] = item }
                    nextCache[id] = cached
                    return cached.value
                }
                var fields = row(message, id: id, status: signature.status, complete: signature.complete, needsSave: signature.needsSave, instantReady: signature.instantReady, border: signature.border, interface: interface, theme: theme, profile: profile)
                fields["topRadius"] = .int(top ? 20 : 0)
                fields["bottomRadius"] = .int(bottom ? 20 : 0)
                let value: Value = .record(fields)
                nextCache[id] = CachedRow(signature: signature, value: value, artwork: artwork[artworkKey])
                return value
            case .sectionId, .emptySearchEntry:
                return nil
            }
        }

        let value: Value = .record([
            "ready": .bool(ready),
            "loading": .bool(loading),
            "mode": .string(provider),
            "reset": .int(scrollReset),
            "rows": .list(rows),
            "selecting": .bool(interface.presentation.isSelecting),
            "background": color(profile?.backgroundColor ?? colors.background),
            "emptyBackground": color(profile == nil ? colors.listBackground : .clear),
            "dateBackground": color(profile == nil ? colors.listBackground.withAlphaComponent(0.8) : .clear),
            "text": color(profile?.textColor ?? colors.text),
            "secondary": color(profile?.grayTextColor ?? colors.grayText),
            "section": color(profile?.grayTextColor ?? colors.listGrayText),
            "link": color(profile?.grayTextColor ?? colors.link),
            "fileFinderLink": color(colors.link),
            "fileCaptionTop": .double(Double(38 - TextSystem.singleLineHeight(for: theme.fonts.normal(12.5)))),
            "border": color(profile?.borderColor ?? colors.border),
            "accent": color(profile?.accentColor ?? colors.accent),
            "voiceBackground": color(profile?.accentColor ?? colors.fileActivityBackground),
            "voiceInk": color(voiceInk),
            "instantBackground": color(.blackTransparent),
            "hairline": .double(Double(CGFloat.borderSize)),
            "emptyText": .string(text),
            "emptyIcon": .string(store("empty", profile.map { icon.highlight(color: $0.grayTextColor) } ?? icon)),
            "emptyWidth": .double(Double(icon.backingSize.width)),
            "emptyHeight": .double(Double(icon.backingSize.height)),
            "searchIcon": .string(store("search", profile.map { searching.highlight(color: $0.grayTextColor) } ?? searching)),
            "searchWidth": .double(Double(searching.backingSize.width)),
            "searchHeight": .double(Double(searching.backingSize.height)),
            "selectedImage": .string(store("selected", profile?.selectedImage ?? theme.icons.chatToggleSelected)),
            "unselectedImage": .string(store("unselected", profile?.unselectedImage ?? theme.icons.chatToggleUnselected)),
            "fileDownload": .string(store("download", profile.map { theme.icons.peerMediaDownloadFileStart.highlight(color: $0.accentColor) } ?? theme.icons.peerMediaDownloadFileStart)),
            "filePause": .string(store("downloadPause", profile.map { theme.icons.peerMediaDownloadFilePause.highlight(color: $0.accentColor) } ?? theme.icons.peerMediaDownloadFilePause)),
            "voicePause": .string(store("voicePause", profile.map { _ in theme.icons.chatMusicPause.highlight(color: voiceInk) } ?? theme.icons.chatMusicPause)),
            "instantIcon": .string(store("instant", profile.map { theme.icons.chatInstantView.highlight(color: $0.grayTextColor) } ?? theme.icons.chatInstantView)),
        ])
        rowCache = nextCache
        let keys = Set(artwork.keys)
        images.remove(Array(priorArtwork.subtracting(keys)))
        images.update(artwork)
        priorArtwork = keys
        return value
    }

    func copyProtected(_ message: Message, interface: ChatInteraction) -> Bool {
        message.isCopyProtected() || message.peers[message.id.peerId]?.isCopyProtected(cachedData: interface.presentation.cachedData) == true
    }

    private func row(_ message: Message, id: String, status: MediaResourceStatus?, complete: Bool, needsSave: Bool, instantReady: Bool, border: Bool, interface: ChatInteraction, theme: TelegramPresentationTheme, profile: PeerMediaProfileColors?) -> [String: Value] {
        let file = message.anyMedia as? TelegramMediaFile
        let canSave = file != nil && !copyProtected(message, interface: interface)
        var fields: [String: Value] = [
            "id": .string(id),
            "canSave": .bool(canSave),
            "canFinder": .bool(canSave && complete),
            "needsSave": .bool(canSave && complete && needsSave),
            "canForward": .bool(canForwardMessage(message, chatInteraction: interface)),
            "canDelete": .bool(canDeleteMessage(message, account: context.account, chatLocation: interface.chatLocation, mode: .history)),
            "selected": .bool(interface.presentation.isSelectedMessageId(message.id)),
            "unsent": .bool(message.flags.contains(.Unsent) && !message.flags.contains(.Failed)),
            "border": .bool(border),
            "status": .string(""),
            "instantReady": .bool(instantReady),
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
            return fields.merging(linkRow(message, id: id, interface: interface, theme: theme, profile: profile)) { _, value in value }
        }
        guard let file else {
            fields["kind"] = .string("unsupported")
            return fields
        }
        let date = Date(timeIntervalSince1970: TimeInterval(message.timestamp) - context.timeDifference)
        switch tags {
        case .file:
            fields["kind"] = .string("file")
            fields["title"] = .string(file.fileName ?? L.media.unknownFileName)
            fields["subtitle"] = .string("\(dataSizeString(file.size ?? 0, formatting: DataSizeStringFormatting.current)) • \(DateSelectorUtil.mediaFileDate.string(from: date))")
            if let thumb = LoomMediaImages.Item.messageThumbnail(account: context.account, message: message) {
                fields["thumb"] = .string(store(id, thumb))
                fields["radius"] = .int(thumb.dimensions == nil ? 0 : 5)
            }
        case .music:
            fields["kind"] = .string("music")
            fields["radius"] = .int(8)
            let (title, performer) = file.musicText
            fields["title"] = .string(title)
            if !performer.isEmpty {
                fields["subtitle"] = .string(file.duration.map { timerText(Int($0)) + " • " + performer } ?? performer)
            } else if let size = file.size {
                fields["subtitle"] = .string(String.prettySized(with: size))
            }
            let placeholder = musicPlaceholder(theme: theme, profile: profile)
            if let resource = peerMediaMusicArtworkResource(file) {
                let reference = peerMediaMusicArtworkReference(file, message: message, resource: resource)
                fields["thumb"] = .string(store(id, .init(media: file, dimensions: PeerMediaIconSize, placeholder: placeholder, signal: { [account = context.account] scale in
                    chatMessageImageFile(account: account, fileReference: reference, scale: scale)
                })))
            } else {
                fields["thumb"] = .string(store(id, placeholder))
            }
        default:
            fields["kind"] = .string("voice")
            fields["title"] = .string(DateSelectorUtil.mediaMediumDate.string(from: date))
            var author = message.chatPeer(context.peerId)?.displayTitle ?? ""
            if let channel = coreMessageMainPeer(message) as? TelegramChannel, case .broadcast = channel.info {
                author = channel.displayTitle
            }
            fields["subtitle"] = .string(author)
            fields["unread"] = .bool(message.attributes.compactMap { $0 as? ConsumableContentMessageAttribute }.first?.consumed != true)
            fields["instantVideo"] = .bool(file.isInstantVideo)
            if file.isInstantVideo, let representation = file.previewRepresentations.first {
                let image = TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
                fields["thumb"] = .string(store(id, .init(media: image, dimensions: representation.dimensions.size, signal: { [account = context.account] scale in
                    chatMessagePhoto(account: account, imageReference: reference, scale: scale)
                })))
                fields["radius"] = .int(20)
            }
        }
        return fields
    }

    func links(_ message: Message) -> [String] {
        guard let attribute = message.attributes.compactMap({ $0 as? TextEntitiesMessageAttribute }).first else { return [] }
        let text = message.text as NSString
        return attribute.entities.compactMap { entity in
            switch entity.type {
            case let .TextUrl(url):
                return url
            case .Email, .Url:
                guard entity.range.lowerBound >= 0, entity.range.upperBound <= text.length, !entity.range.isEmpty else { return nil }
                return text.substring(with: NSRange(entity.range))
            default:
                return nil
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

    private func linkRow(_ message: Message, id: String, interface: ChatInteraction, theme: TelegramPresentationTheme, profile: PeerMediaProfileColors?) -> [String: Value] {
        let links = links(message)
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
        } else if let url = links.first {
            let host = URL(string: url)?.host
            title = host ?? url
            subtitle = message.text == url ? "" : message.text
            initial = host.map { String($0.prefix(1)) } ?? "L"
        }
        if thumb == nil, let image = Self.emptyLinkThumbnail(color: profile?.grayForeground ?? theme.colors.listBackground,
                                                            textColor: profile?.grayTextColor ?? theme.colors.listGrayText,
                                                            initial: initial.uppercased()) {
            thumb = store(id, image)
        }
        let records: [Value] = links.enumerated().map { index, text in
            let link = chatLink(text, interface: interface)
            var target = text
            var route = "chat"
            if case let .external(address, _) = link.chatHistoryInAppLink,
               let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil {
                target = address
                route = "web"
            }
            return .record(["id": .int(index), "url": .string(text), "target": .string(target), "route": .string(instant ? "instant" : route)])
        }

        var spans: [Value] = []
        if !title.isEmpty { spans.append(.record(["text": .string(title), "size": .int(13), "weight": .string("medium")])) }
        if !subtitle.isEmpty {
            let attributed = previewText(subtitle, interface: interface)
            if !title.isEmpty { spans.append(.record(["text": .string("\n")])) }
            attributed.enumerateAttribute(.link, in: NSRange(location: 0, length: attributed.length)) { link, range, _ in
                var span: [String: Value] = ["text": .string((attributed.string as NSString).substring(with: range)), "size": .int(12)]
                if previewLinks, let link = link as? any ChatHistoryInAppLinkValue {
                    span["link"] = .string(link.link)
                    span["color"] = color(profile?.grayTextColor ?? theme.colors.link)
                }
                spans.append(.record(span))
            }
        }
        return ["kind": .string("link"), "title": .string(title), "subtitle": .string(subtitle), "spans": .list(spans),
                "thumb": .string(thumb ?? ""), "radius": .int(5), "instant": .bool(instant), "links": .list(records)]
    }

    func chatLink(_ url: String, interface: ChatInteraction) -> any ChatHistoryInAppLinkValue {
        ChatHistoryLink.inApp(for: url as NSString, context: context, peerId: interface.peerId,
                              openInfo: interface.openInfo, applyProxy: interface.applyProxy, confirm: false)
    }

    func previewLink(_ url: String, message: Message, interface: ChatInteraction) -> (any ChatHistoryInAppLinkValue)? {
        guard let webpage = message.anyMedia as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content,
              let subtitle = content.text else { return nil }
        let attributed = previewText(subtitle, interface: interface)
        var result: (any ChatHistoryInAppLinkValue)?
        attributed.enumerateAttribute(.link, in: NSRange(location: 0, length: attributed.length)) { value, _, stop in
            if let link = value as? any ChatHistoryInAppLinkValue, link.link == url {
                result = link
                stop.pointee = true
            }
        }
        return result
    }

    private func previewText(_ text: String, interface: ChatInteraction) -> NSAttributedString {
        let attributed = NSMutableAttributedString(string: text)
        ChatHistoryLink.detectLinks(attributed, type: [.Links], context: context, openInfo: interface.openInfo)
        return attributed
    }

    private func musicPlaceholder(theme: TelegramPresentationTheme, profile: PeerMediaProfileColors?) -> CGImage {
        if let musicPlaceholder { return musicPlaceholder }
        let image = profile.map { profile in
            generateImage(PeerMediaIconSize, contextGenerator: { size, graphics in
                graphics.setFillColor(profile.grayForeground.cgColor)
                graphics.fill(size.bounds)
                let icon = TelegramThemeHooks.shared.image(.iconMusicPlayerSmallAlbumArtPlaceholder).precomposed(profile.grayTextColor)
                graphics.draw(icon, in: size.bounds.focus(icon.backingSize))
            }) ?? theme.icons.playerMusicPlaceholder
        } ?? theme.icons.playerMusicPlaceholder
        musicPlaceholder = image
        return image
    }

    private static func emptyLinkThumbnail(color: NSColor, textColor: NSColor, initial: String) -> CGImage? {
        let text = NSAttributedString.initialize(string: initial.isEmpty ? "L" : initial, color: textColor, font: .bold(.huge))
        let scale = System.backingScale
        return generateImage(PeerMediaIconSize, contextGenerator: { size, context in
            let bounds = CGRect(origin: .zero, size: size)
            context.clear(bounds)
            context.round(size, .cornerRadius)
            context.setFillColor(color.cgColor)
            context.fill(bounds)

            guard let layout = TextSystem.shapeAttributedText(text, maxWidth: size.width - 4, alignment: .leading,
                                                               lineLimit: 1, truncation: .middle),
                  let line = layout.lines.first else { return }
            let width = layout.size.width
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: floorToScreenPixels(scale, (size.width - width) / 2),
                                           y: floorToScreenPixels(scale, (size.height - width) / 2))
            CTLineDraw(line, context)
        }, scale: scale)
    }

    private func samePeer(_ lhs: Peer?, _ rhs: Peer?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case let (l?, r?): return l === r || l.isEqual(r)
        default: return false
        }
    }

    private func sameCachedData(_ lhs: CachedPeerData?, _ rhs: CachedPeerData?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case let (l?, r?): return l === r || l.isEqual(to: r)
        default: return false
        }
    }

    private func artworkKey(_ id: String) -> String {
        "peerMedia_\(revision)_\(id)"
    }

    private func store(_ key: String, _ item: LoomMediaImages.Item) -> String {
        let key = artworkKey(key)
        artwork[key] = item
        return LoomMediaImages.name(key)
    }

    private func store(_ key: String, _ image: CGImage) -> String {
        let marker = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        return store(key, .init(media: marker, dimensions: nil, placeholder: image, signal: { _ in .complete() }))
    }

    private func color(_ color: NSColor) -> Value {
        .string(color.loomSRGBHex(uppercase: false, fallback: "clear"))
    }
}
