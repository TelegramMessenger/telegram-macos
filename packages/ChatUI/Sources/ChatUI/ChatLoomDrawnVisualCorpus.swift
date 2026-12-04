#if DEBUG || LOOM_BENCH
import Cocoa
import Postbox
import TelegramCore
import TelegramMediaResources

public enum ChatLoomDrawnVisualCorpus {
    static let resourceBase: Int64 = 992_000_000
    static let albumBase: Int64 = 7_771_000_000

    static let visual: Set<ChatBubbleCorpus.Family> = [.photo, .video, .gif, .album, .paid, .map, .captions, .rtl]

    static let families: [ChatBubbleCorpus.Family: ChatLoomBubbleFamilies] = [
        .photo: [.visual, .captions, .links, .entities, .headers, .avatars, .status],
        .video: [.visual, .captions, .links, .entities, .headers, .avatars, .status],
        .gif: [.visual, .captions, .links, .entities, .headers, .avatars, .status],
        .album: [.visual, .captions, .links, .entities, .headers, .avatars, .status],
        .paid: [.visual, .captions, .links, .entities, .headers, .avatars, .status],
        .map: [.visual, .captions, .links, .entities, .headers, .avatars, .status],
        .captions: [.visual, .captions, .links, .entities, .headers, .avatars, .status],
        .sending: [.sending, .avatars, .links, .entities],
        .psa: [.psa, .headers, .avatars, .links, .entities],
        .via: [.via, .headers, .stickers, .avatars, .links, .entities],
        .factcheck: [.factCheck, .avatars, .links, .entities],
        .authorstatus: [.authorStatus, .headers, .avatars, .links, .entities]
    ]

    static let bot = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_830)), accessHash: nil, firstName: "Bubble Bot", lastName: nil, username: "bubblelabbot", phone: nil, photo: [], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [TelegramPeerUsername(flags: [.isEditable, .isActive], username: "bubblelabbot")], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

    public static let statusMembers: [TelegramUser] = [
        status(7_770_831, "Premium", flags: [.isPremium], verification: nil),
        status(7_770_832, "Verified", flags: [.isVerified], verification: nil),
        status(7_770_833, "Scam", flags: [.isScam], verification: nil),
        status(7_770_834, "Badge", flags: [], verification: 5_368_324_170_671_202_286),
        status(7_770_835, "Fake", flags: [.isFake, .isPremium], verification: nil),
        status(7_770_836, "🇷🇺 The Club 100 - Криптовалютый окоп, нейро полигон, геймерский клуб и долгое длинное имя", flags: [.isPremium, .isVerified], verification: nil)
    ]

    static var peers: [Peer] { [bot as Peer, ChatLoomDrawnRTLCorpus.forwardSource as Peer] + statusMembers.map { $0 as Peer } }

    private static func status(_ id: Int64, _ first: String, flags: UserInfoFlags, verification: Int64?) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil, firstName: first, lastName: "Status", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: verification)
    }

    static func statusAuthor(_ i: Int32) -> TelegramUser {
        ChatBubbleCorpus.position(i) == 1 ? statusMembers[statusMembers.count - 1] : statusMembers[Int(ChatBubbleCorpus.position(i) + (i - 1) / ChatBubbleCorpus.cycle) % (statusMembers.count - 1)]
    }

    static func outgoingOverride(_ i: Int32, family: ChatBubbleCorpus.Family) -> Bool? {
        guard family == .album, ChatBubbleCorpus.position(i) == 6 else { return nil }
        return false
    }

    private static func isMedia(_ i: Int32, family: ChatBubbleCorpus.Family) -> Bool {
        let p = ChatBubbleCorpus.position(i)
        switch family {
        case .photo, .video, .gif, .captions: return p % 4 != 1
        case .paid, .map: return p % 3 != 1
        case .album: return true
        default: return false
        }
    }

    private static let stickerPositions: Set<Int32> = [0, 3, 5, 6, 9]
    private static let viaPositions: Set<Int32> = [0, 1, 3, 4, 7, 10]
    private static let psaPositions: Set<Int32> = [0, 5, 8]
    private static let factPositions: Set<Int32> = [0, 2, 5, 7, 8]

    static func caption(_ i: Int32) -> String {
        switch ChatBubbleCorpus.position(i) % 3 {
        case 0: return "Caption \(i)"
        case 1: return "A longer caption \(i) that wraps onto a second line under the media, with a link https://telegram.org"
        default: return "Two lines \(i)\nunder the media"
        }
    }

    static func text(_ i: Int32, family: ChatBubbleCorpus.Family) -> String? {
        let p = ChatBubbleCorpus.position(i)
        switch family {
        case .photo, .video, .gif, .paid, .map:
            return isMedia(i, family: family) ? "" : ChatBubbleCorpus.text(i)
        case .captions:
            return isMedia(i, family: family) ? caption(i) : ChatBubbleCorpus.text(i)
        case .album:
            return p == 4 || p == 11 ? caption(i) : ""
        case .via:
            return stickerPositions.contains(p) ? "" : ChatBubbleCorpus.text(i)
        case .sending, .psa, .factcheck, .authorstatus:
            return ChatBubbleCorpus.text(i)
        default:
            return nil
        }
    }

    static func isForwarded(_ i: Int32, family: ChatBubbleCorpus.Family) -> Bool {
        let p = ChatBubbleCorpus.position(i)
        switch family {
        case .psa: return psaPositions.contains(p)
        case .via: return p == 5
        default: return false
        }
    }

    static func psaType(_ i: Int32, family: ChatBubbleCorpus.Family) -> String? {
        family == .psa && psaPositions.contains(ChatBubbleCorpus.position(i)) ? "covid" : nil
    }

    static func groupingKey(_ i: Int32, family: ChatBubbleCorpus.Family) -> Int64? {
        if family == .rtl { return ChatLoomDrawnRTLCorpus.groupingKey(i) }
        guard family == .album || family == .file && ProcessInfo.processInfo.environment["SCREENLAB_FILE_ALBUMS"] == "1" else { return nil }
        let p = ChatBubbleCorpus.position(i)
        let group: Int64
        switch p {
        case 0 ... 2: group = 1
        case 3 ... 4: group = 2
        case 5 ... 8: group = 3
        default: group = 4
        }
        return albumBase + Int64((i - 1) / ChatBubbleCorpus.cycle) * 8 + group
    }

    static let mediaSending = ProcessInfo.processInfo.environment["SCREENLAB_MEDIA_SENDING"] != nil

    static func delivery(_ i: Int32, family: ChatBubbleCorpus.Family) -> (unsent: Bool, failed: Bool) {
        guard ChatBubbleCorpus.isOutgoing(i) else { return (false, false) }
        if family != .sending {
            guard mediaSending, family != .text else { return (false, false) }
            switch ChatBubbleCorpus.position(i) {
            case 4, 11: return (true, false)
            case 10: return (false, true)
            default: return (false, false)
            }
        }
        switch ChatBubbleCorpus.position(i) {
        case 4, 11: return (true, false)
        case 9: return (false, true)
        default: return (false, false)
        }
    }

    static func storeFlags(_ i: Int32, family: ChatBubbleCorpus.Family, outgoing: Bool) -> StoreMessageFlags {
        var flags: StoreMessageFlags = outgoing ? [] : [.Incoming]
        let state = Self.delivery(i, family: family)
        if state.unsent { flags.insert(.Unsent) }
        if state.failed { flags.insert(.Failed) }
        if ChatBubbleCorpus.isProtected(i, family: family) { flags.insert(.CopyProtected) }
        return flags
    }

    static func messageFlags(_ i: Int32, family: ChatBubbleCorpus.Family, outgoing: Bool) -> MessageFlags {
        var flags: MessageFlags = outgoing ? [] : [.Incoming]
        let state = Self.delivery(i, family: family)
        if state.unsent { flags.insert(.Unsent) }
        if state.failed { flags.insert(.Failed) }
        if ChatBubbleCorpus.isProtected(i, family: family) { flags.insert(.CopyProtected) }
        return flags
    }

    static func factCheck(_ i: Int32) -> FactCheckMessageAttribute {
        let text = ChatBubbleCorpus.position(i) % 2 == 0
            ? "Independent fact-checkers say this claim \(i) is missing context."
            : "Independent fact-checkers reviewed claim \(i). The numbers quoted come from a 2019 survey and were later revised; the agency published corrected figures and a methodology note, so the original statement overstates the change by roughly half. See the agency release for the full tables and the revised estimate."
        return FactCheckMessageAttribute(content: .Loaded(text: text, entities: [], country: "US"), hash: Int64(i))
    }

    static func factCheckIds(count: Int32) -> [Int32] {
        (1 ... count).filter { factPositions.contains(ChatBubbleCorpus.position($0)) }
    }

    static func attributes(_ i: Int32, family: ChatBubbleCorpus.Family) -> [MessageAttribute] {
        let p = ChatBubbleCorpus.position(i)
        switch family {
        case .via where viaPositions.contains(p):
            return [InlineBotMessageAttribute(peerId: bot.id, title: nil)]
        case .factcheck where factPositions.contains(p):
            return [factCheck(i)]
        case .captions where isMedia(i, family: family) && ProcessInfo.processInfo.environment["SCREENLAB_RICH_CAPTIONS"] == "1",
             .album where (p == 4 || p == 11) && ProcessInfo.processInfo.environment["SCREENLAB_RICH_CAPTIONS"] == "1":
            let length = (caption(i) as NSString).length
            let type: MessageTextEntityType
            switch i % 5 {
            case 0: type = .Spoiler
            case 1: type = .BlockQuote(isCollapsed: false)
            case 2: type = .Code
            case 3: type = .Pre(language: nil)
            default: type = .CustomEmoji(stickerPack: nil, fileId: 5_368_324_170_671_202_286)
            }
            return [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< min(length, type == .CustomEmoji(stickerPack: nil, fileId: 5_368_324_170_671_202_286) ? 1 : 7), type: type)])]
        case .video where ProcessInfo.processInfo.environment["SCREENLAB_VIDEO_PROCESSING"] == "1" && i % 2 == 0:
            return [PendingProcessingMessageAttribute(approximateCompletionTime: ChatBubbleCorpus.timestamp(i) + 600)]
        default:
            return []
        }
    }

    private static func resourceId(_ i: Int32, family: ChatBubbleCorpus.Family, slot: Int64) -> Int64 {
        let index = Int64(ChatBubbleCorpus.Family.allCases.firstIndex(of: family) ?? 0)
        return resourceBase + index * 100_000 + Int64(i) * 16 + slot * 2
    }

    private static func dimensions(_ i: Int32, slot: Int64) -> PixelDimensions {
        switch (Int64(ChatBubbleCorpus.position(i)) + slot) % 4 {
        case 0: return PixelDimensions(width: 1280, height: 960)
        case 1: return PixelDimensions(width: 960, height: 1280)
        case 2: return PixelDimensions(width: 1280, height: 720)
        default: return PixelDimensions(width: 1080, height: 1080)
        }
    }

    static func photo(_ i: Int32, family: ChatBubbleCorpus.Family, slot: Int64 = 0) -> TelegramMediaImage {
        let id = resourceId(i, family: family, slot: slot)
        let representation = TelegramMediaImageRepresentation(dimensions: dimensions(i, slot: slot), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    static func video(_ i: Int32, family: ChatBubbleCorpus.Family, slot: Int64 = 0, gif: Bool = false) -> TelegramMediaFile {
        let id = resourceId(i, family: family, slot: slot)
        let size = dimensions(i, slot: slot)
        let thumbnail = TelegramMediaImageRepresentation(dimensions: size, resource: LocalFileMediaResource(fileId: id + 1), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        var attributes: [TelegramMediaFileAttribute] = gif ? [.Animated] : []
        attributes.append(.Video(duration: gif ? 3 : Double(8 + i % 50), size: size, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil))
        attributes.append(.FileName(fileName: gif ? "loop\(i).mp4" : "clip\(i).mp4"))
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                                 previewRepresentations: [thumbnail], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4",
                                 size: gif ? 640_000 : 4_800_000, attributes: attributes, alternativeRepresentations: [])
    }

    static let coordinates: [(latitude: Double, longitude: Double)] = [(37.7936, -122.3958), (51.5072, -0.1276), (48.8584, 2.2945), (35.6764, 139.6500)]

    static func map(_ i: Int32) -> TelegramMediaMap {
        let p = ChatBubbleCorpus.position(i)
        let point = coordinates[Int(p) % coordinates.count]
        let venue = p % 2 == 0 ? MapVenue(title: "Bubble Cafe \(i)", address: "12 Market Street", provider: nil, id: nil, type: nil) : nil
        return TelegramMediaMap(latitude: point.latitude, longitude: point.longitude, heading: nil, accuracyRadius: nil, venue: venue)
    }

    static func paid(_ i: Int32, family: ChatBubbleCorpus.Family) -> TelegramMediaPaidContent {
        let p = ChatBubbleCorpus.position(i)
        let items = 1 + Int(p) % 3
        let amount = Int64(25 + i)
        if ChatBubbleCorpus.isOutgoing(i) {
            return TelegramMediaPaidContent(amount: amount, extendedMedia: (0 ..< items).map { slot in
                TelegramExtendedMedia.full(media: slot == 1 ? video(i, family: family, slot: Int64(slot)) as Media : photo(i, family: family, slot: Int64(slot)) as Media)
            })
        }
        return TelegramMediaPaidContent(amount: amount, extendedMedia: (0 ..< items).map { slot in
            TelegramExtendedMedia.preview(dimensions: dimensions(i, slot: Int64(slot)), immediateThumbnailData: nil, videoDuration: slot == 1 ? 12 : nil)
        })
    }

    static func media(_ i: Int32, family: ChatBubbleCorpus.Family) -> [Media] {
        let p = ChatBubbleCorpus.position(i)
        switch family {
        case .via:
            return stickerPositions.contains(p) ? ChatBubbleCorpus.media(i, family: .stickers) : []
        case .rtl:
            return ChatLoomDrawnRTLCorpus.media(i)
        case .photo, .video, .gif, .paid, .map, .captions, .album:
            guard isMedia(i, family: family) else { return [] }
        default:
            return []
        }
        switch family {
        case .photo: return [photo(i, family: family)]
        case .video: return [video(i, family: family)]
        case .gif: return [video(i, family: family, gif: true)]
        case .paid: return [paid(i, family: family)]
        case .map: return [map(i)]
        case .captions: return [p % 2 == 0 ? photo(i, family: family) as Media : video(i, family: family) as Media]
        default: return [p % 3 == 2 ? video(i, family: family) as Media : photo(i, family: family) as Media]
        }
    }

    private static var stored = Set<String>()

    static func store(_ family: ChatBubbleCorpus.Family, count: Int32, mediaBox: MediaBox) {
        guard visual.contains(family) else { return }
        store((1 ... count + 3).flatMap { media($0, family: family) }, mediaBox: mediaBox)
    }

    private static let videoData = ProcessInfo.processInfo.environment["SCREENLAB_VIDEO_FILE"].flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }

    static func store(_ media: [Media], mediaBox: MediaBox) {
        var images: [(id: MediaResourceId, size: PixelDimensions, seed: Int64)] = []
        var videos: [MediaResourceId] = []
        var maps: [MapSnapshotMediaResource] = []
        func collect(_ item: Media) {
            if let image = item as? TelegramMediaImage {
                for representation in image.representations {
                    if let resource = representation.resource as? LocalFileMediaResource {
                        images.append((resource.id, representation.dimensions, resource.fileId))
                    }
                }
            } else if let file = item as? TelegramMediaFile {
                if videoData != nil, file.isVideo, file.resource is LocalFileMediaResource {
                    videos.append(file.resource.id)
                }
                for representation in file.previewRepresentations {
                    if let resource = representation.resource as? LocalFileMediaResource {
                        images.append((resource.id, representation.dimensions, resource.fileId))
                    }
                }
            } else if let paid = item as? TelegramMediaPaidContent {
                for extended in paid.extendedMedia {
                    if case let .full(media) = extended { collect(media) }
                }
            } else if let map = item as? TelegramMediaMap {
                maps.append(MapSnapshotMediaResource(latitude: map.latitude, longitude: map.longitude, width: 320 * 2, height: 120 * 2, zoom: 15))
            }
        }
        media.forEach(collect)
        for image in images where stored.insert(image.id.stringRepresentation).inserted {
            if let data = jpeg(width: Int(image.size.width) / 4, height: Int(image.size.height) / 4, seed: image.seed) {
                mediaBox.storeResourceData(image.id, data: data, synchronous: true)
            }
        }
        if let videoData {
            for id in videos where stored.insert(id.stringRepresentation).inserted {
                mediaBox.storeResourceData(id, data: videoData, synchronous: true)
            }
        }
        for resource in maps where stored.insert(resource.id.stringRepresentation).inserted {
            if let data = mapSnapshot(width: Int(resource.width), height: Int(resource.height), seed: Int64(resource.latitude * 1000)) {
                mediaBox.storeCachedResourceRepresentation(resource, representation: MapSnapshotMediaResourceRepresentation(), data: data)
            }
        }
    }

    private static func bitmap(width: Int, height: Int, draw: (CGContext) -> Void) -> Data? {
        guard width > 0, height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let graphics = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        draw(graphics.cgContext)
        graphics.flushGraphics()
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
    }

    static func jpeg(width: Int, height: Int, seed: Int64) -> Data? {
        bitmap(width: width, height: height) { ctx in
            let hue = CGFloat(seed * 37 % 360) / 360
            let w = CGFloat(width), h = CGFloat(height)
            ctx.setFillColor(NSColor(hue: hue, saturation: 0.55, brightness: 0.85, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.setFillColor(NSColor(hue: 1 - hue, saturation: 0.65, brightness: 0.5, alpha: 1).cgColor)
            let stripe = CGFloat(8 + seed % 24)
            var x: CGFloat = -h
            while x < w {
                ctx.move(to: CGPoint(x: x, y: 0))
                ctx.addLine(to: CGPoint(x: x + stripe, y: 0))
                ctx.addLine(to: CGPoint(x: x + stripe + h, y: h))
                ctx.addLine(to: CGPoint(x: x + h, y: h))
                ctx.fillPath()
                x += stripe * 3
            }
            ctx.setFillColor(NSColor(white: 1, alpha: 0.85).cgColor)
            let side = min(w, h) / 3
            ctx.fillEllipse(in: CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side))
        }
    }

    static func mapSnapshot(width: Int, height: Int, seed: Int64) -> Data? {
        bitmap(width: width, height: height) { ctx in
            let w = CGFloat(width), h = CGFloat(height)
            ctx.setFillColor(CGColor(red: 0.91, green: 0.89, blue: 0.83, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.setFillColor(CGColor(red: 0.68, green: 0.82, blue: 0.64, alpha: 1))
            ctx.fill(CGRect(x: CGFloat(abs(seed) % 200) + 40, y: 30, width: 140, height: 90))
            ctx.setFillColor(CGColor(red: 0.62, green: 0.78, blue: 0.92, alpha: 1))
            ctx.fill(CGRect(x: w - 180, y: h - 70, width: 160, height: 50))
            ctx.setStrokeColor(CGColor(red: 1, green: 0.99, blue: 0.95, alpha: 1))
            ctx.setLineWidth(9)
            for y in stride(from: CGFloat(22), to: h, by: 42) {
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: w, y: y + 27))
            }
            for x in stride(from: CGFloat(49), to: w, by: 47) {
                ctx.move(to: CGPoint(x: x, y: 0))
                ctx.addLine(to: CGPoint(x: x - 33, y: h))
            }
            ctx.strokePath()
        }
    }
}
#endif
