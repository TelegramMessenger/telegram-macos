import ChatExport
import ChatHistoryModel
import ChatModeTypes
import Colors; import Foundation
import PlatformServices
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramEngineBackend
import TelegramTheme
import TelegramContext
import TelegramMedia
import HiddenChats
import TelegramUtils

func currentExportThemeColors() -> ExportThemeColors {
    func hex(_ color: PlatformColor) -> String {
        return String(format: "#%06x", color.argb & 0xffffff)
    }
    let p = theme.colors
    return ExportThemeColors(
        background: hex(p.background),
        text: hex(p.text),
        secondaryText: hex(p.grayText),
        accent: hex(p.accent),
        link: hex(p.link),
        surface: hex(p.grayBackground),
        border: hex(p.border)
    )
}

extension ChatExportContext {
    init(_ context: any AccountContextProtocol) {
        self.init(peerId: context.peerId, postbox: context.account.postbox, stagingRoot: exportStagingRoot, keepsCancelled: true, colors: currentExportThemeColors, title: { $0.displayTitle }, fileExtension: fileExt, serviceText: { message in
            let (text, entities, _) = serviceMessageText(message, context: context)
            return (text, entities)
        }, refresh: { peerId in
            context.engine.peers.fetchAndUpdateCachedPeerData(peerId: peerId)
        }, find: { peerId, timestamp in
            context.engine.messages.searchMessageIdByTimestamp(peerId: peerId, threadId: nil, timestamp: timestamp)
        }, history: { peerId, anchor, count in
            let holder = Atomic<ChatLocationContextHolder?>(value: nil)
            return chatHistoryViewForLocation(.Navigation(index: anchor, anchorIndex: anchor, count: count, side: .lower), context: context, chatLocation: .peer(peerId), fixedCombinedReadStates: nil, tag: nil, orderStatistics: [.combinedLocation], chatLocationContextHolder: holder, chatLocationInput: context.chatLocationInput(for: .peer(peerId), contextHolder: holder))
            |> mapToSignal { update -> Signal<MessageHistoryView, NoError> in
                guard case let .HistoryView(view, _, _, _) = update, !view.isLoading else { return .never() }
                return .single(view)
            }
        }, status: { message, file in
            chatMessageFileStatus(context: context, message: message, file: file)
        }, saved: { _ in })
    }
}

struct FullExportSections: OptionSet {
    let rawValue: Int32
    public static let personalInfo = FullExportSections(rawValue: 1 << 0)
    public static let contacts = FullExportSections(rawValue: 1 << 1)
    public static let sessions = FullExportSections(rawValue: 1 << 2)
    public static let personalChats = FullExportSections(rawValue: 1 << 3)
    public static let botChats = FullExportSections(rawValue: 1 << 4)
    public static let privateGroups = FullExportSections(rawValue: 1 << 5)
    public static let privateChannels = FullExportSections(rawValue: 1 << 6)
    public static let publicGroups = FullExportSections(rawValue: 1 << 7)
    public static let publicChannels = FullExportSections(rawValue: 1 << 8)
    public static let stories = FullExportSections(rawValue: 1 << 9)
    public static let otherData = FullExportSections(rawValue: 1 << 10)
    static let chats: FullExportSections = [.personalChats, .botChats, .privateGroups, .privateChannels, .publicGroups, .publicChannels]
}

struct FullExportSettings {
    var sections: FullExportSections
    var mediaTypes: ChatExportMediaTypes
    var sizeLimit: Int64
    public var path: String
    var format: ExportFormat
    var encrypted: Bool = true
}

enum TakeoutSessionResult {
    case ready(Int64)
    case delay(Int32)
    case failed
}

func requestTakeoutSession(context: any AccountContextProtocol, settings: FullExportSettings) -> Signal<TakeoutSessionResult, NoError> {
    let parts: [(FullExportSections, TakeoutSessionContents)] = [
        (.contacts, .contacts), ([.personalChats, .botChats], .messageUsers), (.privateGroups, .messageChats),
        ([.privateGroups, .publicGroups], .messageMegagroups), ([.privateChannels, .publicChannels], .messageChannels)
    ]
    var contents: TakeoutSessionContents = []
    for (sections, part) in parts where !settings.sections.isDisjoint(with: sections) { contents.insert(part) }
    var fileMaxSize: Int64?
    if !settings.mediaTypes.isEmpty {
        contents.insert(.files)
        fileMaxSize = min(settings.sizeLimit, 4000 * 1024 * 1024)
    }
    return initTakeoutSession(network: context.account.network, contents: contents, fileMaxSize: fileMaxSize)
    |> map(TakeoutSessionResult.ready)
    |> `catch` { error -> Signal<TakeoutSessionResult, NoError> in
        let description = error.errorDescription ?? "", prefix = "TAKEOUT_INIT_DELAY_"
        return .single(description.hasPrefix(prefix) ? .delay(max(1, Int32(description.dropFirst(prefix.count)) ?? 1)) : .failed)
    }
}

func exportAllChatsToHtml(context: any AccountContextProtocol, settings: FullExportSettings, password: String? = nil, chatsTimeout: Double = 60) -> Signal<ExportUpdate, NoError> {
    return deferred { () -> Signal<ExportUpdate, NoError> in
        let sessionsSignal: Signal<ActiveSessionsContextState, NoError>? = settings.sections.contains(.sessions) ? context.activeSessionsContext.state : nil
        let webSessionsSignal: Signal<WebSessionsContextState, NoError>? = settings.sections.contains(.sessions) ? context.webSessions.state : nil
        return exportUpdates(on: "org.telegram.fullExport", encrypted: settings.encrypted, password: password, stagingRoot: exportStagingRoot, destinationPath: settings.path, folderName: FullExportRun.folderName) { outputURL, cancelled, emit in
            FullExportRun(context: context, settings: settings, cancelled: cancelled, sessionsSignal: sessionsSignal, webSessionsSignal: webSessionsSignal, chatsTimeout: chatsTimeout, outputURL: outputURL, emit: emit).run()
        }
    }
}

private final class FullExportRun {
    private let context: any AccountContextProtocol
    private let settings: FullExportSettings
    private let cancelled: Atomic<Bool>
    private let sessionsSignal: Signal<ActiveSessionsContextState, NoError>?
    private let webSessionsSignal: Signal<WebSessionsContextState, NoError>?
    private let chatsTimeout: Double
    private let outputURL: URL?
    private let emit: (ExportUpdate) -> Void

    private var baseURL: URL!
    private var failures = ExportFailures()
    private let files = ExportFileSaver()

    private struct Contact {
        let peer: Peer, photoSrc: String?
        var category = "", rating = 0.0
        var name: String { peer.displayTitle }
        var phone: String? { (peer as? TelegramUser)?.phone }

        func entry(_ subtitle: String?, info: [String] = []) -> ExportListEntry {
            ExportListEntry(colorIndex: colorIndexFor(peer.id), initials: initialsFor(name), title: name, subtitle: subtitle, info: info, photoSrc: photoSrc)
        }
    }
    private struct OtherMediaItem {
        public let relativePath: String?
        public let emojis: [String]
        public let fileName: String
    }
    private struct ChatEntry {
        public let peer: Peer
        public let title: String
        public let typeLabel: String
        public let jsonType: String
    }

    private static let topAbout = "Machine-readable JSON export of your Telegram data."
    private static let contactsAbout = "If you allow access, contacts are continuously synced with Telegram."
    private static let sessionsAbout = "We may store this to display your connected devices in Settings > Privacy & Security > Show all sessions."
    private static let otherAbout = "Other types of data not mentioned above (beta)."
    private static let chatsAbout = "This is the list of all chats from this export."
    private static let frequentAbout = "People and bots you interact with most often."
    private static let webSessionsAbout = "Websites and bots you have logged into with Telegram."

    init(context: any AccountContextProtocol, settings: FullExportSettings, cancelled: Atomic<Bool>, sessionsSignal: Signal<ActiveSessionsContextState, NoError>?, webSessionsSignal: Signal<WebSessionsContextState, NoError>?, chatsTimeout: Double, outputURL: URL? = nil, emit: @escaping (ExportUpdate) -> Void) {
        self.context = context
        self.settings = settings
        self.cancelled = cancelled
        self.sessionsSignal = sessionsSignal
        self.webSessionsSignal = webSessionsSignal
        self.chatsTimeout = chatsTimeout
        self.outputURL = outputURL
        self.emit = emit
    }

    private var isCancelled: Bool {
        return cancelled.with { $0 }
    }

    // MARK: - Driver

    func run() {
        assert(!Queue.mainQueue().isCurrent())
        guard let chats = gatherChats() else {
            if !isCancelled { emit(.failed(ExportFailure(.chats))) }
            return
        }
        baseURL = outputURL ?? ChatExportName(Self.folderName(), isDirectory: true).availableURL(in: URL(fileURLWithPath: settings.path, isDirectory: true))

        let overview: ExportOverviewWriter? = settings.format.includesHtml ? ExportOverviewWriter(baseURL: baseURL, themeColors: currentExportThemeColors()) : nil
        let jsonWriter: ExportJsonWriter? = settings.format.includesJson ? ExportJsonWriter(baseURL: baseURL) : nil
        do {
            try overview?.writeAssets()
            try jsonWriter?.begin(about: FullExportRun.topAbout)
        } catch {
            emit(.failed(ExportFailure(.folder)))
            return
        }

        let chatCount = chats.count
        var menu: [ExportMenuItem] = []

        if !isCancelled, settings.sections.contains(.personalInfo) {
            emitStage(.personalInfo, chatCount: chatCount)
            if let info = gatherPersonalInfo() {
                let name = info.user?.displayTitle ?? "You"
                let colorIndex = colorIndexFor(context.account.peerId)
                let photoSrcs = downloadAllAccountPhotos(info.user)
                let details = [("Username", "@", info.user?.username), ("Phone number", "+", info.user?.phone), ("Bio", "", info.about)]
                let rows = [ExportInfoRow(label: "Name", value: name)] + details.compactMap { label, prefix, value in
                    value.flatMap { $0.isEmpty ? nil : ExportInfoRow(label: label, value: prefix + $0) }
                }
                overview?.writePersonalInfo(fileName: "personal_information.html", title: "Personal information", colorIndex: colorIndex, initials: initialsFor(name), photoSrcs: photoSrcs, rows: rows)
                if overview != nil {
                    menu.append(ExportMenuItem(title: "Personal information", counter: nil, href: "personal_information.html"))
                }
                let personal: [String: Any] = [
                    "user_id": chatExportPeerId(context.account.peerId),
                    "first_name": info.user?.firstName ?? "",
                    "last_name": info.user?.lastName ?? "",
                    "phone_number": (info.user?.phone).flatMap { $0.isEmpty ? nil : "+\($0)" } ?? "",
                    "username": info.user?.username ?? "",
                    "bio": info.about ?? ""
                ]
                jsonWriter?.writeSection("personal_information", object: personal)
                if !photoSrcs.isEmpty {
                    jsonWriter?.writeSection("profile_pictures", object: photoSrcs.map { ["photo": $0] })
                }
            }
        }

        func writeList<Item>(_ items: [Item], section: String, title: String, about: String,
                             omitEmptyPage: Bool = false, showAbout: Bool = false,
                             entry: (Item) -> ExportListEntry, record: (Item) -> [String: Any]) {
            if let overview, !omitEmptyPage || !items.isEmpty {
                let fileName = section + ".html"
                overview.writeListPage(fileName: fileName, title: title, about: showAbout ? about : nil, entries: items.map(entry))
                menu.append(ExportMenuItem(title: title, counter: String(items.count), href: fileName))
            }
            jsonWriter?.writeSection(section, object: ["about": about, "list": items.map(record)])
        }

        if !isCancelled, settings.sections.contains(.contacts) {
            emitStage(.contacts, chatCount: chatCount)
            writeList(gatherContacts(), section: "contacts", title: "Contacts", about: Self.contactsAbout) { contact in
                contact.entry(contact.phone.flatMap { $0.isEmpty ? nil : "+\($0)" })
            } record: { contact in
                ["first_name": contact.name, "last_name": "", "phone_number": contact.phone ?? ""]
            }
            writeList(gatherFrequentContacts(), section: "frequent_contacts", title: "Frequent contacts", about: Self.frequentAbout, omitEmptyPage: true) { contact in
                contact.entry(contact.category, info: contact.rating > 0 ? [String(format: "rating: %.2f", contact.rating)] : [])
            } record: { contact in
                ["name": contact.name, "category": contact.category, "rating": contact.rating]
            }
        }

        if !isCancelled, settings.sections.contains(.stories) {
            emitStage(.stories, chatCount: chatCount)
            let storyItems = gatherStoryItems()
            let peerReference = gatherPersonalInfo()?.user.flatMap(PeerReference.init)
            var records: [[String: Any]] = []
            var gridItems: [ExportStoryGridItem] = []
            for (index, item) in storyItems.enumerated() {
                if isCancelled {
                    break
                }
                emit(.progress(ExportProgress(stage: .stories, chatCount: chatCount, processed: index + 1, total: storyItems.count)))
                let media = item.media._asMedia()
                let isVideo = (media as? TelegramMediaFile)?.isVideo ?? false
                let paths = peerReference.map { downloadStoryMedia(item, index: index, peerReference: $0) }
                if overview != nil {
                    gridItems.append(ExportStoryGridItem(mediaSrc: paths?.mediaPath, thumbSrc: paths?.thumbPath ?? paths?.mediaPath,
                        isVideo: isVideo, caption: item.text, dateBadge: formatDate(item.timestamp, template: "yMMMd"), colorIndex: colorIndexForInt(Int64(item.id))))
                }
                if jsonWriter != nil {
                    let mediaType = switch media {
                    case is TelegramMediaImage: "photo"
                    case is TelegramMediaFile: isVideo ? "video" : "file"
                    default: ""
                    }
                    var record: [String: Any] = ["date": isoDate(item.timestamp), "date_unixtime": "\(item.timestamp)",
                                                 "text": item.text, "media_type": mediaType]
                    if let path = paths?.mediaPath {
                        record["media"] = path
                    }
                    records.append(record)
                }
            }
            if let overview {
                overview.writeStoriesGrid(fileName: "stories.html", title: "Story archive", about: nil, items: gridItems)
                menu.append(ExportMenuItem(title: "Story archive", counter: String(gridItems.count), href: "stories.html"))
            }
            jsonWriter?.writeSection("stories", object: records)
        }

        if !isCancelled, settings.sections.contains(.sessions), let sessionsSignal {
            emitStage(.sessions, chatCount: chatCount)
            func sessionInfo(_ device: [String], ip: String, location: String, active: Int32) -> [String] {
                let details = device.filter { !$0.isEmpty }.joined(separator: ", ")
                let address = [ip, location].filter { !$0.isEmpty }.joined(separator: " — ")
                var info: [String] = []
                if !details.isEmpty { info.append(details) }
                if !address.isEmpty { info.append(address) }
                info.append("Last active: \(formatDate(active))")
                return info
            }
            func sessionRecord(active: Int32, created: Int32, ip: String, region: String, platform: String) -> [String: Any] {
                ["last_active": isoDate(active),
                 "last_active_unixtime": "\(active)",
                 "last_ip": ip,
                 "last_region": region,
                 "platform": platform,
                 "created": isoDate(created),
                 "created_unixtime": "\(created)"]
            }
            let sessions = blockingFirst(sessionsSignal |> filter { !$0.isLoadingMore } |> take(1), timeout: 30.0)?.sessions ?? []
            writeList(sessions, section: "sessions", title: "Active sessions", about: Self.sessionsAbout) { session in
                let appTitle = [session.appName, session.appVersion].filter { !$0.isEmpty }.joined(separator: " ")
                let title = appTitle.isEmpty ? session.deviceModel : appTitle
                let info = sessionInfo([session.deviceModel, session.platform, session.systemVersion], ip: session.ip, location: session.country, active: session.activityDate)
                return ExportListEntry(colorIndex: colorIndexForInt(session.hash), initials: initialsFor(title), title: session.isCurrent ? "\(title) (current)" : title, subtitle: nil, info: info)
            } record: { session in
                var record = sessionRecord(active: session.activityDate, created: session.creationDate, ip: session.ip, region: session.region, platform: session.platform)
                record["last_country"] = session.country
                record["application_name"] = session.appName
                record["application_version"] = session.appVersion
                record["device_model"] = session.deviceModel
                record["system_version"] = session.systemVersion
                return record
            }
            if let webSessionsSignal {
                let webSessions = blockingFirst(webSessionsSignal |> filter { !$0.isLoadingMore } |> take(1), timeout: 30.0)?.sessions ?? []
                writeList(webSessions, section: "web_sessions", title: "Connected websites", about: Self.webSessionsAbout, omitEmptyPage: true, showAbout: true) { session in
                    let info = sessionInfo([session.browser, session.platform], ip: session.ip, location: session.region, active: session.dateActive)
                    return ExportListEntry(colorIndex: colorIndexForInt(session.hash), initials: initialsFor(session.domain.isEmpty ? "Web" : session.domain),
                                           title: session.domain.isEmpty ? "Website" : session.domain, subtitle: nil, info: info)
                } record: { session in
                    var record = sessionRecord(active: session.dateActive, created: session.dateCreated, ip: session.ip, region: session.region, platform: session.platform)
                    record["domain_name"] = session.domain
                    record["browser"] = session.browser
                    return record
                }
            }
        }

        if !isCancelled, settings.sections.contains(.otherData) {
            emitStage(.other, chatCount: chatCount)
            let other = gatherOtherData()
            if overview != nil {
                let entries = other.gifs.enumerated().map { i, gif in
                    ExportListEntry(colorIndex: i % 8, initials: "GIF", title: gif.fileName, subtitle: "Saved GIF", info: [], href: gif.relativePath)
                } + other.stickers.enumerated().map { i, sticker in
                    let emoji = sticker.emojis.joined(separator: " ")
                    return ExportListEntry(colorIndex: i % 8, initials: sticker.emojis.first ?? "S", title: emoji.isEmpty ? sticker.fileName : emoji, subtitle: "Favorite sticker", info: [], href: sticker.relativePath)
                }
                overview?.writeListPage(fileName: "other_data.html", title: "Miscellaneous data", about: FullExportRun.otherAbout, entries: entries)
                menu.append(ExportMenuItem(title: "Miscellaneous data", counter: "\(other.gifs.count + other.stickers.count)", href: "other_data.html"))
            }
            jsonWriter?.writeSection("other_data", object: [
                "saved_gifs": other.gifs.map { ["file_name": $0.fileName, "file": $0.relativePath].compactMapValues { $0 } },
                "favorite_stickers": other.stickers.map { ["emoji": $0.emojis as Any?, "file": $0.relativePath].compactMapValues { $0 } }
            ])
        }

        jsonWriter?.beginChats(about: FullExportRun.chatsAbout)
        let chatsDirectory = baseURL.appendingPathComponent("chats", isDirectory: true)
        var paneItems: [ExportChatPaneItem] = []
        for (index, chat) in chats.enumerated() {
            if isCancelled || files.error != nil || failures.fatal != nil { break }
            let isRestricted = blockingFirst(chatExportVerifiedRestriction(context: ChatExportContext(context), peerId: chat.peer.id), timeout: 30.0) ?? nil
            if isRestricted != false {
                if isRestricted == nil, !isCancelled {
                    failures.add(ExportFailure(.unverified), peerId: chat.peer.id.toInt64())
                }
                continue
            }
            let chatURL = ChatExportName(chat.title, prefix: String(format: "%04ld", index) + "_", isDirectory: true).createdFolder(in: chatsDirectory)
            let folder = chatURL.lastPathComponent
            let chatSettings = ChatExportSettings(mediaTypes: settings.mediaTypes, sizeLimit: settings.sizeLimit, path: settings.path)
            jsonWriter?.beginChat(name: chat.title, type: chat.jsonType, id: chatExportPeerId(chat.peer.id))
            let run = ChatExportRun(context: ChatExportContext(context), peerId: chat.peer.id, peerTitle: chat.title, settings: chatSettings, cancelled: cancelled, outputURL: chatURL, format: settings.format, jsonSink: jsonWriter != nil ? { [weak jsonWriter] object in jsonWriter?.appendMessage(object) } : nil, jsonMediaPrefix: "chats/\(folder)/", emit: { [weak self] update in
                self?.forwardChatProgress(update, chatIndex: index + 1, chatCount: chatCount, chat: chat)
            })
            let succeeded = run.run(isVerified: true)
            jsonWriter?.endChat()
            if isCancelled || jsonWriter?.writeError != nil { break }
            if !succeeded {
                continue
            }
            if overview != nil, let entryURL = run.resultEntryURL {
                let relative = "chats/\(folder)/\(entryURL.lastPathComponent)"
                let subtitle = "\(chat.typeLabel) · \(run.resultMessageCount) message\(run.resultMessageCount == 1 ? "" : "s")"
                let avatarRelative = "chats/\(folder)/photos/avatar.jpg"
                let photoSrc = FileManager.default.fileExists(atPath: baseURL.appendingPathComponent(avatarRelative).path) ? avatarRelative : nil
                paneItems.append(ExportChatPaneItem(colorIndex: colorIndexFor(chat.peer.id), initials: initialsFor(chat.title), title: chat.title, subtitle: subtitle, messagesHref: relative, photoSrc: photoSrc))
            }
        }

        if isCancelled {
            return
        }
        if overview != nil, !paneItems.isEmpty {
            overview?.writeChatsPane(fileName: "chats.html", title: "Chats", chats: paneItems)
            let position = menu.firstIndex { $0.href == "personal_information.html" }.map { $0 + 1 } ?? 0
            menu.insert(ExportMenuItem(title: "Chats", counter: "\(paneItems.count)", href: "chats.html"), at: position)
        }

        let account = overview != nil ? accountHeaderInfo() : nil
        overview?.writeIndex(fileName: "export_results.html", title: "Telegram Data Export", accountName: account?.name, accountAvatarSrc: account?.avatarSrc, accountColorIndex: account?.colorIndex ?? 0, accountInitials: account?.initials ?? "", menu: menu, chatsHeader: nil, chats: [])
        jsonWriter?.finish()

        if isCancelled {
            return
        }
        let indexURL = overview != nil ? baseURL.appendingPathComponent("export_results.html") : baseURL.appendingPathComponent("result.json")
        emit(failures.result(indexURL, writeError: overview?.writeError ?? jsonWriter?.writeError ?? files.error))
    }

    private func emitStage(_ stage: ExportProgress.Stage, chatCount: Int) {
        emit(.progress(ExportProgress(stage: stage, chatCount: chatCount, failedChats: failures.chats)))
    }

    private func forwardChatProgress(_ update: ExportUpdate, chatIndex: Int, chatCount: Int, chat: ChatEntry) {
        switch update {
        case let .progress(progress):
            emit(.progress(ExportProgress(stage: .chats, chatIndex: chatIndex, chatCount: chatCount, peerId: chat.peer.id.toInt64(), processed: progress.processed, total: progress.total, media: progress.media, failedChats: failures.chats)))
        case let .failed(reason):
            if isCancelled { return }
            failures.add(reason, peerId: chat.peer.id.toInt64())
            emit(.progress(ExportProgress(stage: .chats, chatIndex: chatIndex, chatCount: chatCount, failedChats: failures.chats)))
        case .completed, .encrypting:
            break
        }
    }

    // MARK: - Account data

    private func gatherPersonalInfo() -> (user: TelegramUser?, about: String?)? {
        let peerId = context.account.peerId
        let signal = context.account.postbox.transaction { transaction -> (user: TelegramUser?, about: String?) in
            let user = transaction.getPeer(peerId) as? TelegramUser
            let about = (transaction.getPeerCachedData(peerId: peerId) as? CachedUserData)?.about
            return (user, about)
        }
        return blockingFirst(signal, timeout: 30.0)
    }

    private func accountHeaderInfo() -> (name: String, avatarSrc: String?, colorIndex: Int, initials: String) {
        let user = gatherPersonalInfo()?.user
        let name = user?.displayTitle ?? "You"
        let photo = "profile_pictures/photo.jpg"
        let avatarSrc = FileManager.default.fileExists(atPath: baseURL.appendingPathComponent(photo).path) ? photo : downloadAllAccountPhotos(user).first
        return (name, avatarSrc, colorIndexFor(context.peerId), initialsFor(name))
    }

    private func downloadAllAccountPhotos(_ user: TelegramUser?) -> [String] {
        guard let user = user, let peerReference = PeerReference(user) else {
            return []
        }
        var images: [TelegramMediaImage] = (blockingFirst(context.engine.peers.requestPeerPhotos(peerId: user.id) |> `catch` { _ in .single([]) }, timeout: 60.0) ?? []).map { $0.image }
        if images.isEmpty, !user.profileImageRepresentations.isEmpty {
            images = [TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: user.profileImageRepresentations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])]
        }
        var result: [String] = []
        for (index, image) in images.enumerated() {
            if isCancelled {
                break
            }
            guard let resource = largestImageRepresentation(image.representations)?.resource,
                  let data = download(resource, .avatar(peer: peerReference, resource: resource), for: .peer(user.id), as: .image, timeout: 30.0),
                  let path = files.save(data, as: index == 0 ? "photo.jpg" : "photo_\(index).jpg", in: "profile_pictures", of: baseURL) else {
                continue
            }
            result.append(path)
        }
        return result
    }

    private func gatherContacts() -> [Contact] {
        let signal = context.engine.data.get(TelegramEngine.EngineData.Item.Contacts.List(includePresences: false))
        let peers = blockingFirst(signal, timeout: 60.0)?.peers.map { $0._asPeer() } ?? []
        var contacts: [Contact] = []
        for peer in peers where !isCancelled { contacts.append(Contact(peer: peer, photoSrc: copyCachedAvatar(peer, prefix: "contact"))) }
        return contacts.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    private func copyCachedAvatar(_ peer: Peer, prefix: String) -> String? {
        guard let representation = largestImageRepresentation(peer.profileImageRepresentations),
              let data = blockingFirst(context.account.postbox.mediaBox.resourceData(representation.resource) |> take(1), timeout: 3.0), data.complete else {
            return nil
        }
        return files.save(data, as: "\(prefix)_\(UInt64(bitPattern: peer.id.toInt64())).jpg", in: "avatars", of: baseURL)
    }

    // MARK: - Chat enumeration

    /// Nil when the export was cancelled or the rest of the list didn't come.
    private func gatherChats() -> [ChatEntry]? {
        guard !settings.sections.isDisjoint(with: .chats) else { return [] }
        let answers = Atomic<Float>(value: 0)
        let whole = context.engine.loadAllChats() |> filter { chats in
            _ = answers.modify { $0 + 1 }
            return chats != nil
        }
        guard let chats = exportBlockingFirst(whole, timeout: chatsTimeout, isCancelled: { isCancelled }, progress: { answers.with { $0 } }) ?? nil else { return nil }
        let visibility = HiddenChatsContext.context(for: context.account).current
        return chats.filter { visibility.isVisible($0.id) }.compactMap { chat in
            let peer = chat._asPeer()
            guard let kind = categorize(peer), settings.sections.contains(kind.section) else { return nil }
            return ChatEntry(peer: peer, title: peer.chatTitle(for: context.peerId), typeLabel: kind.label, jsonType: kind.jsonType)
        }
    }

    private func categorize(_ peer: Peer) -> (section: FullExportSections, label: String, jsonType: String)? {
        if peer is TelegramSecretChat {
            return nil
        }
        if let user = peer as? TelegramUser {
            if user.id == context.account.peerId {
                return (.personalChats, "Saved Messages", "saved_messages")
            }
            if user.botInfo != nil {
                return (.botChats, "Bot chat", "bot_chat")
            }
            return (.personalChats, "Personal chat", "personal_chat")
        }
        if peer is TelegramGroup {
            return (.privateGroups, "Private group", "private_group")
        }
        if let channel = peer as? TelegramChannel {
            let isPublic = !(channel.addressName ?? "").isEmpty
            switch channel.info {
            case .broadcast:
                return isPublic ? (.publicChannels, "Public channel", "public_channel") : (.privateChannels, "Private channel", "private_channel")
            case .group:
                return isPublic ? (.publicGroups, "Public group", "public_supergroup") : (.privateGroups, "Private group", "private_supergroup")
            }
        }
        return nil
    }

    private func gatherStoryItems() -> [EngineStoryItem] {
        let account = context.account
        let peerId = account.peerId
        let signal = Signal<[EngineStoryItem], NoError> { subscriber in
            let listContext = PeerStoryListContext(account: account, peerId: peerId, isArchived: true, folderId: nil)
            let stateDisposable = (listContext.state |> deliverOnMainQueue).start(next: { state in
                if state.isLoading {
                    return
                }
                if state.loadMoreToken == nil {
                    subscriber.putNext(state.items.map { $0.storyItem })
                    subscriber.putCompletion()
                } else {
                    listContext.loadMore(completion: nil)
                }
            })
            return ActionDisposable {
                stateDisposable.dispose()
                withExtendedLifetime(listContext) {}
            }
        }
        return blockingFirst(signal, timeout: 180.0) ?? []
    }

    private func downloadStoryMedia(_ item: EngineStoryItem, index: Int, peerReference: PeerReference) -> (mediaPath: String?, thumbPath: String?) {
        let media = item.media._asMedia()

        func fetchCopy(resource: MediaResource, contentType: MediaResourceUserContentType, fileName: String) -> String? {
            if isCancelled {
                return nil
            }
            return download(resource, .media(media: .story(peer: peerReference, id: item.id, media: media), resource: resource), for: .peer(context.account.peerId), as: contentType, timeout: 120.0)
                .flatMap { files.save($0, as: fileName, in: "stories", of: baseURL) }
        }

        if let image = media as? TelegramMediaImage {
            guard let representation = largestImageRepresentation(image.representations) else {
                return (nil, nil)
            }
            let path = fetchCopy(resource: representation.resource, contentType: .story, fileName: "photo_\(index).jpg")
            return (path, path)
        } else if let file = media as? TelegramMediaFile, file.isVideo {
            let thumbPath = largestImageRepresentation(file.previewRepresentations).flatMap { fetchCopy(resource: $0.resource, contentType: .story, fileName: "thumb_\(index).jpg") }
            let mediaPath = (file.size ?? 0) <= settings.sizeLimit ? fetchCopy(resource: file.resource, contentType: .story, fileName: "video_\(index).mp4") : nil
            return (mediaPath, thumbPath)
        }
        return (nil, nil)
    }

    private func gatherOtherData() -> (gifs: [OtherMediaItem], stickers: [OtherMediaItem]) {
        func gather(_ collection: Int32, _ kind: String, as contentType: MediaResourceUserContentType, _ defaultExtension: String,
                    _ parse: @escaping (OrderedItemListEntry) -> (TelegramMediaFile, [String])?) -> [OtherMediaItem] {
            let found = blockingFirst(context.account.postbox.transaction { $0.getOrderedListItems(collectionId: collection).compactMap(parse) }, timeout: 30.0) ?? []
            var items: [OtherMediaItem] = []
            for (index, (file, emojis)) in found.enumerated() where !isCancelled {
                let folder = "other_data/\(kind)s"
                let baseName = file.fileName.flatMap { $0.isEmpty ? nil : $0 } ?? "media_\(index).\(defaultExtension)"
                let saved = download(file.resource, .standalone(resource: file.resource), for: .other, as: contentType, timeout: 60.0)
                    .flatMap { files.save($0, as: ChatExportName(baseName, prefix: "\(index)_"), in: folder, of: baseURL) }
                items.append(OtherMediaItem(relativePath: saved.map { "\(folder)/\($0.lastPathComponent)" }, emojis: emojis, fileName: file.fileName ?? "\(kind)_\(index).\(defaultExtension)"))
            }
            return items
        }
        let gifs = gather(Namespaces.OrderedItemList.CloudRecentGifs, "gif", as: .file, "mp4") { entry in
            entry.contents.get(RecentMediaItem.self).map { ($0.media._parse(), []) }
        }
        return (gifs, gather(Namespaces.OrderedItemList.CloudSavedStickers, "sticker", as: .sticker, "webp") { entry in
            entry.contents.get(SavedStickerItem.self).map { ($0.file._parse(), $0.stringRepresentations) }
        })
    }

    private func gatherFrequentContacts() -> [Contact] {
        let botsSignal = context.account.postbox.transaction { transaction -> [(Peer, String, Double)] in
            transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudRecentInlineBots).compactMap { entry in
                let peerId = RecentPeerItemId(entry.id).peerId
                guard let peer = transaction.getPeer(peerId), let contents = entry.contents.get(RecentPeerItem.self) else {
                    return nil
                }
                return (peer, "inline_bots", contents.rating)
            }
        }
        var raw = blockingFirst(botsSignal, timeout: 30.0) ?? []
        if let recent = blockingFirst(context.engine.peers.recentPeers() |> take(1), timeout: 30.0), case let .peers(peers) = recent {
            raw += peers.map { ($0, "people", 0) }
        }
        return raw.map { Contact(peer: $0, photoSrc: copyCachedAvatar($0, prefix: "frequent"), category: $1, rating: $2) }
    }

    // MARK: - Helpers

    static func folderName() -> String {
        return "Telegram_Export_" + isoDate(Int32(Date().timeIntervalSince1970)).prefix(10)
    }

    private func download(_ resource: MediaResource, _ reference: MediaResourceReference, for location: MediaResourceUserLocation, as type: MediaResourceUserContentType, timeout: Double) -> MediaResourceData? {
        return downloadedForExport(resource, reference, in: context.account.postbox.mediaBox, for: location, as: type, timeout: timeout, isCancelled: { isCancelled })
    }

    private func formatDate(_ timestamp: Int32, template: String = "yMMMdjmm") -> String {
        let formatter = DateFormatter()
        formatter.locale = exportLocale
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    }

    private func blockingFirst<T>(_ signal: Signal<T, NoError>, timeout: Double) -> T? {
        return exportBlockingFirst(signal, timeout: timeout, isCancelled: { self.isCancelled })
    }
}
