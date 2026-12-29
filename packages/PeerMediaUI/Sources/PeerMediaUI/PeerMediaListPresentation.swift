import FeatureNavigation
import AppAnalytics
import ChatCore
import TelegramMedia
import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import ChatModeTypes
import PlatformServices
import SharedMediaRows
import SwiftSignalKit
import Colors
import TelegramContext
import TelegramCore
import TelegramMediaImages

import TelegramTheme
import TelegramUtils

final class PeerMediaListPresentation {
    let images: LoomMediaImages
    private let context: any AccountContextProtocol
    private let tags: EngineMessage.Tags
    private var artwork = ArtworkChanges<LoomMediaImages.Item>()
    private var chromeCache = PeerMediaListChromeCache()
    private var lastPeer: EngineRawPeer?
    private var lastCachedData: EngineCachedPeerData?
    private var rowCache: [String: CachedRow] = [:]

    private struct RowSignature: Equatable {
        let stableId: UInt32
        let stableVersion: UInt32
        let status: EngineMediaResourceStatus?
        let complete: Bool
        let hasVideo: Bool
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
            retained.reserveCapacity(previous.count)
        }

        mutating func retain(_ key: String) {
            retained.insert(key)
        }

        mutating func store(_ key: String, _ item: Item) {
            updates[key] = item
        }

        mutating func finish() -> [String] {
            retained.formUnion(updates.keys)
            let removed = Array(previous.subtracting(retained))
            previous = retained
            retained = []
            return removed
        }
    }

    init(context: any AccountContextProtocol, tags: EngineMessage.Tags, images: LoomMediaImages) {
        self.context = context
        self.tags = tags
        self.images = images
    }

    var analytics: AnalyticsScreen {
        switch tags {
        case .file: return .peerInfoMediaFiles
        case .webPage: return .peerInfoMediaLinks
        case .music: return .peerInfoMediaMusic
        default: return .peerInfoMediaVoice
        }
    }

    func record(_ data: PeerMediaUpdate, resource: (String) -> PeerMediaRowResourceState?, onStage: Bool, interface: ChatInteraction, theme: TelegramPresentationTheme, profile: ProfileColors?, query: String) -> Value {
        artwork.begin()
        let chrome = chromeCache.prepare(theme: theme, profile: profile, tags: tags, artwork: &artwork)
        let peer = interface.presentation.peer
        let cachedData = interface.presentation.cachedData
        if chrome.changed || !PeerMediaHistorySupport.samePeer(lastPeer, peer) || !PeerMediaHistorySupport.sameCachedData(lastCachedData, cachedData) {
            rowCache.removeAll()
            lastPeer = peer
            lastCachedData = cachedData
        }
        var nextCache = Dictionary<String, CachedRow>(minimumCapacity: data.items.count)
        let rows: [Value] = data.items.map { message in
            let id = LoomMediaImages.key(message.id)
            let state = resource(id)
            let signature = RowSignature(stableId: message.stableId, stableVersion: message.stableVersion,
                status: state?.status, complete: state?.complete == true, hasVideo: state?.videoPath != nil)
            if let cached = rowCache[id], cached.signature == signature {
                if let key = cached.artworkKey { artwork.retain(key) }
                nextCache[id] = cached
                return cached.value
            }
            let value: Value = .record(row(message, id: id, status: signature.status, complete: signature.complete, hasVideo: signature.hasVideo,
                                           interface: interface, theme: theme, profile: profile))
            let artworkKey = artworkKey(id)
            nextCache[id] = CachedRow(signature: signature, value: value, artworkKey: artwork.updates[artworkKey] == nil ? nil : artworkKey)
            return value
        }

        var fields = chrome.baseRecord
        fields["ready"] = .bool(true)
        fields["loading"] = .bool(data.loading)
        fields["index"] = data.index
        fields["query"] = .string(query)
        fields["timeDifference"] = .double(context.timeDifference)
        fields["rows"] = .list(rows)
        fields["selected"] = interface.presentation.selectionState.map { PeerMediaScope.selected($0.selectedIds, indexed: data.messages).loomValue }
        fields["onStage"] = .bool(onStage)
        fields["plain"] = .bool(PeerMediaRowPosition.isPlainMode)
        rowCache = nextCache
        let removed = artwork.finish()
        if !removed.isEmpty {
            images.remove(removed)
        }
        if !artwork.updates.isEmpty {
            images.update(artwork.updates)
        }
        return .record(fields)
    }

    static func copyProtected(_ message: EngineRawMessage, cachedData: EngineCachedPeerData?) -> Bool {
        message.containsSecretMedia || message.isCopyProtected(cachedData: cachedData)
    }

    private func row(_ message: EngineRawMessage, id: String, status: EngineMediaResourceStatus?, complete: Bool, hasVideo: Bool, interface: ChatInteraction, theme: TelegramPresentationTheme, profile: ProfileColors?) -> [String: Value] {
        let file = message.anyMedia as? TelegramMediaFile
        var fields: [String: Value] = [
            "id": .string(id),
            "fileProtected": file.map { _ in .bool(Self.copyProtected(message, cachedData: interface.presentation.cachedData)) } ?? .null,
            "complete": .bool(complete),
            "canForward": .bool(canForwardMessage(message, chatInteraction: interface)),
            "canDelete": .bool(canDeleteMessage(message, account: context.account, chatLocation: interface.chatLocation, mode: .history)),
            "rich": .bool(isRichSharedMediaItem(message)),
            "uploadFlags": .int(Int(message.flags.intersection([.Unsent, .Failed]).rawValue)),
            "status": .string(""),
            "hasVideo": .bool(hasVideo),
            "progress": .int(0),
            "postedAt": .int(Int(message.timestamp)),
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

        let kind = SharedMediaRow(tags)
        if kind == .link {
            return fields.merging(linkRow(message, id: id, interface: interface)) { _, value in value }
        }
        let author = kind == .voice ? message.chatPeer(context.peerId)?.displayTitle : nil
        if kind == .voice, let channel = coreMessageMainPeer(message) as? TelegramChannel, case .broadcast = channel.info {
            fields["broadcastTitle"] = .string(channel.displayTitle)
        }
        fields.merge(kind.fields(file, attributes: message.attributes, author: author ?? "")) { _, value in value }
        guard let file else { return fields }
        switch kind {
        case .file:
            if let thumb = LoomMediaImages.Item.messageThumbnail(account: context.account, message: message, isCovered: context.coversMedia(of: message)) {
                fields["thumb"] = .string(store(id, thumb))
                fields["hasDimensions"] = .bool(thumb.dimensions != nil)
            }
        case .music:
            let placeholder = profile == nil ? theme.icons[.playerMusicPlaceholder] : nil
            if let resource = peerMediaMusicArtworkResource(file) {
                let reference = peerMediaMusicArtworkReference(file, message: EngineMessage(message), resource: resource)
                fields["thumb"] = .string(store(id, .init(media: file, dimensions: CGSize(width: 40, height: 40), placeholder: placeholder, signal: { [account = context.account] scale in
                    chatMessageImageFile(account: account, fileReference: reference, scale: scale)
                })))
            } else if let placeholder {
                fields["thumb"] = .string(store(id, Self.staticImageItem(placeholder)))
            }
        case .voice, .link:
            if file.isInstantVideo, !message.containsSecretMedia, let representation = file.previewRepresentations.first {
                let image = TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
                fields["thumb"] = .string(store(id, .init(media: image, dimensions: representation.dimensions.size, signal: { [account = context.account] scale in
                    chatMessagePhoto(account: account, imageReference: reference, scale: scale)
                })))
            }
        }
        return fields
    }

    private func linkRow(_ message: EngineRawMessage, id: String, interface: ChatInteraction) -> [String: Value] {
        let row = SharedMediaRow.covered(message.shownText, webpage: message.anyMedia as? TelegramMediaWebpage,
                                         firstPage: message.media.lazy.compactMap { $0 as? TelegramMediaWebpage }.first)
        var fields = SharedMediaRow.linkFields(row, webURL: { url in
            guard case let .external(address, _) = self.chatLink(url, interface: interface),
                  let web = URL(string: address), ["http", "https"].contains(web.scheme?.lowercased() ?? ""), web.host != nil else { return nil }
            return address
        })
        fields["instant"] = .bool(SharedMediaRow.hasInstantPage(row.webpage))
        fields["copyProtected"] = .bool(message.isCopyProtected(cachedData: interface.presentation.cachedData))
        fields["entities"] = LoomInputRichText.displayRecords([])
        guard let webpage = row.webpage, case let .Loaded(content) = webpage.content else { return fields }
        if let text = content.text, !text.isEmpty {
            fields["entities"] = LoomInputRichText.displayRecords(previewLinks(in: text, interface: interface).map(\.entity))
        }
        if let representation = largestImageRepresentation(content.image?.representations ?? content.file?.previewRepresentations ?? []) {
            let image = TelegramMediaImage(imageId: webpage.webpageId, representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
            fields["thumb"] = .string(store(id, .init(media: image, dimensions: representation.dimensions.size, signal: { [account = context.account] scale in
                chatWebpageSnippetPhoto(account: account, imageReference: reference, scale: scale, small: true)
            })))
        }
        return fields
    }

    func chatLink(_ url: String, interface: ChatInteraction) -> inAppLink {
        inApp(for: url as NSString, context: context, peerId: interface.peerId, openInfo: interface.openInfo, applyProxy: interface.applyProxy)
    }

    private func previewLinks(in text: String, interface: ChatInteraction) -> [(entity: MessageTextEntity, url: String, link: inAppLink)] {
        detectedTextLinks(in: text).map { match in
            let link = inApp(for: match.text as NSString, context: context, openInfo: interface.openInfo)
            let entity = MessageTextEntity(range: match.range.location ..< NSMaxRange(match.range), type: .TextUrl(url: link.link))
            return (entity, link.link, link)
        }
    }

    func previewLink(_ url: String, webpage: TelegramMediaWebpage?, interface: ChatInteraction) -> inAppLink? {
        guard case let .Loaded(content)? = webpage?.content,
              let subtitle = content.text else { return nil }
        return previewLinks(in: subtitle, interface: interface).first { $0.url == url }?.link
    }

    private func artworkKey(_ id: String) -> String {
        "peerMedia_\(chromeCache.revision)_\(id)"
    }

    private func store(_ key: String, _ item: LoomMediaImages.Item) -> String {
        let key = artworkKey(key)
        artwork.store(key, item)
        return LoomMediaImages.name(key)
    }

    static func staticImageItem(_ image: LoomPixelImage) -> LoomMediaImages.Item {
        let marker = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 0), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        return .init(media: marker, dimensions: nil, placeholder: image, signal: { _ in .complete() })
    }

    static func hex(_ color: PlatformColor) -> Value {
        .string(color.loomSRGBHex(uppercase: false))
    }
}

struct PeerMediaListChromeCache {
    private var baseRecord: [String: Value] = [:]
    private var artworkKeys: [String] = []
    private(set) var revision = 0
    private var lastTheme: TelegramPresentationTheme?
    private var lastProfile: ProfileColors?
    private var lastScale: CGFloat = 0

    func dateRow(id: EngineMessage.Id, timestamp: Int32) -> Value {
        .record(["id": .string("date_" + LoomMediaImages.key(id)), "kind": .string("date"), "timestamp": .int(Int(timestamp))])
    }

    mutating func prepare(
        theme: TelegramPresentationTheme,
        profile: ProfileColors?,
        tags: EngineMessage.Tags,
        scale: CGFloat = System.backingScale,
        artwork: inout PeerMediaListPresentation.ArtworkChanges<LoomMediaImages.Item>
    ) -> (changed: Bool, revision: Int, baseRecord: [String: Value]) {
        if lastTheme === theme, lastProfile == profile, lastScale == scale {
            for key in artworkKeys { artwork.retain(key) }
            return (false, revision, baseRecord)
        }
        revision += 1
        lastTheme = theme
        lastProfile = profile
        lastScale = scale
        artworkKeys.removeAll(keepingCapacity: true)
        func storeIcon(_ name: String, _ image: LoomPixelImage) -> Value {
            let key = "peerMedia_\(revision)_\(name)"
            artwork.store(key, PeerMediaListPresentation.staticImageItem(image))
            artworkKeys.append(key)
            return .string(LoomMediaImages.name(key))
        }
        func tinted(_ image: LoomPixelImage) -> LoomPixelImage {
            profile.map { LoomImageTransform.tinted(image, color: $0.grayTextColor.cgColor, space: deviceColorSpace) } ?? image
        }
        let kind = SharedMediaRow(tags)
        let icon = theme.icons[kind == .file ? .mediaEmptyFiles : kind == .link ? .mediaEmptyLinks : .mediaEmptyMusic]
        let colors = theme.colors
        let hex = PeerMediaListPresentation.hex
        baseRecord = [
            "captionHeight": .double(Double(LoomCoreTextBackend.LabelLayout(.init("A", font: theme.fonts.normal(12.5))).size.height)),
            "voiceBackground": hex(colors.fileActivityBackground),
            "voiceInk": hex(colors.fileActivityForeground),
            "instantBackground": hex(.blackTransparent),
            "hairline": .double(Double(CGFloat.borderSize)),
            "kind": .string(kind.rawValue),
            "unsentFlag": .int(Int(EngineMessage.Flags.Unsent.rawValue)),
            "emptyIcon": storeIcon("empty", tinted(icon)),
            "emptyWidth": .double(Double(icon.backingSize.width)),
            "emptyHeight": .double(Double(icon.backingSize.height)),
            "searchIcon": storeIcon("search", tinted(theme.icons[.emptySearch])),
            "selectedImage": storeIcon("selected", profile?.selectedImage ?? theme.icons[.chatToggleSelected]),
            "unselectedImage": storeIcon("unselected", profile?.unselectedImage ?? theme.icons[.chatToggleUnselected]),
        ]
        if let profile {
            baseRecord["colors"] = .record(["background": hex(profile.backgroundColor), "text": hex(profile.textColor), "secondary": hex(profile.grayTextColor),
                                            "border": hex(profile.borderColor), "accent": hex(profile.accentColor), "fill": hex(profile.grayForeground)])
        }
        if kind == .music, profile != nil {
            let note = themeImage(.iconMusicPlayerSmallAlbumArtPlaceholder)
            if let image = note.cgImage {
                baseRecord["note"] = storeIcon("note", image)
                baseRecord["noteWidth"] = .double(note.size.width)
                baseRecord["noteHeight"] = .double(note.size.height)
            }
        }
        return (true, revision, baseRecord)
    }
}
