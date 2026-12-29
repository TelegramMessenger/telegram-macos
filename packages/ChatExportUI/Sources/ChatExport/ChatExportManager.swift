import ChatPermissions
import Foundation
import Localization
import PlatformServices
import Postbox
import TelegramCore
import Strings
import SwiftSignalKit

public struct ChatExportMediaTypes: OptionSet {
    public let rawValue: Int32
    public static let photos = ChatExportMediaTypes(rawValue: 1 << 0)
    public static let videoFiles = ChatExportMediaTypes(rawValue: 1 << 1)
    public static let voiceMessages = ChatExportMediaTypes(rawValue: 1 << 2)
    public static let videoMessages = ChatExportMediaTypes(rawValue: 1 << 3)
    public static let stickers = ChatExportMediaTypes(rawValue: 1 << 4)
    public static let gifs = ChatExportMediaTypes(rawValue: 1 << 5)
    public static let files = ChatExportMediaTypes(rawValue: 1 << 6)

    public static let all: ChatExportMediaTypes = [.photos, .videoFiles, .voiceMessages, .videoMessages, .stickers, .gifs, .files]
    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }
}

public struct ChatExportSettings {
    public var mediaTypes: ChatExportMediaTypes
    public var sizeLimit: Int64
    public var path: String
    public var fromTimestamp: Int32?
    public var untilTimestamp: Int32?
    public var lastMessages: Int?
    public var encrypted: Bool
    public init(mediaTypes: ChatExportMediaTypes, sizeLimit: Int64, path: String, fromTimestamp: Int32? = nil, untilTimestamp: Int32? = nil, lastMessages: Int? = nil, encrypted: Bool = true) {
        (self.mediaTypes, self.sizeLimit, self.path, self.encrypted) = (mediaTypes, sizeLimit, path, encrypted)
        (self.fromTimestamp, self.untilTimestamp, self.lastMessages) = (fromTimestamp, untilTimestamp, lastMessages)
    }
}

package func chatExportVerifiedRestriction(context: ChatExportContext, peerId: PeerId) -> Signal<Bool?, NoError> {
    let refreshed: Signal<Bool, NoError>
    if peerId.namespace == Namespaces.Peer.CloudUser, peerId != context.peerId {
        refreshed = context.refresh(peerId)
    } else {
        refreshed = .single(true)
    }
    return refreshed
    |> take(1)
    |> mapToSignal { isFresh -> Signal<Bool?, NoError> in
        guard isFresh else {
            return .single(nil)
        }
        return context.postbox.transaction { transaction -> Bool? in
            guard let peer = transaction.getPeer(peerId) else {
                return nil
            }
            return chatExportIsRestricted(peer: peer, cachedData: transaction.getPeerCachedData(peerId: peerId))
        }
    }
}

private extension Message {
    var chatExportReplyAttribute: ReplyMessageAttribute? {
        return attributes.lazy.compactMap { $0 as? ReplyMessageAttribute }.first
    }
}

func chatExportReplyPeerId(_ replyTo: MessageId?, in peerId: PeerId) -> PeerId? {
    guard let replyTo, replyTo.peerId != peerId else {
        return nil
    }
    return replyTo.peerId
}

func chatExportMessageId(_ id: MessageId, in peerId: PeerId) -> Int32 {
    return id.peerId == peerId ? id.id : -id.id
}

package func chatExportPeerId(_ peerId: PeerId) -> Int64 {
    return peerId.id._internalGetInt64Value()
}

func chatExportPlaceholder(_ media: Media) -> ExportMediaRender {
    switch media {
    case let dice as TelegramMediaDice:
        return .unsupported(title: dice.emoji, status: dice.value.map { "Value: \($0)" })
    case let invoice as TelegramMediaInvoice:
        return .unsupported(title: invoice.title, status: invoice.description)
    case let paid as TelegramMediaPaidContent:
        return .unsupported(title: "Paid media", status: "Items: \(paid.extendedMedia.count), Stars: \(paid.amount)")
    case is TelegramMediaStory:
        return .unsupported(title: "Story", status: nil)
    case let giveaway as TelegramMediaGiveaway:
        return .unsupported(title: "Giveaway", status: "Winners: \(giveaway.quantity)")
    case let results as TelegramMediaGiveawayResults:
        return .unsupported(title: "Giveaway results", status: "Winners: \(results.winnersCount)")
    case let game as TelegramMediaGame:
        return .unsupported(title: game.title, status: game.description)
    case is TelegramMediaWidget:
        return .unsupported(title: "Widget", status: nil)
    case is TelegramMediaLiveStream:
        return .unsupported(title: "Live stream", status: nil)
    case is TelegramMediaExpiredContent:
        return .unsupported(title: "Expired media", status: nil)
    default:
        return .unsupported(title: "Unsupported media", status: nil)
    }
}

func chatExportReactionText(_ reaction: MessageReaction.Reaction, media: [MediaId: Media]) -> String {
    switch reaction {
    case let .builtin(emoji):
        return emoji
    case let .custom(fileId):
        let file = media[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile
        for case let .CustomEmoji(_, _, alt, _) in file?.attributes ?? [] where !alt.isEmpty {
            return alt
        }
        return "\u{1F44B}"
    case .stars:
        return "\u{2B50}"
    }
}

func chatExportViaBot(_ attributes: [MessageAttribute], peers: SimpleDictionary<PeerId, Peer>) -> String? {
    let peerId = attributes.compactMap { ($0 as? InlineBotMessageAttribute)?.peerId }.first
    return peerId.flatMap { peers[$0]?.addressName }
}

func chatExportSignature(_ attributes: [MessageAttribute]) -> String? {
    return attributes.compactMap { ($0 as? AuthorSignatureMessageAttribute)?.signature }.first
}

func chatExportSkipsMessage(_ message: Message, cachedData: CachedPeerData? = nil) -> Bool {
    if message.containsSecretMedia || message.isCopyProtected(cachedData: cachedData) {
        return true
    }
    if message.media.first is TelegramMediaAction, let replyAttribute = message.chatExportReplyAttribute, let target = message.associatedMessages[replyAttribute.messageId] {
        return target.containsSecretMedia || target.isCopyProtected(cachedData: target.id.peerId == message.id.peerId ? cachedData : nil)
    }
    return false
}

package struct ChatExportContext {
    package let peerId: PeerId
    package let postbox: Postbox
    package let stagingRoot: URL
    package let keepsCancelled: Bool
    package let colors: () -> ExportThemeColors
    package let title: (Peer) -> String
    package let fileExtension: (String) -> String?
    package let serviceText: (Message) -> (String, [MessageTextEntity])
    package let refresh: (PeerId) -> Signal<Bool, NoError>
    package let find: (PeerId, Int32) -> Signal<MessageId?, NoError>
    package let history: (PeerId, MessageHistoryAnchorIndex, Int) -> Signal<MessageHistoryView, NoError>
    package let status: (Message, TelegramMediaFile) -> Signal<MediaResourceStatus, NoError>
    package let saved: (URL) -> Void

    package init(peerId: PeerId, postbox: Postbox, stagingRoot: URL, keepsCancelled: Bool, colors: @escaping () -> ExportThemeColors, title: @escaping (Peer) -> String,
                 fileExtension: @escaping (String) -> String?, serviceText: @escaping (Message) -> (String, [MessageTextEntity]), refresh: @escaping (PeerId) -> Signal<Bool, NoError>,
                 find: @escaping (PeerId, Int32) -> Signal<MessageId?, NoError>, history: @escaping (PeerId, MessageHistoryAnchorIndex, Int) -> Signal<MessageHistoryView, NoError>,
                 status: @escaping (Message, TelegramMediaFile) -> Signal<MediaResourceStatus, NoError>, saved: @escaping (URL) -> Void) {
        (self.peerId, self.postbox, self.stagingRoot, self.keepsCancelled, self.colors, self.title) = (peerId, postbox, stagingRoot, keepsCancelled, colors, title)
        (self.fileExtension, self.serviceText, self.refresh, self.find, self.history, self.status, self.saved) = (fileExtension, serviceText, refresh, find, history, status, saved)
    }
}

package func exportChatToHtml(context: ChatExportContext, peerId: PeerId, peerTitle: String, settings: ChatExportSettings, password: String? = nil) -> Signal<ExportUpdate, NoError> {
    let folderName = { chatExportFolderName(peerTitle).component(lengthUnit: .forVolume(containing: context.stagingRoot)) }
    return exportUpdates(on: "org.telegram.chatExport", encrypted: settings.encrypted, password: password, stagingRoot: context.stagingRoot, destinationPath: settings.path, folderName: folderName) { outputURL, cancelled, emit in
        let run = ChatExportRun(context: context, peerId: peerId, peerTitle: peerTitle, settings: settings, cancelled: cancelled, outputURL: outputURL, emit: emit)
        if !run.run(), outputURL == nil, !context.keepsCancelled, cancelled.with({ $0 }), let folder = run.chatBaseURL {
            try? FileManager.default.removeItem(at: folder)
        }
    }
}

package func initialsFor(_ name: String) -> String {
    let initials = name.split(separator: " ", maxSplits: 2).prefix(2).compactMap(\.first)
    return initials.isEmpty ? name.prefix(1).uppercased() : String(initials).uppercased()
}

private func chatExportFolderName(_ peerTitle: String) -> ChatExportName {
    return ChatExportName(peerTitle, prefix: "ChatExport_", isDirectory: true)
}

package func colorIndexForInt(_ value: Int64) -> Int {
    return Int(UInt64(bitPattern: value) % 8)
}

package func colorIndexFor(_ peerId: PeerId) -> Int {
    return colorIndexForInt(peerId.toInt64())
}

package var exportLocale: Locale { SystemLanguage.formats(for: appCurrentLanguage.languageCode) }

package func isoDate(_ timestamp: Int32) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
}

package func exportBlockingFirst<T>(_ signal: Signal<T, NoError>, timeout: Double, isCancelled: () -> Bool, progress: () -> Float = { 0 }) -> T? {
    let semaphore = DispatchSemaphore(value: 0)
    var result: T?
    let disposable = signal.start(next: { value in
        result = value
        semaphore.signal()
    }, completed: {
        semaphore.signal()
    })
    var deadline = timeout > 0 ? Date().addingTimeInterval(timeout) : Date.distantFuture
    var lastProgress: Float = 0
    while semaphore.wait(timeout: .now() + 0.2) == .timedOut {
        let currentProgress = progress()
        if timeout > 0, currentProgress > lastProgress {
            lastProgress = currentProgress
            deadline = Date().addingTimeInterval(timeout)
        }
        if isCancelled() || Date() > deadline {
            disposable.dispose()
            return nil
        }
    }
    disposable.dispose()
    return result
}

package func loadWholeChatList(_ postbox: Postbox, timeout: Double = 60.0, isCancelled: () -> Bool) -> Bool {
    [.root, Namespaces.PeerGroup.archive].allSatisfy { group in
        let key = PostboxViewKey.allChatListHoles(group), requested = Atomic<Float>(value: 0)
        let whole = postbox.combinedView(keys: [key]) |> map { ($0.views[key] as? AllChatListHolesView)?.latestHole } |> distinctUntilChanged |> mapToSignal { hole -> Signal<Void, NoError> in
            guard let hole else { return .single(()) }
            _ = requested.modify { $0 + 1 }
            let index = ChatListIndex(pinningIndex: nil, messageIndex: hole.index).successor
            return postbox.aroundChatListView(groupId: group, index: index, count: 10, summaryComponents: ChatListEntrySummaryComponents()) |> mapToSignal { _ in .never() }
        }
        return exportBlockingFirst(whole, timeout: timeout, isCancelled: isCancelled, progress: { requested.with { $0 } }) != nil
    }
}

package final class ChatExportRun {
    private let context: ChatExportContext
    private let peerId: PeerId
    private let peerTitle: String
    private let settings: ChatExportSettings
    private let cancelled: Atomic<Bool>
    private let emit: (ExportUpdate) -> Void
    private let outputURL: URL?
    private let format: ExportFormat
    private let jsonSink: (([String: Any]) -> Void)?
    private let jsonMediaPrefix: String
    private let downloadTimeout: Double

    private var writer: ChatExportHtmlWriter!
    package private(set) var chatBaseURL: URL!
    private var authorAvatars: [PeerId: String?] = [:]
    private let files = ExportFileSaver()

    private var processedCount = 0
    private var totalCount = 0
    private var mediaValue: ExportMediaProgress?
    private var peerCachedData: CachedPeerData?

    package private(set) var resultEntryURL: URL?
    package private(set) var resultMessageCount: Int = 0

    package init(context: ChatExportContext, peerId: PeerId, peerTitle: String, settings: ChatExportSettings, cancelled: Atomic<Bool>, outputURL: URL? = nil, format: ExportFormat = .html, jsonSink: (([String: Any]) -> Void)? = nil, jsonMediaPrefix: String = "", downloadTimeout: Double = 180, emit: @escaping (ExportUpdate) -> Void) {
        (self.context, self.peerId, self.peerTitle, self.settings, self.cancelled, self.outputURL) = (context, peerId, peerTitle, settings, cancelled, outputURL)
        (self.format, self.jsonSink, self.jsonMediaPrefix, self.downloadTimeout, self.emit) = (format, jsonSink, jsonMediaPrefix, downloadTimeout, emit)
    }

    private var isCancelled: Bool { cancelled.with { $0 } }

    // MARK: - Driver

    @discardableResult
    package func run(isVerified: Bool = false) -> Bool {
        if !isVerified {
            let isRestricted = blockingFirst(chatExportVerifiedRestriction(context: context, peerId: peerId), timeout: 30.0) ?? nil
            if isRestricted != false {
                emit(.failed(ExportFailure(isRestricted == true ? .copyRestricted : .unverified)))
                return false
            }
        }
        let peerId = self.peerId
        peerCachedData = blockingFirst(context.postbox.transaction { transaction in
            transaction.getPeerCachedData(peerId: peerId)
        }, timeout: 30.0) ?? nil
        let baseURL = outputURL ?? destinationURL()
        chatBaseURL = baseURL
        do {
            if format.includesHtml {
                let header = gatherChatHeader()
                writer = ChatExportHtmlWriter(baseURL: baseURL, chatName: peerTitle, avatarSrc: header.avatarSrc, colorIndex: colorIndexFor(peerId),
                                              initials: initialsFor(peerTitle), subtitle: header.subtitle, themeColors: context.colors())
                try writer.begin()
            } else {
                try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
            }
        } catch {
            emit(.failed(ExportFailure(.folder)))
            return false
        }

        func historyFailure() -> Bool {
            if !isCancelled { emit(.failed(ExportFailure(.history))) }
            return false
        }
        processedCount = 0
        mediaValue = nil
        guard let selection = historySelection() else { return historyFailure() }
        totalCount = selection.limit ?? 0
        let first = selection.lowerBound ?? settings.fromTimestamp.flatMap(historyIndex)
        let start = first.map(MessageHistoryAnchorIndex.message) ?? .lowerBound
        var afterIndex: MessageIndex?
        var seen = Set<MessageId>()
        do {
            pages: while !isCancelled && !selection.isFilled(exported: processedCount) {
                guard let (view, hasMore) = loadPage(from: start, edge: afterIndex, earlier: false) else {
                    return historyFailure()
                }
                if selection.coversWholeChat, let count = view.entries.lazy.compactMap({ $0.location?.count }).max() {
                    totalCount = max(totalCount, count)
                }
                for entry in view.entries {
                    if let afterIndex, entry.index <= afterIndex {
                        continue
                    }
                    if isCancelled { return false }
                    guard seen.insert(entry.message.id).inserted else { continue }
                    let exportable = !chatExportSkipsMessage(entry.message, cachedData: peerCachedData)
                    switch selection.step(entry.index, exportable: exportable, exported: processedCount) {
                    case .stop: break pages
                    case .skip: continue
                    case .export:
                        try appendMessage(entry.message)
                        processedCount += 1
                        if processedCount % 15 == 0 {
                            emitProgress()
                        }
                        if selection.isFilled(exported: processedCount) {
                            break pages
                        }
                    }
                }
                guard hasMore, let last = view.entries.last else { break }
                if afterIndex == last.index {
                    emit(.failed(ExportFailure(.pagination)))
                    return false
                }
                afterIndex = last.index
            }
            guard !isCancelled else { return false }
            if format.includesHtml {
                try files.check()
                resultEntryURL = try writer.finish()
            }
        } catch {
            emit(.failed(ExportFailure(.files, detail: error.localizedDescription)))
            return false
        }
        resultMessageCount = processedCount

        if isCancelled {
            return false
        }
        mediaValue = nil
        emit(.progress(ExportProgress(processed: processedCount, total: max(totalCount, processedCount))))
        emit(.completed(resultEntryURL ?? chatBaseURL, encrypted: false))
        return true
    }

    private func emitProgress() {
        // Use the real total when known (0 = unknown). Never fake it as
        // processedCount — that would show a misleading 100%.
        emit(.progress(ExportProgress(processed: processedCount, total: totalCount, media: mediaValue)))
    }

    private func setMediaProgress(name: String, progress: Float) {
        mediaValue = ExportMediaProgress(name: name, progress: progress)
        emitProgress()
    }

    private func destinationURL() -> URL {
        return chatExportFolderName(peerTitle).createdFolder(in: URL(fileURLWithPath: settings.path, isDirectory: true))
    }

    private func loadPage(from start: MessageHistoryAnchorIndex, edge: MessageIndex?, earlier: Bool) -> (MessageHistoryView, Bool)? {
        func hasMore(_ view: MessageHistoryView) -> Bool {
            earlier ? view.earlierId != nil || view.holeEarlier : view.laterId != nil || view.holeLater
        }
        let page = context.history(peerId, edge.map(MessageHistoryAnchorIndex.message) ?? start, 100)
        |> filter { view in
            guard hasMore(view) else { return true }
            guard let edge else { return !view.entries.isEmpty }
            return view.entries.contains { earlier ? $0.index < edge : $0.index > edge }
        }
        |> take(1)
        return blockingFirst(page, timeout: 90.0).map { ($0, hasMore($0)) }
    }

    private func historySelection() -> ChatExportSelection? {
        guard let count = settings.lastMessages else {
            return ChatExportSelection(from: settings.fromTimestamp, until: settings.untilTimestamp)
        }
        let start = settings.untilTimestamp.flatMap(historyIndex).map(MessageHistoryAnchorIndex.message) ?? .upperBound
        return ChatExportSelection.newest(count, from: settings.fromTimestamp, until: settings.untilTimestamp) { edge in
            guard !isCancelled, let (view, hasMore) = loadPage(from: start, edge: edge, earlier: true) else {
                return nil
            }
            let candidates = view.entries.map { ChatExportCandidate(index: $0.index, exportable: !chatExportSkipsMessage($0.message, cachedData: peerCachedData)) }
            return ChatExportEarlierPage(candidates: candidates, hasMoreEarlier: hasMore)
        }
    }

    private func historyIndex(at timestamp: Int32) -> MessageIndex? {
        let id = blockingFirst(context.find(peerId, timestamp), timeout: 30.0) ?? nil
        return id.map { MessageIndex(id: $0, timestamp: timestamp) }
    }

    // MARK: - Message → model

    private func exportId(_ message: Message) -> Int32 {
        return chatExportMessageId(message.id, in: peerId)
    }

    private func appendMessage(_ message: Message) throws {
        if message.media.first is TelegramMediaAction {
            let (text, entities) = context.serviceText(message)
            let html = format.includesHtml ? ChatExportHtmlWriter.renderEntities(text: text, entities: entities) : ""
            if !html.isEmpty {
                try writer.appendService(id: exportId(message), html: html, timestamp: message.timestamp)
            }
            if format.includesJson {
                var object = messageFields(id: exportId(message), timestamp: message.timestamp, type: "service")
                object["action"] = text
                jsonSink?(object)
            }
            return
        }

        let authorPeer = message.author ?? message.peers[message.id.peerId]
        let name = authorPeer.map(context.title) ?? "Unknown"
        let colorIndex = colorIndexFor(authorPeer?.id ?? message.id.peerId)
        let initials = initialsFor(name)
        let page = message.richText.map { $0.fullInstantPage ?? $0.instantPage }
        let pageBlocks = page.map { ChatExportHtmlWriter.mediaBlocks($0.blocks) } ?? []
        let pageMedia = page.map { buildPageMedia($0, blocks: pageBlocks, message: message) } ?? [:]
        let textHtml: String
        if !format.includesHtml {
            textHtml = ""
        } else if let page {
            textHtml = try ChatExportHtmlWriter.renderInstantPage(page) { block in
                try pageRender(block, media: pageMedia).map { try writer.renderMedia($0.media) } ?? ""
            }
        } else {
            textHtml = ChatExportHtmlWriter.renderEntities(text: message.text, entities: message.textEntitiesAttribute?.entities ?? [])
        }

        let forwarded = message.forwardInfo.flatMap { info in
            info.author.map(context.title) ?? info.authorSignature ?? info.source.map(context.title)
        }
        let replyTo = message.chatExportReplyAttribute?.messageId
        let edited = message.attributes.contains { ($0 as? EditedMessageAttribute)?.isHidden == false }
        let reactions = format.includesHtml ? message.reactionsAttribute?.reactions.map { reaction in
            (emoji: chatExportReactionText(reaction.value, media: message.associatedMedia), count: reaction.count)
        } : nil

        let media = buildMedia(message, colorIndex: colorIndex)
        let avatarSrc = authorAvatarSrc(authorPeer)
        try files.check()
        let replyPeerId = chatExportReplyPeerId(replyTo, in: message.id.peerId)

        let model = ExportMessageModel(
            id: exportId(message), timestamp: message.timestamp, authorId: authorPeer?.id, authorName: name, colorIndex: colorIndex,
            initials: initials, textHtml: textHtml, forwardedFrom: forwarded, replyToId: replyTo.map { chatExportMessageId($0, in: replyPeerId ?? peerId) },
            replyToPeerId: replyPeerId, viaBot: chatExportViaBot(message.attributes, peers: message.peers), editedSuffix: edited ? "edited" : nil,
            media: media, reactions: reactions ?? [], signature: chatExportSignature(message.attributes), avatarSrc: avatarSrc
        )
        if format.includesHtml {
            try writer.appendMessage(model)
        }
        if format.includesJson {
            var object = buildMessageJson(message, model: model, page: page)
            let blocks = pageBlocks.compactMap { block in pageRender(block, media: pageMedia).map { richBlockJson(block, type: $0.type, media: $0.media) } }
            if let page, !blocks.isEmpty || !page.isComplete {
                object["rich_message"] = ["part": !page.isComplete, "blocks": blocks] as [String: Any]
            }
            jsonSink?(object)
        }
    }

    // MARK: - Media

    private func webpageAccentHex(_ colorIndex: Int) -> String {
        let palette = ["#ff5555", "#64bf47", "#ffab00", "#4f9cd9", "#9884e8", "#e671a5", "#47bcd1", "#ff8c44"]
        return palette[((colorIndex % 8) + 8) % 8]
    }

    private func buildMedia(_ message: Message, colorIndex: Int) -> [ExportMediaRender] {
        var result: [ExportMediaRender] = []
        for (index, media) in message.media.enumerated() {
            if media is TelegramMediaAction {
                continue
            }
            if let image = media as? TelegramMediaImage {
                result.append(buildPhoto(image, message: message, index: index))
            } else if let file = media as? TelegramMediaFile {
                result.append(buildFile(file, message: message, index: index))
            } else if let contact = media as? TelegramMediaContact {
                result.append(.contact(firstName: contact.firstName, lastName: contact.lastName, phone: contact.phoneNumber))
            } else if let map = media as? TelegramMediaMap {
                let title = map.venue?.title ?? "Location"
                result.append(.location(latitude: map.latitude, longitude: map.longitude, title: title, address: map.venue?.address))
            } else if let poll = media as? TelegramMediaPoll {
                result.append(.poll(poll))
            } else if let todo = media as? TelegramMediaTodo {
                result.append(.checklist(todo))
            } else if let webpage = media as? TelegramMediaWebpage {
                if case let .Loaded(content) = webpage.content {
                    var photoSrc: String?
                    if settings.mediaTypes.contains(.photos), let image = content.image, let representation = largestImageRepresentation(image.representations) {
                        photoSrc = download(media: image, resource: representation.resource, contentType: .image, subdir: "webpage_thumbs", fileName: ChatExportName("webpage_\(exportId(message))_\(index).jpg"), message: message, showProgress: false)
                    }
                    result.append(.webpage(siteName: content.websiteName, title: content.title, text: content.text, url: content.url, photo: photoSrc, accent: webpageAccentHex(colorIndex)))
                }
            } else {
                result.append(chatExportPlaceholder(media))
            }
        }
        return result
    }

    private func buildPageMedia(_ page: InstantPage, blocks: [InstantPageBlock], message: Message) -> [MediaId: ExportMediaRender] {
        var result: [MediaId: ExportMediaRender] = [:]
        for block in blocks {
            guard let id = pageAttachment(block)?.id, result[id] == nil, let media = page.media[id]?._asMedia() else {
                continue
            }
            let index = message.media.count + result.count
            if let image = media as? TelegramMediaImage {
                result[id] = buildPhoto(image, message: message, index: index)
            } else if let file = media as? TelegramMediaFile {
                result[id] = buildFile(file, message: message, index: index)
            }
        }
        return result
    }

    private func pageAttachment(_ block: InstantPageBlock) -> (id: MediaId, type: String)? {
        switch block {
        case let .image(id, _, _, _, _): return (id, "photo")
        case let .video(id, _, _, _, _): return (id, "video")
        case let .audio(id, _): return (id, "audio")
        case let .document(id, _): return (id, "file")
        default: return nil
        }
    }

    private func pageRender(_ block: InstantPageBlock, media: [MediaId: ExportMediaRender]) -> (type: String, media: ExportMediaRender)? {
        if case let .map(latitude, longitude, _, _, _) = block {
            return latitude.isFinite && longitude.isFinite ? ("map", .location(latitude: latitude, longitude: longitude, title: "Location", address: nil)) : nil
        }
        return pageAttachment(block).flatMap { item in
            media[item.id].map { (item.type, $0) }
        }
    }

    private func richBlockJson(_ block: InstantPageBlock, type: String, media: ExportMediaRender) -> [String: Any] {
        var object = Self.jsonMedia(media, prefix: jsonMediaPrefix)
        object["type"] = type
        object["caption"] = ChatExportHtmlWriter.richCaptionJSON(block)
        return object
    }

    private func buildPhoto(_ image: TelegramMediaImage, message: Message, index: Int) -> ExportMediaRender {
        guard settings.mediaTypes.contains(.photos) else {
            return .photo(src: nil, width: nil, height: nil)
        }
        guard let representation = largestImageRepresentation(image.representations) else {
            return .unavailable(.photo(src: nil, width: nil, height: nil))
        }
        let width = Int(representation.dimensions.width)
        let height = Int(representation.dimensions.height)
        let src = download(media: image, resource: representation.resource, contentType: .image, subdir: "photos", fileName: ChatExportName("photo_\(exportId(message))_\(index).jpg"), message: message, showProgress: false)
        let photo = ExportMediaRender.photo(src: src, width: width, height: height)
        return src == nil && !isCancelled ? .unavailable(photo) : photo
    }

    private func buildFile(_ file: TelegramMediaFile, message: Message, index: Int) -> ExportMediaRender {
        var isUnavailable = false
        let render = buildFile(file, message: message, index: index, isUnavailable: &isUnavailable)
        return isUnavailable && !isCancelled ? .unavailable(render) : render
    }

    private func buildFile(_ file: TelegramMediaFile, message: Message, index: Int, isUnavailable: inout Bool) -> ExportMediaRender {
        let contentType = MediaResourceUserContentType(file: file)
        let sizeWithinLimit = (file.size ?? 0) <= settings.sizeLimit

        func downloadThumb() -> String? {
            guard let representation = largestImageRepresentation(file.previewRepresentations) else {
                return nil
            }
            return download(media: file, resource: representation.resource, contentType: .image, subdir: "thumbs", fileName: ChatExportName("thumb_\(exportId(message))_\(index).jpg"), message: message, showProgress: false)
        }

        func downloadMain(_ subdir: String, ext: String?) -> String? {
            guard sizeWithinLimit else {
                return nil
            }
            let baseName = file.fileName ?? "file_\(exportId(message))_\(index)"
            let resolvedExt = ext ?? (context.fileExtension(file.mimeType) ?? file.fileName?.pathWithSingleSlashes.pathExtension ?? "")
            let name = ChatExportName(baseName, prefix: "\(exportId(message))_", defaultExtension: resolvedExt)
            let src = download(media: file, resource: file.resource, contentType: contentType, subdir: subdir, fileName: name, message: message, showProgress: true)
            isUnavailable = src == nil
            return src
        }

        if file.isInstantVideo {
            guard settings.mediaTypes.contains(.videoMessages) else {
                return .roundVideo(thumb: nil, src: nil, duration: nil)
            }
            return .roundVideo(thumb: downloadThumb(), src: downloadMain("round_video_messages", ext: "mp4"), duration: videoDuration(file))
        }
        if file.isVoice {
            let src = settings.mediaTypes.contains(.voiceMessages) ? downloadMain("voice_messages", ext: "ogg") : nil
            return .voice(src: src, status: durationOrSize(file))
        }
        if file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
            guard settings.mediaTypes.contains(.stickers) else {
                return .sticker(src: nil, thumb: nil, width: nil, height: nil, emoji: stickerEmoji(file))
            }
            let thumb = downloadThumb()
            let src = downloadMain("stickers", ext: nil) ?? (isUnavailable ? nil : thumb)
            let dimensions = mediaDimensions(file)
            return .sticker(src: src, thumb: thumb, width: dimensions?.0, height: dimensions?.1, emoji: stickerEmoji(file))
        }
        if file.isVideo && file.isAnimated {
            guard settings.mediaTypes.contains(.gifs) else {
                return .gif(thumb: nil, src: nil)
            }
            return .gif(thumb: downloadThumb(), src: downloadMain("gifs", ext: "mp4"))
        }
        if file.isVideo {
            guard settings.mediaTypes.contains(.videoFiles) else {
                return .video(thumb: nil, src: nil, duration: nil, width: nil, height: nil)
            }
            let dimensions = mediaDimensions(file)
            return .video(thumb: downloadThumb(), src: downloadMain("video_files", ext: "mp4"), duration: videoDuration(file), width: dimensions?.0, height: dimensions?.1)
        }
        let includeFiles = settings.mediaTypes.contains(.files)
        let src = includeFiles ? downloadMain("files", ext: nil) : nil
        if file.isMusic {
            return .audio(src: src, title: musicTitle(file), status: fileSize(file))
        }
        return .file(src: src, thumb: includeFiles ? downloadThumb() : nil, title: file.fileName ?? "File", status: fileSize(file))
    }

    private func download(media: Media, resource: MediaResource, contentType: MediaResourceUserContentType, subdir: String, fileName: ChatExportName, message: Message, showProgress: Bool) -> String? {
        if isCancelled {
            return nil
        }
        let messageRef = MessageReference(message)
        let reference: MediaResourceReference
        if let file = media as? TelegramMediaFile {
            reference = FileMediaReference.message(message: messageRef, media: file).resourceReference(resource)
        } else if let image = media as? TelegramMediaImage {
            reference = ImageMediaReference.message(message: messageRef, media: image).resourceReference(resource)
        } else {
            return nil
        }

        let progressValue = Atomic<Float>(value: 0)
        var statusDisposable: Disposable?
        let mediaName = (media as? TelegramMediaFile)?.fileName ?? fileName.component(lengthUnit: .utf8)
        if showProgress, let file = media as? TelegramMediaFile {
            statusDisposable = context.status(message, file).start(next: { status in
                if case let .Fetching(_, progress) = status {
                    _ = progressValue.swap(progress)
                }
            })
            setMediaProgress(name: mediaName, progress: 0)
        }

        let data = downloadedForExport(resource, reference, in: context.postbox.mediaBox, for: .peer(peerId), as: contentType, timeout: downloadTimeout, isCancelled: { isCancelled }, progress: {
            let progress = progressValue.with { $0 }
            if showProgress {
                setMediaProgress(name: mediaName, progress: progress)
            }
            return progress
        })
        statusDisposable?.dispose()
        if showProgress {
            // Keep the last file "sticky" at 100% so the modal's media row does
            // not flicker to a placeholder between downloads (static height).
            setMediaProgress(name: mediaName, progress: 1.0)
        }

        guard let data, let destination = files.save(data, as: fileName, in: subdir, of: chatBaseURL) else {
            return nil
        }
        context.saved(destination)
        return "\(subdir)/\(destination.lastPathComponent)"
    }

    // MARK: - Media helpers

    private func videoDuration(_ file: TelegramMediaFile) -> String? {
        for case let .Video(duration, _, _, _, _, _, _) in file.attributes {
            return formatDuration(duration.wholeSeconds)
        }
        return nil
    }

    private func mediaDimensions(_ file: TelegramMediaFile) -> (Int, Int)? {
        for attribute in file.attributes {
            if case let .Video(_, size, _, _, _, _, _) = attribute {
                return (Int(size.width), Int(size.height))
            }
            if case let .ImageSize(size) = attribute {
                return (Int(size.width), Int(size.height))
            }
        }
        return nil
    }

    private func stickerEmoji(_ file: TelegramMediaFile) -> String? {
        for case let .Sticker(displayText, _, _) in file.attributes {
            return displayText.isEmpty ? nil : displayText
        }
        return nil
    }

    private func durationOrSize(_ file: TelegramMediaFile) -> String {
        for case let .Audio(_, duration, _, _, _) in file.attributes {
            return formatDuration(duration)
        }
        return fileSize(file)
    }

    private func musicTitle(_ file: TelegramMediaFile) -> String {
        for case let .Audio(_, _, title, performer, _) in file.attributes {
            let parts = [performer, title].compactMap { $0 }.filter { !$0.isEmpty }
            if !parts.isEmpty {
                return parts.joined(separator: " – ")
            }
        }
        return file.fileName ?? "Audio"
    }

    private func fileSize(_ file: TelegramMediaFile) -> String {
        guard let size = file.size, size > 0 else {
            return ""
        }
        return String.prettySized(with: Int(size))
    }

    private func formatDuration(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let hours = s / 3600
        let minutes = (s % 3600) / 60
        let secs = s % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    private func gatherChatHeader() -> (avatarSrc: String?, subtitle: String?) {
        let peerId = self.peerId
        let signal = context.postbox.transaction { transaction -> (Peer?, CachedPeerData?) in
            return (transaction.getPeer(peerId), transaction.getPeerCachedData(peerId: peerId))
        }
        guard let result = blockingFirst(signal, timeout: 30.0), let peer = result.0 else {
            return (nil, nil)
        }
        return (peerId == context.peerId ? nil : downloadPeerAvatar(peer, fileName: "avatar.jpg"), chatHeaderSubtitle(peer: peer, cachedData: result.1))
    }

    private func downloadPeerAvatar(_ peer: Peer, fileName: String) -> String? {
        guard let representation = largestImageRepresentation(peer.profileImageRepresentations), let peerReference = PeerReference(peer) else {
            return nil
        }
        return downloadedForExport(representation.resource, .avatar(peer: peerReference, resource: representation.resource), in: context.postbox.mediaBox, for: .peer(peer.id), as: .image, timeout: 30.0, isCancelled: { isCancelled })
            .flatMap { files.save($0, as: fileName, in: "photos", of: chatBaseURL) }
    }

    private func authorAvatarSrc(_ peer: Peer?) -> String? {
        guard let peer = peer else {
            return nil
        }
        if let cached = authorAvatars[peer.id] {
            return cached
        }
        let src = downloadPeerAvatar(peer, fileName: "author_\(UInt64(bitPattern: peer.id.toInt64())).jpg")
        authorAvatars[peer.id] = src
        return src
    }

    private func chatHeaderSubtitle(peer: Peer, cachedData: CachedPeerData?) -> String? {
        func countLabel(_ count: some BinaryInteger, _ noun: String) -> String {
            count == 1 ? "1 \(noun)" : "\(count) \(noun)s"
        }
        if let channel = peer as? TelegramChannel {
            let count = (cachedData as? CachedChannelData)?.participantsSummary.memberCount
            switch channel.info {
            case .broadcast: return count.map { countLabel($0, "subscriber") } ?? "Channel"
            case .group: return count.map { countLabel($0, "member") } ?? "Group"
            }
        }
        if let group = peer as? TelegramGroup {
            return countLabel(group.participantCount, "member")
        }
        return (peer as? TelegramUser)?.botInfo == nil ? nil : "bot"
    }

    // MARK: - JSON message model

    private func messageFields(id: Int32, timestamp: Int32, type: String) -> [String: Any] {
        ["id": Int(id), "type": type, "date": isoDate(timestamp), "date_unixtime": "\(timestamp)"]
    }

    private func buildMessageJson(_ message: Message, model: ExportMessageModel, page: InstantPage?) -> [String: Any] {
        var object = messageFields(id: model.id, timestamp: model.timestamp, type: "message")
        object["from"] = model.authorName
        object["from_id"] = model.authorId.map(chatExportPeerId)
        object["forwarded_from"] = model.forwardedFrom
        object["via_bot"] = model.viaBot
        object["signature"] = model.signature
        object["reply_to_message_id"] = model.replyToId.map { Int($0) }
        object["reply_to_peer_id"] = model.replyToPeerId.map(chatExportPeerId)
        if model.editedSuffix != nil {
            object["edited"] = true
        }
        if let page {
            object["text"] = ChatExportHtmlWriter.instantPageText(page)
        } else {
            object["text"] = message.text
            let entities = message.textEntitiesAttribute?.entities ?? []
            if !entities.isEmpty {
                object["text_entities"] = ChatExportHtmlWriter.textEntitiesJSON(text: message.text, entities: entities)
            }
        }
        if let reactions = message.reactionsAttribute?.reactions, !reactions.isEmpty {
            object["reactions"] = reactions.map { reaction -> [String: Any] in
                switch reaction.value {
                case let .builtin(emoji):
                    return ["type": "emoji", "emoji": emoji, "count": Int(reaction.count)]
                case let .custom(fileId):
                    return ["type": "custom_emoji", "document_id": fileId, "count": Int(reaction.count)]
                case .stars:
                    return ["type": "paid", "count": Int(reaction.count)]
                }
            }
        }
        for render in model.media {
            for (key, value) in Self.jsonMedia(render, prefix: jsonMediaPrefix) {
                object[key] = value
            }
        }
        return object
    }

    package static func jsonMedia(_ render: ExportMediaRender, prefix: String, missing: String = "(File not included. Change data exporting settings to download.)") -> [String: Any] {
        func prefixed(_ src: String?) -> String? {
            return src.map { prefix + $0 }
        }
        func path(_ src: String?) -> String {
            return prefixed(src) ?? missing
        }
        func visual(_ type: String, _ src: String?, thumb: String?, duration: String? = nil,
                    width: Int? = nil, height: Int? = nil, emoji: String? = nil) -> [String: Any] {
            var fields: [String: Any] = ["file": path(src), "media_type": type]
            if let thumb { fields["thumbnail"] = prefix + thumb }
            if let duration { fields["duration"] = duration }
            if let width { fields["width"] = width }
            if let height { fields["height"] = height }
            if let emoji { fields["sticker_emoji"] = emoji }
            return fields
        }
        switch render {
        case let .unavailable(media):
            return jsonMedia(media, prefix: prefix, missing: "(File unavailable, please try again later)")
        case let .photo(src, width, height):
            var fields: [String: Any] = ["photo": path(src)]
            if let width { fields["width"] = width }
            if let height { fields["height"] = height }
            return fields
        case let .video(thumb, src, duration, width, height):
            return visual("video_file", src, thumb: thumb, duration: duration, width: width, height: height)
        case let .gif(thumb, src):
            return visual("animation", src, thumb: thumb)
        case let .roundVideo(thumb, src, duration):
            return visual("video_message", src, thumb: thumb, duration: duration)
        case let .sticker(src, thumb, width, height, emoji):
            return visual("sticker", src, thumb: src == nil ? thumb : nil, width: width, height: height, emoji: emoji)
        case let .voice(src, status):
            return ["file": path(src), "media_type": "voice_message", "status": status]
        case let .audio(src, title, status):
            return ["file": path(src), "media_type": "audio_file", "title": title, "status": status]
        case let .file(src, thumb, title, status):
            var d: [String: Any] = ["file": path(src), "file_name": title, "status": status]
            if let t = prefixed(thumb) { d["thumbnail"] = t }
            return d
        case let .contact(firstName, lastName, phone):
            return ["contact_information": ["first_name": firstName, "last_name": lastName, "phone_number": phone]]
        case let .location(latitude, longitude, title, address):
            var loc: [String: Any] = [:]
            if latitude.isFinite { loc["latitude"] = latitude }
            if longitude.isFinite { loc["longitude"] = longitude }
            if !title.isEmpty { loc["title"] = title }
            if let address = address { loc["address"] = address }
            return ["location_information": loc]
        case let .poll(question, options, _, closed, _, results):
            var answers: [[String: Any]] = options.map { ["text": $0] }
            for (index, answer) in (results?.answers ?? []).enumerated() where answers.indices.contains(index) {
                answers[index]["voters"] = Int(answer.votes.count)
                answers[index]["chosen"] = answer.isChosen
            }
            var poll: [String: Any] = ["question": question, "closed": closed, "answers": answers]
            if let total = results?.total { poll["total_voters"] = Int(total.count) }
            return ["poll": poll]
        case let .checklist(title, items):
            return ChatExportHtmlWriter.checklistJSON(title: title, items: items)
        case let .webpage(siteName, title, text, url, photo, _):
            var web: [String: Any] = [:]
            if let siteName = siteName { web["site_name"] = siteName }
            if let title = title { web["title"] = title }
            if let text = text { web["description"] = text }
            if let url = url { web["url"] = url }
            if let photo = prefixed(photo) { web["photo"] = photo }
            return web.isEmpty ? [:] : ["webpage": web]
        case let .unsupported(title, status):
            return ChatExportHtmlWriter.unsupportedJSON(title: title, status: status)
        }
    }

    private func blockingFirst<T>(_ signal: Signal<T, NoError>, timeout: Double) -> T? {
        return exportBlockingFirst(signal, timeout: timeout, isCancelled: { self.isCancelled })
    }
}

public enum ExportFormat: Int32 {
    case html
    case json
    case both

    public var includesHtml: Bool {
        return self == .html || self == .both
    }
    public var includesJson: Bool {
        return self == .json || self == .both
    }
}
