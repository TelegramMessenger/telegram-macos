import AppKit
import QuartzCore
import Postbox
import TelegramCore
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme
import ChatUI
import ChatHistoryModel
import NewsUI
import InputDataUI
import LoomCore
@_spi(LoomBench) import LoomUI

private struct LabCachedForYouFeed: Codable {
    var items: [EngineForYouItem]
}

private struct LabCachedAddedFeed: Codable {
    var entries: [EngineFeedEntry]
    var readMaxPosition: EngineFeedPosition?
}

enum NewsGateFixture {
    static let channelCount = 24
    static let channelBase: Int64 = 7_791_000
    static let resourceBase: Int64 = 9_310_000
    static let dateBase: Int32 = 1_764_000_000

    struct Post {
        let peerId: PeerId
        let messages: [StoreMessage]
        let groupingKey: Int64?
        let date: Int32

        var entry: EngineFeedEntry {
            let ids = messages.compactMap { message -> MessageId? in
                if case let .Id(id) = message.id { return id }
                return nil
            }
            return EngineFeedEntry(position: EngineFeedPosition(date: date, peerId: peerId, id: ids.last?.id ?? 0), messageIds: ids, groupingKey: groupingKey)
        }
    }

    struct Image {
        let id: MediaResourceId
        let size: PixelDimensions
        let seed: Int64
    }

    static func channelId(_ index: Int) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelBase + Int64(index)))
    }

    static let titles = ["World Desk", "Tech Brief", "Market Wire", "Science Daily", "Football Live", "City Pulse", "Design Notes", "Space Watch", "Climate Now", "Startup Radar", "Music Room", "Film Club", "Travel Log", "Health Line", "Game Zone", "Auto Review", "Food Stories", "Book Shelf", "Photo Week", "Art Today", "History Hub", "Crypto Tape", "Weather Eye", "Local News"]

    static func channels() -> [TelegramChannel] {
        (0 ..< channelCount).map { index in
            TelegramChannel(id: channelId(index), accessHash: nil, title: titles[index % titles.count], username: "lab_news_\(index)", photo: [], creationDate: 0, version: 0,
                            participationStatus: index % 2 == 0 ? .member : .left, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [],
                            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                            subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        }
    }

    static let words = ["market", "update", "launch", "Telegram", "design", "report", "weekly", "science", "football", "release", "city", "music", "review", "analysis", "space", "climate", "startup", "feature", "interview", "travel", "today", "council", "budget", "players", "record", "storm", "museum", "election", "network", "research"]

    static func sentence(_ seed: Int, _ count: Int) -> String {
        var parts: [String] = []
        for i in 0 ..< count {
            parts.append(words[(seed * 7 + i * 13 + i * i) % words.count])
        }
        let text = parts.joined(separator: " ")
        return text.prefix(1).uppercased() + text.dropFirst() + "."
    }

    private final class TextBuilder {
        var text = ""
        var entities: [MessageTextEntity] = []

        func add(_ value: String, _ type: MessageTextEntityType? = nil) {
            let start = (text as NSString).length
            text += value
            if let type {
                entities.append(MessageTextEntity(range: start ..< (text as NSString).length, type: type))
            }
        }
    }

    private static func caption(_ i: Int, kind: Int) -> (String, [MessageTextEntity]) {
        let b = TextBuilder()
        switch kind {
        case 0:
            b.add("Breaking: ", .Bold)
            b.add(sentence(i, 8) + " ")
            b.add("#news", .Hashtag)
        case 1:
            b.add(sentence(i, 12), .Bold)
            b.add("\n\n" + sentence(i + 1, 40) + " ")
            b.add(sentence(i + 2, 6), .Italic)
            b.add(" Read more at ")
            b.add("https://telegram.org/blog", .Url)
            b.add(" or ask ")
            b.add("@durov", .Mention)
            b.add(".\n\n" + sentence(i + 3, 45) + " ")
            b.add("Full report", .TextUrl(url: "https://telegram.org/faq"))
            b.add("\n\n" + sentence(i + 4, 30))
        case 2, 4, 9:
            b.add(sentence(i, 20))
        case 3:
            b.add(sentence(i, 14) + " ")
            b.add("#gallery", .Hashtag)
        case 5:
            b.add(sentence(i, 16) + " ")
            b.add("https://example.com/article/\(i)", .Url)
        case 6:
            b.add("Weekend vibes ")
            for e in 0 ..< 3 {
                b.add("😀", .CustomEmoji(stickerPack: nil, fileId: 5_368_324_170_671_202_286 + Int64(e)))
            }
            b.add(" " + sentence(i, 18))
        case 7:
            b.add(sentence(i, 60))
        default:
            b.add(sentence(i, 30))
        }
        return (b.text, b.entities)
    }

    private static func dimensions(_ seed: Int64) -> PixelDimensions {
        switch seed % 4 {
        case 0: return PixelDimensions(width: 1280, height: 960)
        case 1: return PixelDimensions(width: 960, height: 1280)
        case 2: return PixelDimensions(width: 1280, height: 720)
        default: return PixelDimensions(width: 1080, height: 1080)
        }
    }

    private final class MediaFactory {
        var next: Int64 = 0
        var images: [Image] = []

        func representation(_ seed: Int64) -> TelegramMediaImageRepresentation {
            next += 1
            let id = NewsGateFixture.resourceBase + next
            let size = NewsGateFixture.dimensions(seed)
            let resource = LocalFileMediaResource(fileId: id)
            images.append(Image(id: resource.id, size: size, seed: id))
            return TelegramMediaImageRepresentation(dimensions: size, resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        }

        func photo(_ seed: Int64) -> TelegramMediaImage {
            let representation = self.representation(seed)
            let id = (representation.resource as? LocalFileMediaResource)?.fileId ?? seed
            return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }

        func video(_ seed: Int64) -> TelegramMediaFile {
            let thumbnail = representation(seed)
            next += 1
            let id = NewsGateFixture.resourceBase + next
            let size = thumbnail.dimensions
            return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                                     previewRepresentations: [thumbnail], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 4_800_000,
                                     attributes: [.Video(duration: Double(8 + seed % 50), size: size, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil), .FileName(fileName: "clip\(seed).mp4")],
                                     alternativeRepresentations: [])
        }

        func document(_ seed: Int64, name: String, mimeType: String, size: Int64, audio: TelegramMediaFileAttribute? = nil, thumbnail: Bool = false) -> TelegramMediaFile {
            let previews = thumbnail ? [representation(seed)] : []
            next += 1
            let id = NewsGateFixture.resourceBase + next
            var attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: name)]
            if let audio {
                attributes.append(audio)
            }
            return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                                     previewRepresentations: previews, videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: size,
                                     attributes: attributes, alternativeRepresentations: [])
        }

        func webpage(_ i: Int) -> TelegramMediaWebpage {
            let url = "https://example.com/article/\(i)"
            return TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 9_390_000 + Int64(i)), content: .Loaded(TelegramMediaWebpageLoadedContent(
                url: url, displayUrl: "example.com/article/\(i)", hash: Int32(i), type: "article", websiteName: "Example News",
                title: "Article \(i): " + NewsGateFixture.sentence(i, 7), text: NewsGateFixture.sentence(i + 9, 24),
                embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: true, imageIsVideoCover: false,
                image: photo(Int64(i)), file: nil, story: nil, attributes: [], instantPage: nil)))
        }
    }

    private static func reactions(_ i: Int) -> ReactionsMessageAttribute? {
        guard i % 3 != 2 else { return nil }
        let emoji = ["👍", "❤️", "🔥", "🎉"]
        let count = 1 + i % 4
        var reactions = (0 ..< count).map { k in
            MessageReaction(value: .builtin(emoji[k]), count: Int32(3 + (i * 7 + k * 11) % 400), chosenOrder: nil)
        }
        if i % 3 == 0 {
            reactions.append(MessageReaction(value: .custom(5_368_324_170_671_202_286 + Int64(i % 5)), count: Int32(2 + i % 90), chosenOrder: nil))
        }
        return ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: reactions, recentPeers: [], topPeers: [])
    }

    static func make(total: Int) -> (posts: [Post], images: [Image]) {
        let media = MediaFactory()
        var nextId = [Int32](repeating: 0, count: channelCount)
        var posts: [Post] = []
        for i in 0 ..< total {
            let channel = i % channelCount == channelCount - 1 && i >= channelCount ? channelCount - 2 : i % channelCount
            let peerId = channelId(channel)
            let kind = i % 10
            let date = dateBase - Int32(i) * 600
            let fileKind = i % 50
            let filePost = [16, 26, 36, 46, 48].contains(fileKind)
            var (text, entities) = caption(i, kind: fileKind == 36 ? 1 : kind)
            if filePost && fileKind != 36 {
                text = ""
                entities = []
            }
            var attributes: [MessageAttribute] = [ViewCountMessageAttribute(count: 1000 + i * 37)]
            if !entities.isEmpty {
                attributes.append(TextEntitiesMessageAttribute(entities: entities))
            }
            if let reactions = reactions(i) {
                attributes.append(reactions)
            }
            var contents: [[Media]]
            if filePost {
                switch fileKind {
                case 16:
                    contents = [[media.document(Int64(i), name: "macos-crash-report-\(i).ips", mimeType: "application/octet-stream", size: 48_213 + Int64(i) * 17, thumbnail: true)]]
                case 26:
                    contents = (0 ..< 3).map { [media.document(Int64(i * 8 + $0), name: ["release-notes-\(i).pdf", "screenshots-\(i).zip", "a-very-long-file-name-that-needs-middle-truncation-\(i)-final-version.txt"][$0], mimeType: "application/octet-stream", size: 1_200_000 * Int64($0 + 1))] }
                case 36:
                    contents = [[media.document(Int64(i), name: "build-\(i).dmg", mimeType: "application/x-apple-diskimage", size: 212_000_000)]]
                case 46:
                    contents = [[media.document(Int64(i), name: "voice-\(i).ogg", mimeType: "audio/ogg", size: 24_000, audio: .Audio(isVoice: true, duration: 12 + i % 40, title: nil, performer: nil, waveform: nil))]]
                default:
                    contents = [[media.document(Int64(i), name: "track-\(i).mp3", mimeType: "audio/mpeg", size: 6_400_000, audio: .Audio(isVoice: false, duration: 185 + i % 60, title: "Track \(i)", performer: "Lab Ensemble", waveform: nil))]]
                }
            } else {
            switch kind {
            case 2, 7:
                contents = [[media.photo(Int64(i))]]
            case 3:
                contents = (0 ..< 2 + (i / 10) % 5).map { [media.photo(Int64(i * 8 + $0))] }
            case 4:
                contents = [[media.video(Int64(i))]]
            case 5:
                contents = [[media.webpage(i)]]
            case 9:
                contents = (0 ..< 3).map { $0 == 1 ? [media.video(Int64(i * 8 + $0))] : [media.photo(Int64(i * 8 + $0))] }
            default:
                contents = [[]]
            }
            }
            let groupingKey: Int64? = contents.count > 1 ? 7_000_000 + Int64(i) : nil
            var messages: [StoreMessage] = []
            for (n, items) in contents.enumerated() {
                nextId[channel] += 1
                let id = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: nextId[channel])
                messages.append(StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: groupingKey, threadId: nil, timestamp: date,
                                             flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId,
                                             text: n == 0 ? text : "", attributes: n == 0 ? attributes : [ViewCountMessageAttribute(count: 1000 + i * 37)], media: items))
            }
            posts.append(Post(peerId: peerId, messages: messages, groupingKey: groupingKey, date: date))
        }
        return (posts, media.images)
    }

    static func jpeg(_ image: Image) -> Data? {
        let width = Int(image.size.width) / 2
        let height = Int(image.size.height) / 2
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let hue = CGFloat(image.seed % 360) / 360
        let top = NSColor(hue: hue, saturation: 0.55, brightness: 0.85, alpha: 1).cgColor
        let bottom = NSColor(hue: (hue + 0.18).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.45, alpha: 1).cgColor
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top, bottom] as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        }
        context.setFillColor(NSColor(white: 1, alpha: 0.25).cgColor)
        for k in 0 ..< 6 {
            let r = CGFloat(20 + (image.seed * 31 + Int64(k) * 17) % 120)
            let x = CGFloat((image.seed * 53 + Int64(k) * 97) % Int64(max(1, width)))
            let y = CGFloat((image.seed * 29 + Int64(k) * 61) % Int64(max(1, height)))
            context.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
        guard let cgImage = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: cgImage).representation(using: .jpeg, properties: [.compressionFactor: 0.7])
    }

    static func store(context: any AccountContextProtocol, total: Int, forYouCount: Int) -> (forYou: [EngineFeedEntry], pages: [[EngineFeedEntry]])? {
        let (posts, images) = make(total: total)
        let interestsAt = Int(ProcessInfo.processInfo.environment["NEWS_GATE_INTERESTS_AT"] ?? "") ?? 150
        let mediaBox = context.account.postbox.mediaBox
        let queue = DispatchQueue(label: "news-gate-images", attributes: .concurrent)
        let group = DispatchGroup()
        for chunk in stride(from: 0, to: images.count, by: 32) {
            let slice = Array(images[chunk ..< min(images.count, chunk + 32)])
            queue.async(group: group) {
                for image in slice {
                    if let data = jpeg(image) {
                        mediaBox.storeResourceData(image.id, data: data, synchronous: true)
                    }
                }
            }
        }
        group.wait()
        let channels = channels()
        let entries = posts.map(\.entry)
        let forYou = Array(entries.prefix(forYouCount))
        let rest = Array(entries.dropFirst(forYouCount))
        let pages = stride(from: 0, to: rest.count, by: 40).map { Array(rest[$0 ..< min(rest.count, $0 + 40)]) }
        let memberIds = Set(channels.filter { if case .member = $0.participationStatus { return true } else { return false } }.map(\.id))
        let added = Array(forYou.filter { memberIds.contains($0.peerId) }.sorted { $0.position > $1.position }.prefix(200))
        var done = false
        let disposable = context.account.postbox.transaction { transaction -> Void in
            transaction.updatePeersInternal(channels, update: { _, updated in updated })
            var byPeer: [PeerId: [StoreMessage]] = [:]
            for post in posts {
                byPeer[post.peerId, default: []].append(contentsOf: post.messages)
            }
            for (_, messages) in byPeer {
                _ = transaction.addMessages(messages, location: .Random)
            }
            let forYouKey = ValueBoxKey(length: 1)
            forYouKey.setUInt8(0, value: 1)
            var items: [EngineForYouItem] = forYou.map { .post($0) }
            if interestsAt >= 0, interestsAt < items.count {
                items.insert(.interests, at: interestsAt)
            }
            if let entry = CodableEntry(LabCachedForYouFeed(items: items)) {
                transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.feed, key: forYouKey), entry: entry)
            }
            let addedKey = ValueBoxKey(length: 5)
            addedKey.setUInt8(0, value: 0)
            addedKey.setInt32(1, value: 0)
            if let entry = CodableEntry(LabCachedAddedFeed(entries: added, readMaxPosition: added.dropFirst(40).first?.position)) {
                transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.feed, key: addedKey), entry: entry)
            }
        }.start(completed: { done = true })
        guard Measure.spin(until: { done }, timeout: 60) else { return nil }
        disposable.dispose()
        print("news-gate fixture posts \(posts.count) messages \(posts.reduce(0) { $0 + $1.messages.count }) images \(images.count) forYou \(forYou.count) added \(added.count) pages \(pages.map(\.count))")
        return (forYou, pages)
    }
}

enum NewsGateContent {
    struct Call {
        let ms: Double
        let main: Bool
        let messageId: MessageId
        let column: CGFloat
        let fontSize: CGFloat
    }

    private static let lock = NSLock()
    private static var calls: [Call] = []
    static var mainStack: [String]?
    private static let capturesMainStack = ProcessInfo.processInfo.environment["NEWS_GATE_MAIN_STACK"] == "1"
    private static var presentations: [CGFloat: (theme: TelegramPresentationTheme, presentation: TelegramPresentationTheme)] = [:]

    private static func presentation(_ fontSize: CGFloat) -> TelegramPresentationTheme {
        let current = theme
        lock.lock()
        defer { lock.unlock() }
        if let cached = presentations[fontSize], cached.theme === current {
            return cached.presentation
        }
        let made = current.withUpdatedChatMode(false).withUpdatedFontSize(fontSize)
        presentations[fontSize] = (current, made)
        return made
    }

    static func take() -> [Call] {
        lock.lock()
        defer { lock.unlock() }
        let result = calls
        calls.removeAll()
        return result
    }

    private struct ChannelKey: Hashable {
        let account: PeerId
        let peer: PeerId
    }

    private struct ChannelEntry {
        weak var interaction: ChatInteraction?
        let peer: Peer?
    }

    private static var channels: [ChannelKey: ChannelEntry] = [:]

    private static func postInteraction(_ message: Message, context: any AccountContextProtocol) -> ChatInteraction {
        let interaction = ChatInteraction(chatLocation: .peer(message.id.peerId), context: context, isLogInteraction: true, disableSelectAbility: true)
        interaction.update(animated: false) { value in value.updatedPeer { _ in message.peers[message.id.peerId] }.updatedMainPeer(message.peers[message.id.peerId]) }
        return interaction
    }

    private static func channelInteraction(for message: Message, context: any AccountContextProtocol) -> ChatInteraction {
        let key = ChannelKey(account: context.peerId, peer: message.id.peerId)
        let peer = message.peers[message.id.peerId]
        lock.lock()
        let cached = channels[key]
        lock.unlock()
        if let cached, let interaction = cached.interaction, (cached.peer == nil && peer == nil) || (cached.peer.map { peer?.isEqual($0) == true } ?? false) {
            return interaction
        }
        let interaction = postInteraction(message, context: context)
        lock.lock()
        channels = channels.filter { $0.value.interaction != nil }
        channels[key] = ChannelEntry(interaction: interaction, peer: peer)
        lock.unlock()
        return interaction
    }

    static let installed: Void = {
        AppActions.register(.newsDrawnImageSource) { _, _ in
            ChatMessagePreview.drawnImageSource
        }
        AppActions.register(.newsMakePostContent) { context, input in
            let (message, column, fontSize, report, openPeer) = input
            guard !message.text.isEmpty || !message.media.isEmpty || message.attributes.contains(where: { $0 is RichTextMessageAttribute }) else { return nil }
            let started = CACurrentMediaTime()
            let presentation = presentation(fontSize)
            let key = "\(message.id)_\(message.stableVersion)_\(message.text.hashValue)_\(message.media.map { $0.id })_\(column)_\(presentation.fontSize)_\(ObjectIdentifier(theme))"
            let interaction = channelInteraction(for: message, context: context)
            let bind: () -> Void = {
                interaction.reportFeedEvent = report
                interaction.openInfo = { peerId, _, target, _ in openPeer(peerId, target) }
            }
            var result: NewsNativePostContent?
            if message.media.isEmpty, let body = ChatMessagePreview.makeNewsBody(for: message, column: column, interaction: interaction, presentation: presentation) {
                var drawn = NewsNativePostContent(key: key, size: body.size, textOrigin: body.textOrigin, fontSize: presentation.fontSize, collapsedHeight: body.collapsedHeight, shortCollapsedHeight: body.shortCollapsedHeight, shortCollapsedLineEnd: body.shortCollapsedLineEnd, makeView: { NSView(frame: .zero) })
                drawn.drawn = NewsDrawnPostBody(text: body.text, openLink: { target in
                    bind()
                    return body.openLink(target)
                })
                result = drawn
            } else if message.text.isEmpty, !message.media.isEmpty, let preview = ChatMessagePreview.makeNewsPreview(for: message, column: column, interaction: interaction, presentation: presentation) {
                var drawn = NewsNativePostContent(key: key, size: preview.size, textOrigin: preview.origin, fontSize: presentation.fontSize, collapsedHeight: nil, makeView: { NSView(frame: .zero) })
                drawn.drawnPreview = NewsDrawnPostPreview(origin: preview.origin, parts: preview.parts, under: preview.under, over: preview.over, anchors: preview.anchors, openLink: { target in
                    bind()
                    return preview.openLink(target)
                }, open: { anchor in
                    bind()
                    return preview.open(anchor)
                })
                result = drawn
            } else {
                let native = postInteraction(message, context: context)
                native.reportFeedEvent = report
                native.openInfo = { peerId, _, target, _ in openPeer(peerId, target) }
                result = ChatMessagePreview.makeNewsContent(for: message, column: column, interaction: native, presentation: presentation).map { content in
                    NewsNativePostContent(key: key, size: content.size, textOrigin: content.textOrigin, fontSize: presentation.fontSize, collapsedHeight: content.collapsedHeight, shortCollapsedHeight: content.shortCollapsedHeight, shortCollapsedLineEnd: content.shortCollapsedLineEnd, makeView: content.makeView)
                }
            }
            let call = Call(ms: (CACurrentMediaTime() - started) * 1000, main: Thread.isMainThread, messageId: message.id, column: column, fontSize: fontSize)
            lock.lock()
            calls.append(call)
            if call.main, mainStack == nil, capturesMainStack {
                mainStack = Thread.callStackSymbols
            }
            lock.unlock()
            return result
        }
    }()
}

final class NewsGateClock: NSObject {
    private(set) var intervals: [Double] = []
    private(set) var iterations: [Double] = []
    private(set) var iterationEnds: [CFTimeInterval] = []
    private var lastFrame: CFTimeInterval = 0
    private var link: AnyObject?
    private var observer: CFRunLoopObserver?
    private var iterationStarted: CFTimeInterval = 0
    private(set) var probe: Double = 0
    var onFrame: ((CFTimeInterval) -> Void)?

    func start(_ view: NSView) {
        if #available(macOS 14.0, *) {
            let created = view.displayLink(target: self, selector: #selector(tick(_:)))
            created.add(to: .main, forMode: .common)
            link = created
        }
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let created = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activities, true, Int.max) { [weak self] _, activity in
            guard let self else { return }
            let now = CACurrentMediaTime()
            if activity.contains(.afterWaiting) {
                self.iterationStarted = now
            } else if self.iterationStarted > 0 {
                self.iterations.append((now - self.iterationStarted) * 1000)
                self.iterationEnds.append(now)
                self.iterationStarted = 0
            }
        }
        observer = created
        CFRunLoopAddObserver(CFRunLoopGetMain(), created, .commonModes)
    }

    func stop() {
        if #available(macOS 14.0, *), let created = link as? CADisplayLink {
            created.invalidate()
        }
        link = nil
        if let observer {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
        }
        observer = nil
    }

    func reset() {
        intervals.removeAll()
        iterations.removeAll()
        iterationEnds.removeAll()
        lastFrame = 0
        probe = 0
    }

    @objc func tick(_ sender: AnyObject) {
        let now = CACurrentMediaTime()
        if lastFrame > 0 {
            intervals.append((now - lastFrame) * 1000)
        }
        lastFrame = now
        if let onFrame {
            onFrame(now)
            probe += CACurrentMediaTime() - now
        }
    }
}

struct NewsGateStep {
    var name: String
    var values: [(String, Double)] = []
    var notes: [String] = []

    mutating func set(_ key: String, _ value: Double) {
        values.append((key, value))
    }

    var line: String {
        let fields = values.map { key, value in
            value.rounded() == value && abs(value) < 1e9 ? "\(key)=\(Int(value))" : "\(key)=\(String(format: "%.1f", value))"
        }
        return "news-gate \(name) " + fields.joined(separator: " ") + (notes.isEmpty ? "" : " | " + notes.joined(separator: "; "))
    }

    var json: [String: Any] {
        var result: [String: Any] = ["step": name]
        for (key, value) in values {
            result[key] = value
        }
        if !notes.isEmpty {
            result["notes"] = notes
        }
        return result
    }
}

enum NewsGateScene {
    static let sidebarWidth: CGFloat = 380
    static let readerWidth: CGFloat = 720
    static let height: CGFloat = 820
    static let flingRows = 300
    static let pageAt = 150

    static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * p + 0.5))]
    }

    static func offMain(_ body: @escaping () -> [Double]) -> [Double] {
        var result: [Double] = []
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            result = body()
            done.signal()
        }
        done.wait()
        return result
    }

    static func spin(_ seconds: Double) {
        let until = CACurrentMediaTime() + seconds
        while CACurrentMediaTime() < until {
            autoreleasepool { _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.002)) }
        }
    }

    static func measure(_ name: String, clock: NewsGateClock, minSeconds: Double, maxSeconds: Double, expectsFrame: Bool = true, action: () -> Void, frame: @escaping (Double) -> Bool) -> (NewsGateStep, Double?) {
        clock.reset()
        let cpu = Measure.mainCPU()
        let started = CACurrentMediaTime()
        autoreleasepool { action() }
        let actionMs = (CACurrentMediaTime() - started) * 1000
        var first: Double?
        clock.onFrame = { now in
            let ready = frame(now - started)
            if first == nil, ready {
                first = (now - started) * 1000
            }
        }
        while true {
            let elapsed = CACurrentMediaTime() - started
            if elapsed >= maxSeconds || (first != nil && elapsed >= minSeconds) { break }
            autoreleasepool { _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.002)) }
        }
        clock.onFrame = nil
        var step = NewsGateStep(name: name)
        step.set("syncMs", actionMs)
        if let first, expectsFrame {
            step.set("firstFrameMs", first)
        } else if expectsFrame {
            step.notes.append("no content frame within \(maxSeconds) s")
        }
        summarize(&step, clock: clock, cpu: cpu, wall: CACurrentMediaTime() - started)
        return (step, first)
    }

    static func summarize(_ step: inout NewsGateStep, clock: NewsGateClock, cpu: Double, wall: Double) {
        let probeMs = clock.probe * 1000
        step.set("wallMs", wall * 1000)
        step.set("mainMs", max(0, Measure.mainCPU() - cpu - probeMs))
        step.set("probeMs", probeMs)
        step.set("frames", Double(clock.intervals.count))
        step.set("framesOver20", Double(clock.intervals.filter { $0 > 20 }.count))
        step.set("worstFrameMs", clock.intervals.max() ?? 0)
        step.set("mainMsPerS", max(0, Measure.mainCPU() - cpu - probeMs) / max(wall, 0.001))
        step.set("busyOver8", Double(clock.iterations.filter { $0 > 8 }.count))
        step.set("busyOver20", Double(clock.iterations.filter { $0 > 20 }.count))
        step.set("worstBusyMs", clock.iterations.max() ?? 0)
    }

    struct Failure {
        let kind: String
        let index: Int
        let velocity: Double
        let at: Double
    }

    static func mainList(_ view: LoomView) -> Element? {
        view.runtime.lazyForEaches.max { $0.rowCount < $1.rowCount }
    }

    static func displayedOffset(_ view: LoomView, _ scroll: Element) -> CGFloat {
        let model = scroll.scrollOffset.y
        guard let content = view.scrollContentLayers(of: scroll).first else { return model }
        let shown = content.presentation()?.position.y ?? content.position.y
        return model + (content.position.y - shown)
    }

    static func firstVisible(_ list: Element, top: CGFloat) -> Int {
        let offsets = list.rowOffsets
        let heights = list.rowHeightList
        let parent = list.layoutParent?.frame.minY ?? 0
        var lo = 0
        var hi = offsets.count
        while lo < hi {
            let mid = (lo + hi) / 2
            let bottom = offsets[mid] + (mid < heights.count ? heights[mid] : 0) + parent
            if bottom <= top { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    static func unrealized(_ list: Element, top: CGFloat, bottom: CGFloat) -> [Int] {
        guard let rows = list.lazyRows else { return [] }
        let offsets = list.rowOffsets
        let heights = list.rowHeightList
        let parent = list.layoutParent?.frame.minY ?? 0
        var result: [Int] = []
        var i = firstVisible(list, top: top)
        while i < offsets.count, i < rows.count, offsets[i] + parent < bottom {
            if rows[i] == nil, i < heights.count, heights[i] > 0.5 {
                result.append(i)
            }
            i += 1
        }
        return result
    }

    struct FlingTarget {
        let name: String
        let view: LoomView
        let scroll: Element
        let direction: Double
        let placeholders: () -> [(index: Int, top: CGFloat, bottom: CGFloat)]
        let pageArrival: () -> Void
    }

    static func fling(_ target: FlingTarget, clock: NewsGateClock, peak: Double) -> NewsGateStep {
        var step = NewsGateStep(name: target.name)
        guard let list = mainList(target.view) else {
            step.notes.append("no lazy list")
            return step
        }
        let view = target.view
        let scroll = target.scroll
        let swipe = 0.08
        let period = 0.5
        var burstStart = CACurrentMediaTime()
        var lastSent = burstStart
        var ended = false
        var velocity = 0.0
        var lastShown: (time: CFTimeInterval, offset: CGFloat)?
        var remainder = 0.0
        var events = 0
        func send(_ kind: LabWheel.Kind, _ distance: Double) {
            remainder += distance
            let whole = remainder.rounded(.towardZero)
            remainder -= whole
            guard let event = LabWheel.event(kind, dy: Int32(whole * target.direction)) else { return }
            view.scrollWheel(with: event, scrolling: scroll)
            events += 1
        }
        func beginBurst() {
            send(.began, 0)
            burstStart = CACurrentMediaTime()
            lastSent = burstStart
            ended = false
        }
        var lastIndex: Int? = firstVisible(list, top: displayedOffset(view, scroll))
        var passed = 0
        var pageMs: Double?
        var pageAtRow = 0
        var failures: [Failure] = []
        var failedFrames = 0
        var stubFrames = 0
        var unrealizedFrames = 0
        var seen = Set<String>()
        var firstBlank: String?
        var presentationLead = 0.0
        var edgeSince: CFTimeInterval?
        var finished = false
        clock.reset()
        let cpu = Measure.mainCPU()
        let started = CACurrentMediaTime()
        clock.onFrame = { now in
            let shown = scroll.scrollOffset.y
            presentationLead = max(presentationLead, abs(Double(displayedOffset(view, scroll) - shown)))
            if let lastShown, now > lastShown.time {
                velocity = Double(abs(shown - lastShown.offset)) / (now - lastShown.time)
            }
            lastShown = (now, shown)
            let top = shown
            let bottom = shown + scroll.frame.height
            let index = firstVisible(list, top: top)
            if let lastIndex {
                passed += abs(index - lastIndex)
            }
            lastIndex = index
            var frameFailed = false
            for placeholder in target.placeholders() where placeholder.bottom > top && placeholder.top < bottom {
                frameFailed = true
                stubFrames += 1
                if seen.insert("stub\(placeholder.index)").inserted {
                    failures.append(Failure(kind: "stub", index: placeholder.index, velocity: velocity, at: now - started))
                }
            }
            let blank = unrealized(list, top: top, bottom: bottom)
            if !blank.isEmpty {
                frameFailed = true
                unrealizedFrames += 1
                if firstBlank == nil, let shots = ProcessInfo.processInfo.environment["NEWS_GATE_SHOTS"], let window = view.window, let image = Shot.captureOnScreen(window) {
                    let url = URL(fileURLWithPath: shots).appendingPathComponent("\(target.name)-blank-\(blank.first ?? 0).png")
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
                    let rect = view.rect(of: scroll)
                    print(String(format: "news-gate shot %@ scrollRectInView %.0f,%.0f %.0fx%.0f viewInWindow %.0f,%.0f", url.path, rect.minX, rect.minY, rect.width, rect.height, view.convert(NSPoint.zero, to: nil).x, view.convert(NSPoint.zero, to: nil).y))
                }
                if firstBlank == nil {
                    let span = list.realizedSpan.map { "\($0.lowerBound)...\($0.upperBound)" } ?? "none"
                    let firstRow = blank.first ?? 0
                    let rowY = firstRow < list.rowOffsets.count ? list.rowOffsets[firstRow] + (list.layoutParent?.frame.minY ?? 0) - shown : -1
                    let rowH = firstRow < list.rowHeightList.count ? list.rowHeightList[firstRow] : 0
                    firstBlank = String(format: "first blank frame: model %.0f presentation %.0f clip %.0f blank %d...%d (first at y %.0f h %.0f in viewport) realized %@ created %d..<%d", Double(shown), Double(displayedOffset(view, scroll)), Double(scroll.frame.height), blank.first ?? -1, blank.last ?? -1, Double(rowY), Double(rowH), span, list.createdRange.lowerBound, list.createdRange.upperBound)
                }
                for row in blank where seen.insert("unrealized\(row)").inserted {
                    failures.append(Failure(kind: "unrealized", index: row, velocity: velocity, at: now - started))
                }
            }
            if frameFailed {
                failedFrames += 1
            }
            if pageMs == nil, passed >= pageAt {
                let pageStarted = CACurrentMediaTime()
                target.pageArrival()
                pageMs = (CACurrentMediaTime() - pageStarted) * 1000
                pageAtRow = passed
                lastIndex = nil
            }
            let atEdge = target.direction < 0 ? shown >= scroll.maxScrollOffset - 1 : shown <= 1
            if atEdge {
                edgeSince = edgeSince ?? now
            } else {
                edgeSince = nil
            }
            if passed >= flingRows || (edgeSince.map { now - $0 > 0.5 } ?? false) {
                finished = true
            }
        }
        beginBurst()
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in
            let now = CACurrentMediaTime()
            let elapsed = now - burstStart
            if elapsed < swipe {
                send(.changed, peak * (now - lastSent))
                lastSent = now
            } else if !ended {
                send(.ended, 0)
                ended = true
            } else if elapsed >= period {
                beginBurst()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        let startOffset = scroll.scrollOffset.y
        while !finished, CACurrentMediaTime() - started < 25 {
            autoreleasepool { _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.002)) }
        }
        timer.invalidate()
        if !ended {
            send(.ended, 0)
        }
        let elapsed = CACurrentMediaTime() - started
        spin(1.5)
        clock.onFrame = nil
        step.set("rowsPassed", Double(passed))
        step.set("scrolledPt", Double(abs(scroll.scrollOffset.y - startOffset)))
        step.set("listRows", Double(list.rowCount))
        step.set("listOffsets", Double(list.rowOffsets.count))
        step.set("seconds", elapsed)
        step.set("rowsPerS", Double(passed) / max(elapsed, 0.001))
        step.set("peakPxPerS", peak)
        step.set("wheelEvents", Double(events))
        if let pageMs {
            step.set("pageArrivalSyncMs", pageMs)
            step.set("pageAtRow", Double(pageAtRow))
        }
        summarize(&step, clock: clock, cpu: cpu, wall: elapsed)
        step.set("placeholderFrames", Double(failedFrames))
        step.set("stubFrames", Double(stubFrames))
        step.set("unrealizedFrames", Double(unrealizedFrames))
        step.set("gate", failures.isEmpty ? 1 : 0)
        let restTop = scroll.scrollOffset.y
        let restBlank = unrealized(list, top: restTop, bottom: restTop + scroll.frame.height)
        let restShown = displayedOffset(view, scroll)
        step.set("presentationLeadMaxPt", presentationLead)
        step.set("restBlankRows", Double(restBlank.count))
        step.set("restShownMinusModel", Double(restShown - restTop))
        if let firstBlank {
            step.notes.append(firstBlank)
        }
        for failure in failures.prefix(8) {
            step.notes.append("FAIL \(failure.kind) row \(failure.index) at \(Int(failure.velocity)) px/s t=\(String(format: "%.2f", failure.at))s")
        }
        if failures.count > 8 {
            step.notes.append("+\(failures.count - 8) more placeholder rows")
        }
        return step
    }

    static func stats(_ name: String, _ values: [Double]) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        step.set("count", Double(values.count))
        step.set("medianMs", percentile(values, 0.5))
        step.set("p90Ms", percentile(values, 0.9))
        step.set("maxMs", values.max() ?? 0)
        step.set("totalMs", values.reduce(0, +))
        return step
    }

    final class NewsHost {
        let bench: NewsLoomBench
        weak var reader: LoomScreenController?

        init(context: LabAccountContext) {
            bench = NewsLoomBench(context: context)
        }

        var phases: [(String, Double)] = []

        private func timed(_ name: String, _ body: () -> Void) {
            let started = CACurrentMediaTime()
            body()
            phases.append((name, (CACurrentMediaTime() - started) * 1000))
        }

        func prewarm() {
            phases.removeAll()
            let sidebar = NSRect(x: 0, y: 0, width: NewsGateScene.sidebarWidth, height: NewsGateScene.height)
            timed("startFeeds") { bench.start() }
            timed("prewarmNews") { bench.prewarmNews(bounds: sidebar, paneSize: NSSize(width: NewsGateScene.readerWidth, height: NewsGateScene.height)) }
        }

        func attach(to root: NSView) {
            phases.removeAll()
            let sidebar = NSRect(x: 0, y: 0, width: NewsGateScene.sidebarWidth, height: NewsGateScene.height)
            let pane = NSRect(x: NewsGateScene.sidebarWidth, y: 0, width: NewsGateScene.readerWidth, height: NewsGateScene.height)
            let controller = bench.controller
            timed("loadView") {
                controller.loadViewIfNeeded(sidebar)
                controller.view.frame = sidebar
            }
            timed("willAppear") { controller.viewWillAppear(false) }
            timed("addSidebar") { root.addSubview(controller.view) }
            timed("startFeeds") { bench.start() }
            timed("makeReader") { reader = bench.makeReader(paneWidth: NewsGateScene.readerWidth) }
            if let reader {
                timed("readerShown") { bench.setReaderShown(true) }
                timed("readerLoadView") {
                    reader.loadViewIfNeeded(pane)
                    reader.view.frame = pane
                }
                timed("readerWillAppear") { reader.viewWillAppear(false) }
                timed("addReader") { root.addSubview(reader.view) }
                timed("attachReader") { bench.attachReader() }
                timed("readerDidAppear") { reader.viewDidAppear(false) }
            }
            timed("didAppear") { controller.viewDidAppear(false) }
            timed("sidebarUpdateNow") { bench.loomView(.sidebar)?.updateNow() }
            timed("readerUpdateNow") { bench.loomView(.reader)?.updateNow() }
            timed("windowDisplay") { root.window?.displayIfNeeded() }
            timed("caFlush") { CATransaction.flush() }
        }

        var phaseNote: String {
            phases.map { "\($0.0) \(String(format: "%.1f", $0.1))" }.joined(separator: ", ")
        }

        func detach() {
            let controller = bench.controller
            controller.viewWillDisappear(false)
            reader?.viewWillDisappear(false)
            controller.view.removeFromSuperview()
            reader?.view.removeFromSuperview()
            controller.viewDidDisappear(false)
            reader?.viewDidDisappear(false)
        }

        var hasContent: Bool {
            bench.visiblePosts(.reader) > 0 && bench.visiblePosts(.sidebar) > 0
        }
    }

    struct ReadingPosition {
        let reader: CGFloat
        let sidebar: CGFloat
        let identity: String?

        static func read(_ bench: NewsLoomBench) -> ReadingPosition {
            func offset(_ surface: NewsLoomBench.Surface) -> CGFloat {
                guard let view = bench.loomView(surface), let id = bench.scrollId(surface), let scroll = view.scrollElement(id: id) else { return 0 }
                return scroll.scrollOffset.y
            }
            return ReadingPosition(reader: offset(.reader), sidebar: offset(.sidebar), identity: bench.readerTopIdentity())
        }
    }

    static func spin(until deadline: CFTimeInterval) {
        let remaining = deadline - CACurrentMediaTime()
        if remaining > 0 {
            spin(remaining)
        }
    }

    static func reopen(_ name: String, host: NewsHost, root: NSView, clock: NewsGateClock, saved: ReadingPosition) -> NewsGateStep {
        var wakeMs = 0.0
        var maxDrift: CGFloat = 0
        var stubFrames = 0
        var maxStubs = 0
        var restoringFrames = 0
        var blankFrames = 0
        var frames = 0
        var (step, _) = measure(name, clock: clock, minSeconds: 1.0, maxSeconds: 6, action: {
            wakeMs = host.bench.wake()
            host.attach(to: root)
        }, frame: { _ in
            let now = ReadingPosition.read(host.bench)
            maxDrift = max(maxDrift, abs(now.reader - saved.reader), abs(now.sidebar - saved.sidebar))
            frames += 1
            let stubs = host.bench.visibleStubs(.reader)
            if stubs > 0 {
                stubFrames += 1
                maxStubs = max(maxStubs, stubs)
            }
            if host.bench.isRestoring {
                restoringFrames += 1
            }
            if host.bench.visiblePosts(.reader) == 0 {
                blankFrames += 1
            }
            return host.hasContent
        })
        let landed = ReadingPosition.read(host.bench)
        step.set("wakeMs", wakeMs)
        step.set("readerOffsetDelta", Double(landed.reader - saved.reader))
        step.set("sidebarOffsetDelta", Double(landed.sidebar - saved.sidebar))
        step.set("maxDriftPt", Double(maxDrift))
        step.set("sameTopPost", landed.identity == saved.identity ? 1 : 0)
        step.set("placeholderFrames", Double(stubFrames))
        step.set("maxVisibleStubs", Double(maxStubs))
        step.set("noPostFrames", Double(blankFrames))
        step.set("restoringFrames", Double(restoringFrames))
        step.set("probedFrames", Double(frames))
        step.notes.append("saved top \(saved.identity ?? "none") landed top \(landed.identity ?? "none"); phases: wake \(String(format: "%.1f", wakeMs)), " + host.phaseNote)
        return step
    }

    static func closeWait(host: NewsHost, root: NSView, clock: NewsGateClock, closedAt: CFTimeInterval, report: (NewsGateStep) -> Void) {
        let saved = autoreleasepool { ReadingPosition.read(host.bench) }
        spin(until: closedAt + 5)
        NewsGateFootprint.snapshot("closed+5s")
        spin(until: closedAt + 7)
        NewsGateFootprint.snapshot("closed+7s")
        report(reopen("news.reopen.warm", host: host, root: root, clock: clock, saved: saved))
        spin(0.5)
        autoreleasepool { host.detach() }
        autoreleasepool { host.bench.setDormant(true) }
        let closedAgain = CACurrentMediaTime()
        let savedAgain = autoreleasepool { ReadingPosition.read(host.bench) }
        let unloadWait = ProcessInfo.processInfo.environment["NEWS_GATE_UNLOAD_WAIT"].flatMap(Double.init) ?? 182.5
        spin(until: closedAgain + unloadWait)
        NewsGateFootprint.snapshot("closed+3m")
        var unload = NewsGateStep(name: "news.unload")
        unload.set("unloaded", host.bench.isUnloaded ? 1 : 0)
        unload.set("waitS", unloadWait)
        unload.set("loomTextKB", Double(LoomCaches.textBytes) / 1024)
        unload.set("loomImageKB", Double(LoomCaches.imageBytes) / 1024)
        if let stats = host.bench.unloadStats {
            unload.set("ms", stats.ms)
            unload.set("lists", Double(stats.lists))
            unload.set("records", Double(stats.records))
            unload.set("fullRecords", Double(stats.fullRecords))
            unload.set("retainedRows", Double(stats.retained))
            unload.set("snapshotKB", Double(stats.encodedBytes) / 1024)
        }
        report(unload)
        report(reopen("news.reopen.afterUnload", host: host, root: root, clock: clock, saved: savedAgain))
        spin(1.5)
        NewsGateFootprint.snapshot("reopenedAfterUnload")
        autoreleasepool { host.detach() }
        autoreleasepool { host.bench.setDormant(true) }
    }

    static func newsFling(_ name: String, host: NewsHost, surface: NewsLoomBench.Surface, page: [EngineFeedEntry], clock: NewsGateClock, peak: Double) -> NewsGateStep {
        let fillBefore = host.bench.fillStats(surface)
        guard let view = host.bench.loomView(surface), let id = host.bench.scrollId(surface), let scroll = view.scrollElement(id: id) else {
            var step = NewsGateStep(name: name)
            step.notes.append("no \(surface) list")
            return step
        }
        view.scroll(scroll, toOffset: 0, animated: false)
        spin(0.4)
        let bench = host.bench
        var step = fling(FlingTarget(name: name, view: view, scroll: scroll, direction: -1, placeholders: {
            bench.placeholders(surface).map { ($0.index, $0.top, $0.bottom) }
        }, pageArrival: {
            bench.appendForYou(page)
        }), clock: clock, peak: peak)
        step.set("posts", Double(bench.postCount(surface)))
        if let before = fillBefore, let after = bench.fillStats(surface) {
            let passes = after.passes - before.passes
            step.set("fillPasses", Double(passes))
            step.set("fillAvgMs", passes > 0 ? (after.fillMs - before.fillMs) / Double(passes) : 0)
            step.set("fillLayoutAvgMs", passes > 0 ? (after.layoutMs - before.layoutMs) / Double(passes) : 0)
            step.set("fillMaxMs", after.maxFillMs)
            step.set("fillLayoutMaxMs", after.maxLayoutMs)
        }
        step.set("loadMoreAsks", Double(bench.loadMoreRequests))
        return step
    }

    static func run(out: String?, peaks: [Double], chatOnly: Bool, newsOnly: Bool) -> Bool {
        Bootstrap.install()
        LabImageDecoder.install()
        ChatHistoryScene.prepare()
        _ = NewsGateContent.installed
        guard let context = LabAccount.context else { return false }
        LoomView.framesIgnoreOcclusion = true
        var steps: [NewsGateStep] = []
        func report(_ step: NewsGateStep) {
            print(step.line)
            fflush(stdout)
            steps.append(step)
        }
        let window = PerfSide.window(NSSize(width: sidebarWidth + readerWidth, height: height), index: 0)
        if let screen = NSScreen.main {
            window.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX + 20, y: screen.visibleFrame.minY + 20))
        }
        window.orderFrontRegardless()
        guard let root = window.contentView else { return false }
        let clock = NewsGateClock()
        clock.start(root)
        defer {
            clock.stop()
            window.close()
        }
        spin(0.3)

        var newsMessages: [[Message]] = []
        if !chatOnly {
            guard let fixture = NewsGateFixture.store(context: context, total: 480, forYouCount: 400) else {
                print("news-gate: fixture did not store")
                return false
            }
            let host = NewsHost(context: context)
            let footprintBefore = NewsGateFootprint.megabytes()
            NewsGateFootprint.snapshot("neverOpened")
            var (prewarmed, _) = measure("news.prewarm.hidden6s", clock: clock, minSeconds: 9, maxSeconds: 9, expectsFrame: false, action: {
                host.prewarm()
                autoreleasepool { host.bench.setDormant(true) }
            }, frame: { _ in false })
            prewarmed.set("republishes", Double(host.bench.republishCount))
            prewarmed.set("footprintBeforeMB", footprintBefore)
            prewarmed.set("footprintAfterMB", NewsGateFootprint.megabytes())
            prewarmed.notes.append("phases: " + host.phaseNote)
            report(prewarmed)
            if let pause = ProcessInfo.processInfo.environment["NEWS_GATE_PAUSE_BEFORE_OPEN"].flatMap(Double.init) {
                print("news-gate pausing \(pause) s before the open")
                fflush(stdout)
                spin(pause)
            }
            var wakeMs = 0.0
            var (opened, _) = measure("news.open.afterPrewarm", clock: clock, minSeconds: 1.0, maxSeconds: 8, action: {
                wakeMs = host.bench.wake()
                host.attach(to: root)
            }, frame: { _ in host.hasContent })
            opened.set("wakeMs", wakeMs)
            opened.set("forYouPosts", Double(host.bench.postCount(.reader)))
            opened.notes.append("phases: wake \(String(format: "%.1f", wakeMs)), " + host.phaseNote)
            report(opened)
            spin(0.8)
            NewsGateFootprint.snapshot("open")

            autoreleasepool { host.detach() }
            autoreleasepool { host.bench.setDormant(true) }
            let hiddenStart = host.bench.republishCount
            var (hidden, _) = measure("news.hidden.idle5s", clock: clock, minSeconds: 5, maxSeconds: 5, expectsFrame: false, action: {}, frame: { _ in false })
            hidden.set("republishesPerS", Double(host.bench.republishCount - hiddenStart) / 5)
            report(hidden)
            var (warm, _) = measure("news.open.warm", clock: clock, minSeconds: 0.8, maxSeconds: 5, action: {
                wakeMs = host.bench.wake()
                host.attach(to: root)
            }, frame: { _ in host.hasContent })
            warm.set("wakeMs", wakeMs)
            report(warm)
            spin(0.5)

            for (target, label) in [(1, "news.tab.forYou>added"), (0, "news.tab.added>forYou")] {
                let before = host.bench.rowCount(.reader)
                report(measure(label, clock: clock, minSeconds: 0.8, maxSeconds: 4, action: {
                    _ = host.bench.selectTab(target)
                }, frame: { _ in
                    host.bench.currentTab == target && host.bench.rowCount(.reader) != before && host.hasContent
                }).0)
                spin(0.4)
            }

            for expanded in [false, true] {
                var morphStart: Double?
                var morphEnd: Double?
                let label = expanded ? "news.mode.compact>expanded" : "news.mode.expanded>compact"
                var (step, _) = measure(label, clock: clock, minSeconds: 0.9, maxSeconds: 4, action: {
                    host.bench.setMode(expanded: expanded)
                }, frame: { elapsed in
                    let morphing = host.bench.isMorphing(.reader)
                    if morphStart == nil, morphing {
                        morphStart = elapsed * 1000
                    } else if morphStart != nil, morphEnd == nil, !morphing {
                        morphEnd = elapsed * 1000
                    }
                    return host.bench.isExpanded == expanded && host.hasContent
                })
                if let morphStart { step.set("morphStartMs", morphStart) } else { step.notes.append("no morph seen") }
                if let morphEnd { step.set("morphEndMs", morphEnd) }
                report(step)
                spin(0.4)
            }

            for (surface, label) in [(NewsLoomBench.Surface.sidebar, "news.republish.sidebarRows0"), (.reader, "news.republish.reader")] {
                var costs: [Double] = []
                var updates: [Double] = []
                for k in 0 ..< 8 {
                    let before = host.bench.republishCount(surface)
                    guard host.bench.touchRow(surface, quiet: k % 2 == 0) else { break }
                    if autoreleasepool(invoking: { Measure.spin(until: { host.bench.republishCount(surface) > before }, timeout: 1) }) {
                        costs.append(host.bench.lastRepublishMs(surface))
                    }
                    spin(0.05)
                    updates.append(autoreleasepool { host.bench.timeUpdateNow(surface) })
                }
                var step = stats(label, costs)
                step.set("rows", Double(host.bench.rowCount(surface)))
                step.set("updateNowMedianMs", percentile(updates, 0.5))
                step.set("updateNowMaxMs", updates.max() ?? 0)
                report(step)
                spin(0.2)
            }

            let openCalls = NewsGateContent.take()
            var openContent = stats("news.prepare.content.untilFling", openCalls.map(\.ms))
            openContent.set("onMain", Double(openCalls.filter(\.main).count))
            openContent.set("onMainMaxMs", openCalls.filter(\.main).map(\.ms).max() ?? 0)
            report(openContent)
            if let stack = NewsGateContent.mainStack {
                print("news-gate main-thread content build stack:\n" + stack.prefix(40).joined(separator: "\n"))
            }
            var pages = fixture.pages
            for peak in peaks {
                let page = pages.isEmpty ? [] : pages.removeFirst()
                report(autoreleasepool { newsFling("news.fling.reader@\(Int(peak))", host: host, surface: .reader, page: page, clock: clock, peak: peak) })
                spin(0.5)
            }
            for peak in peaks {
                report(autoreleasepool { newsFling("news.fling.sidebar@\(Int(peak))", host: host, surface: .sidebar, page: [], clock: clock, peak: peak) })
                spin(0.5)
            }
            NewsGateFootprint.snapshot("afterFlings")
            let calls = NewsGateContent.take()
            var content = stats("news.prepare.content.inFling", calls.map(\.ms))
            content.set("onMain", Double(calls.filter(\.main).count))
            content.set("onMainMaxMs", calls.filter(\.main).map(\.ms).max() ?? 0)
            report(content)
            spin(0.5)

            newsMessages = host.bench.forYouMessages()
            let width = NewsReaderLoomLibraryWidth.row(paneWidth: readerWidth)
            let readerTimes = offMain { host.bench.preparePostTimes(expanded: true, reader: true, width: width) }
            report(stats("news.prepare.readerPost", readerTimes))
            let compactTimes = offMain { host.bench.preparePostTimes(expanded: false, reader: false, width: sidebarWidth) }
            report(stats("news.prepare.compactPost", compactTimes))

            autoreleasepool { host.detach() }
            autoreleasepool { host.bench.setDormant(true) }
            let closedAt = CACurrentMediaTime()
            spin(1.5)
            NewsGateFootprint.snapshot("closed")
            if ProcessInfo.processInfo.environment["NEWS_GATE_CLOSE_WAIT"] == "1" {
                closeWait(host: host, root: root, clock: clock, closedAt: closedAt, report: report)
            }
            spin(0.3)
            let second = NewsHost(context: context)
            report(measure("news.open.direct", clock: clock, minSeconds: 0.8, maxSeconds: 6, action: {
                second.attach(to: root)
            }, frame: { _ in second.hasContent }).0)
            steps[steps.count - 1].notes.append("phases: " + second.phaseNote)
            second.detach()
            spin(0.3)
        }

        if !newsOnly {
            ChatBubbleCorpus.applyTheme(dark: false, wallpaper: "gradient", bubbled: true)
            spin(0.2)
            let size = NSSize(width: readerWidth, height: height)
            var benches: [ChatHistoryLoomBench] = []
            for label in ["chat.open.cold", "chat.open.warm"] {
                var made: ChatHistoryLoomBench?
                let (step, _) = measure(label, clock: clock, minSeconds: 0.8, maxSeconds: 6, action: {
                    made = ChatHistoryLoomBench(context: context, environment: LabLoom.environment, mode: .host, peer: ChatHistoryScene.peer, other: ChatHistoryScene.other, count: 400, size: size, pagination: .insert)
                    if let made {
                        made.view.frame = NSRect(x: sidebarWidth, y: 0, width: size.width, height: size.height)
                        root.addSubview(made.view)
                    }
                }, frame: { _ in
                    guard let view = made?.paginationView, let scroll = view.firstScroll(), let list = mainList(view) else { return false }
                    let top = displayedOffset(view, scroll)
                    let first = firstVisible(list, top: top)
                    return first < list.rowCount && unrealized(list, top: top, bottom: top + scroll.frame.height).isEmpty && list.lazyRows?[first] != nil
                })
                report(step)
                if let made { benches.append(made) }
                spin(0.4)
                if label == "chat.open.cold", let made {
                    made.view.removeFromSuperview()
                    spin(0.2)
                }
            }
            for bench in benches { bench.view.removeFromSuperview() }
            for peak in peaks {
                guard let bench = ChatHistoryLoomBench(context: context, environment: LabLoom.environment, mode: .host, peer: ChatHistoryScene.peer, other: ChatHistoryScene.other, count: 400, size: size, pagination: .insert) else { continue }
                bench.view.frame = NSRect(x: sidebarWidth, y: 0, width: size.width, height: size.height)
                root.addSubview(bench.view)
                spin(0.5)
                if let view = bench.paginationView, let scroll = view.firstScroll() {
                    report(fling(FlingTarget(name: "chat.fling@\(Int(peak))", view: view, scroll: scroll, direction: 1, placeholders: { [] }, pageArrival: {
                        _ = bench.applyOlderPage()
                    }), clock: clock, peak: peak))
                }
                bench.view.removeFromSuperview()
                benches.append(bench)
            }
            spin(0.2)

            if !newsMessages.isEmpty {
                let chatTimes = offMain { () -> [Double] in
                    var interactions: [PeerId: ChatInteraction] = [:]
                    var times: [Double] = []
                    let width = NewsReaderLoomLibraryWidth.row(paneWidth: readerWidth)
                    for messages in newsMessages {
                        guard let first = messages.first else { continue }
                        let peerId = first.id.peerId
                        let interaction = interactions[peerId] ?? ChatInteraction(chatLocation: .peer(peerId), context: context)
                        interactions[peerId] = interaction
                        let started = CACurrentMediaTime()
                        let entries = messageEntries(messages.map { MessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: false)) }, location: .peer(peerId), dayGrouping: false, renderType: theme.bubbled ? .bubble : .list, includeBottom: false, groupingPhotos: true, chatTheme: theme, accountPeerId: context.peerId)
                        for entry in entries {
                            let item = ChatMessagePreview.makeRow(NSMakeSize(width, 800), entry: entry, interaction: interaction, presentation: theme)
                            _ = item.makeSize(width)
                        }
                        times.append((CACurrentMediaTime() - started) * 1000)
                    }
                    return times
                }
                report(stats("chat.prepare.samePosts", chatTimes))
            }
        }

        if let out {
            let payload: [String: Any] = ["date": ISO8601DateFormatter().string(from: Date()), "peaksPxPerS": peaks, "steps": steps.map(\.json)]
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: out))
                print("news-gate wrote \(out)")
            }
        }
        let failed = steps.contains { step in step.values.contains { $0.0 == "gate" && $0.1 == 0 } }
        print("news-gate result \(failed ? "FAIL (placeholder rows on screen during a fling)" : "PASS")")
        return !failed
    }
}

enum NewsReaderLoomLibraryWidth {
    static func row(paneWidth: CGFloat) -> CGFloat {
        max(0, min(paneWidth, 640) - 4)
    }
}

enum NewsGateFootprint {
    static func run(_ tool: String, _ arguments: [String], into output: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        FileManager.default.createFile(atPath: output.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: output) else { return }
        process.standardOutput = handle
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return
        }
        try? handle.close()
    }

    static func traceReferences(_ label: String, directory: String) {
        guard let pattern = ProcessInfo.processInfo.environment["NEWS_GATE_TRACE_CLASS"], !pattern.isEmpty else { return }
        let pid = "\(ProcessInfo.processInfo.processIdentifier)"
        let listing = URL(fileURLWithPath: directory).appendingPathComponent("addresses-\(label).txt")
        run("/usr/bin/heap", [pid, "-addresses=\(pattern)"], into: listing)
        guard let text = try? String(contentsOf: listing, encoding: .utf8) else { return }
        var addresses: [String] = []
        for line in text.split(separator: "\n") {
            guard let range = line.range(of: "0x") else { continue }
            let address = line[range.lowerBound...].prefix { $0 != " " && $0 != ":" }
            if address.count > 4 { addresses.append(String(address)) }
            if addresses.count >= 3 { break }
        }
        for (index, address) in addresses.enumerated() {
            run("/usr/bin/leaks", [pid, "--traceTree=\(address)"], into: URL(fileURLWithPath: directory).appendingPathComponent("trace-\(label)-\(index).txt"))
        }
    }

    static func snapshot(_ label: String) {
        print(String(format: "news-gate memory %@ footprintMB=%.1f", label, megabytes()))
        guard let directory = ProcessInfo.processInfo.environment["NEWS_GATE_HEAP"] else { return }
        if label == "closed+3m" {
            traceReferences(label, directory: directory)
        }
        run("/usr/bin/footprint", ["-p", "\(ProcessInfo.processInfo.processIdentifier)"], into: URL(fileURLWithPath: directory).appendingPathComponent("footprint-\(label).txt"))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/heap")
        process.arguments = ["-s", "\(ProcessInfo.processInfo.processIdentifier)"]
        let output = URL(fileURLWithPath: directory).appendingPathComponent("heap-\(label).txt")
        FileManager.default.createFile(atPath: output.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: output) else { return }
        process.standardOutput = handle
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return
        }
        try? handle.close()
    }

    static func megabytes() -> Double {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/footprint")
        process.arguments = ["-p", "\(ProcessInfo.processInfo.processIdentifier)", "-f", "bytes"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return -1
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8),
              let range = text.range(of: "Footprint: ") else { return -1 }
        let digits = text[range.upperBound...].prefix { $0.isNumber }
        return (Double(digits) ?? -1) / 1_048_576
    }
}
