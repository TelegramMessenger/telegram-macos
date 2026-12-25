import ChatExport
import Colors; import Foundation
import PlatformServices
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import FeatureNavigation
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
            AppActions.perform(.chatExportServiceMessageText, context, message) ?? ("", [])
        }, refresh: { peerId in
            context.engine.peers.fetchAndUpdateCachedPeerData(peerId: peerId)
        }, find: { peerId, timestamp in
            context.engine.messages.searchMessageIdByTimestamp(peerId: peerId, threadId: nil, timestamp: timestamp)
        }, history: { peerId, anchor, count in
            let holder = Atomic<ChatLocationContextHolder?>(value: nil)
            return AppActions.perform(.chatExportLoadHistoryPage, context, (peerId, anchor, count, holder, context.chatLocationInput(for: .peer(peerId), contextHolder: holder))) ?? .never()
        }, status: { message, file in
            AppActions.perform(.chatExportFileStatus, context, (message, file)) ?? .never()
        }, saved: { _ in })
    }
}

public struct FullExportSections: OptionSet {
    public let rawValue: Int32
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
    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }
}

struct FullExportSettings {
    var sections: FullExportSections
    var mediaTypes: ChatExportMediaTypes
    var sizeLimit: Int64
    public var path: String
    var format: ExportFormat
    var encrypted: Bool
    init(sections: FullExportSections, mediaTypes: ChatExportMediaTypes, sizeLimit: Int64, path: String, format: ExportFormat, encrypted: Bool = true) {
        self.sections = sections
        self.mediaTypes = mediaTypes
        self.sizeLimit = sizeLimit
        self.path = path
        self.format = format
        self.encrypted = encrypted
    }
}

enum TakeoutSessionResult {
    case ready(Int64)
    case delay(Int32)
    case failed(String)
}

func requestTakeoutSession(context: any AccountContextProtocol, settings: FullExportSettings) -> Signal<TakeoutSessionResult, NoError> {
    var contents: TakeoutSessionContents = []
    if settings.sections.contains(.contacts) {
        contents.insert(.contacts)
    }
    if settings.sections.contains(.personalChats) || settings.sections.contains(.botChats) {
        contents.insert(.messageUsers)
    }
    if settings.sections.contains(.privateGroups) {
        contents.insert(.messageChats)
    }
    if settings.sections.contains(.privateGroups) || settings.sections.contains(.publicGroups) {
        contents.insert(.messageMegagroups)
    }
    if settings.sections.contains(.privateChannels) || settings.sections.contains(.publicChannels) {
        contents.insert(.messageChannels)
    }
    var fileMaxSize: Int64?
    if !settings.mediaTypes.isEmpty {
        contents.insert(.files)
        fileMaxSize = min(settings.sizeLimit, 4000 * 1024 * 1024)
    }
    return initTakeoutSession(network: context.account.network, contents: contents, fileMaxSize: fileMaxSize)
    |> map { id -> TakeoutSessionResult in
        return .ready(id)
    }
    |> `catch` { error -> Signal<TakeoutSessionResult, NoError> in
        let description = error.errorDescription ?? ""
        let prefix = "TAKEOUT_INIT_DELAY_"
        if description.hasPrefix(prefix) {
            let seconds = Int32(String(description.dropFirst(prefix.count))) ?? 1
            return .single(.delay(max(1, seconds)))
        }
        return .single(.failed(description))
    }
}

func finishTakeoutSession(context: any AccountContextProtocol, success: Bool) {
    _ = finishTakeoutSession(network: context.account.network, success: success).start()
}

func exportAllChatsToHtml(context: any AccountContextProtocol, settings: FullExportSettings, password: String? = nil) -> Signal<ExportUpdate, NoError> {
    return Signal { subscriber in
        let queue = Queue(name: "org.telegram.fullExport")
        let cancelled = Atomic<Bool>(value: false)
        let sessionsSignal: Signal<ActiveSessionsContextState, NoError>? = settings.sections.contains(.sessions) ? context.activeSessionsContext.state : nil
        let webSessionsSignal: Signal<WebSessionsContextState, NoError>? = settings.sections.contains(.sessions) ? context.webSessions.state : nil
        queue.async {
            if settings.encrypted {
                guard let password = password, !password.isEmpty else {
                    subscriber.putNext(.failed(ExportFailure(.password)))
                    subscriber.putCompletion()
                    return
                }
                var failedChats: [ExportFailedChat] = []
                let result = runEncryptedExport(stagingRoot: exportStagingRoot, destinationPath: settings.path, folderName: FullExportRun.folderName(), password: password, cancelled: cancelled, produce: { folder in
                    var completed = false
                    let run = FullExportRun(context: context, settings: settings, cancelled: cancelled, sessionsSignal: sessionsSignal, webSessionsSignal: webSessionsSignal, outputURL: folder, emit: { update in
                        if case let .completed(_, failures, _) = update {
                            failedChats = failures
                            completed = true
                            return
                        }
                        subscriber.putNext(update)
                    })
                    run.run()
                    return completed
                }, progress: { fraction in
                    subscriber.putNext(.encrypting(fraction))
                })
                switch result {
                case let .exported(url):
                    subscriber.putNext(.completed(url, failedChats: failedChats, encrypted: true))
                case let .failed(reason):
                    if !cancelled.with({ $0 }) {
                        subscriber.putNext(.failed(reason))
                    }
                case .cancelled, .exportFailed:
                    break
                }
            } else {
                let run = FullExportRun(context: context, settings: settings, cancelled: cancelled, sessionsSignal: sessionsSignal, webSessionsSignal: webSessionsSignal, emit: { update in
                    subscriber.putNext(update)
                })
                run.run()
            }
            subscriber.putCompletion()
        }
        return ActionDisposable {
            let _ = cancelled.swap(true)
        }
    }
}

private final class FullExportRun {
    private let context: any AccountContextProtocol
    private let settings: FullExportSettings
    private let cancelled: Atomic<Bool>
    private let sessionsSignal: Signal<ActiveSessionsContextState, NoError>?
    private let webSessionsSignal: Signal<WebSessionsContextState, NoError>?
    private let outputURL: URL?
    private let emit: (ExportUpdate) -> Void

    private var baseURL: URL!
    private var failedChats: [ExportFailedChat] = []

    private struct PersonalInfo {
        public let user: TelegramUser?
        public let about: String?
    }
    private struct ContactEntry {
        public let name: String
        public let phone: String?
        public let colorIndex: Int
        public let initials: String
        public let photoSrc: String?
    }
    private struct FrequentContact {
        public let name: String
        public let category: String
        public let rating: Double
        public let colorIndex: Int
        public let initials: String
        public let photoSrc: String?
    }
    private struct OtherMediaItem {
        public let relativePath: String?
        public let emojis: [String]
        public let fileName: String
    }
    private struct ChatEntry {
        public let peerId: PeerId
        public let peer: Peer
        public let title: String
        public let typeLabel: String
        public let jsonType: String
        public let bareId: Int64
        public let colorIndex: Int
        public let initials: String
    }
    private struct StoryMeta {
        public let timestamp: Int32
        public let text: String
        public let mediaType: String
        public let mediaPath: String?
    }

    private static let topAbout = "Machine-readable JSON export of your Telegram data."
    private static let contactsAbout = "If you allow access, contacts are continuously synced with Telegram."
    private static let sessionsAbout = "We may store this to display your connected devices in Settings > Privacy & Security > Show all sessions."
    private static let otherAbout = "Other types of data not mentioned above (beta)."
    private static let chatsAbout = "This is the list of all chats from this export."
    private static let frequentAbout = "People and bots you interact with most often."
    private static let webSessionsAbout = "Websites and bots you have logged into with Telegram."

    init(context: any AccountContextProtocol, settings: FullExportSettings, cancelled: Atomic<Bool>, sessionsSignal: Signal<ActiveSessionsContextState, NoError>?, webSessionsSignal: Signal<WebSessionsContextState, NoError>?, outputURL: URL? = nil, emit: @escaping (ExportUpdate) -> Void) {
        self.context = context
        self.settings = settings
        self.cancelled = cancelled
        self.sessionsSignal = sessionsSignal
        self.webSessionsSignal = webSessionsSignal
        self.outputURL = outputURL
        self.emit = emit
    }

    private var isCancelled: Bool {
        return cancelled.with { $0 }
    }

    // MARK: - Driver

    func run() {
        assert(!Queue.mainQueue().isCurrent())
        let baseURL = outputURL ?? destinationURL()
        self.baseURL = baseURL

        let overview: ExportOverviewWriter? = settings.format.includesHtml ? ExportOverviewWriter(baseURL: baseURL, themeColors: currentExportThemeColors()) : nil
        let jsonWriter: ExportJsonWriter? = settings.format.includesJson ? ExportJsonWriter(baseURL: baseURL) : nil
        do {
            try overview?.writeAssets()
            try jsonWriter?.begin(about: FullExportRun.topAbout)
        } catch {
            emit(.failed(ExportFailure(.folder)))
            return
        }

        let chats = gatherChats()
        let chatCount = chats.count
        var menu: [ExportMenuItem] = []

        if !isCancelled, settings.sections.contains(.personalInfo) {
            emitStage(.personalInfo, chatCount: chatCount)
            if let info = gatherPersonalInfo() {
                let name = info.user?.displayTitle ?? "You"
                let colorIndex = colorIndexFor(context.account.peerId)
                let photoSrcs = downloadAllAccountPhotos(info.user)
                var rows: [ExportInfoRow] = []
                rows.append(ExportInfoRow(label: "Name", value: name))
                if let username = info.user?.username, !username.isEmpty {
                    rows.append(ExportInfoRow(label: "Username", value: "@\(username)"))
                }
                if let phone = info.user?.phone, !phone.isEmpty {
                    rows.append(ExportInfoRow(label: "Phone number", value: "+\(phone)"))
                }
                if let about = info.about, !about.isEmpty {
                    rows.append(ExportInfoRow(label: "Bio", value: about))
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

        if !isCancelled, settings.sections.contains(.contacts) {
            emitStage(.contacts, chatCount: chatCount)
            let contacts = gatherContacts()
            if overview != nil {
                let entries = contacts.map { contact in
                    ExportListEntry(colorIndex: contact.colorIndex, initials: contact.initials, title: contact.name, subtitle: contact.phone.flatMap { $0.isEmpty ? nil : "+\($0)" }, info: [], href: nil, photoSrc: contact.photoSrc)
                }
                overview?.writeListPage(fileName: "contacts.html", title: "Contacts", about: nil, entries: entries)
                menu.append(ExportMenuItem(title: "Contacts", counter: "\(contacts.count)", href: "contacts.html"))
            }
            jsonWriter?.writeSection("contacts", object: [
                "about": FullExportRun.contactsAbout,
                "list": contacts.map { contact -> [String: Any] in
                    return ["first_name": contact.name, "last_name": "", "phone_number": contact.phone ?? ""]
                }
            ])

            let frequent = gatherFrequentContacts()
            if overview != nil, !frequent.isEmpty {
                let entries = frequent.map { fc in
                    ExportListEntry(colorIndex: fc.colorIndex, initials: fc.initials, title: fc.name, subtitle: fc.category, info: fc.rating > 0 ? [String(format: "rating: %.2f", fc.rating)] : [], href: nil, photoSrc: fc.photoSrc)
                }
                overview?.writeListPage(fileName: "frequent_contacts.html", title: "Frequent contacts", about: nil, entries: entries)
                menu.append(ExportMenuItem(title: "Frequent contacts", counter: "\(frequent.count)", href: "frequent_contacts.html"))
            }
            jsonWriter?.writeSection("frequent_contacts", object: [
                "about": FullExportRun.frequentAbout,
                "list": frequent.map { fc -> [String: Any] in
                    return ["name": fc.name, "category": fc.category, "rating": fc.rating]
                }
            ])
        }

        if !isCancelled, settings.sections.contains(.stories) {
            emitStage(.stories, chatCount: chatCount)
            let storyItems = gatherStoryItems()
            let peerReference = accountPeerReference()
            var metas: [StoryMeta] = []
            var gridItems: [ExportStoryGridItem] = []
            for (index, item) in storyItems.enumerated() {
                if isCancelled {
                    break
                }
                emit(.progress(ExportProgress(stage: .stories, chatCount: chatCount, processed: index + 1, total: storyItems.count)))
                let media = item.media._asMedia()
                let isVideo = (media as? TelegramMediaFile)?.isVideo ?? false
                let mediaType: String
                if media is TelegramMediaImage {
                    mediaType = "photo"
                } else if isVideo {
                    mediaType = "video"
                } else if media is TelegramMediaFile {
                    mediaType = "file"
                } else {
                    mediaType = ""
                }
                var mediaPath: String?
                var thumbPath: String?
                if let peerReference = peerReference {
                    let paths = downloadStoryMedia(item, index: index, peerReference: peerReference)
                    mediaPath = paths.mediaPath
                    thumbPath = paths.thumbPath
                }
                metas.append(StoryMeta(timestamp: item.timestamp, text: item.text, mediaType: mediaType, mediaPath: mediaPath))
                gridItems.append(ExportStoryGridItem(mediaSrc: mediaPath, thumbSrc: thumbPath ?? mediaPath, isVideo: isVideo, caption: item.text, dateBadge: storyDateBadge(item.timestamp), colorIndex: colorIndexForInt(Int64(item.id))))
            }
            if overview != nil {
                overview?.writeStoriesGrid(fileName: "stories.html", title: "Story archive", about: nil, items: gridItems)
                menu.append(ExportMenuItem(title: "Story archive", counter: "\(metas.count)", href: "stories.html"))
            }
            jsonWriter?.writeSection("stories", object: metas.map { story -> [String: Any] in
                var object: [String: Any] = ["date": isoDate(story.timestamp), "date_unixtime": "\(story.timestamp)", "text": story.text, "media_type": story.mediaType]
                if let path = story.mediaPath {
                    object["media"] = path
                }
                return object
            })
        }

        if !isCancelled, settings.sections.contains(.sessions), let sessionsSignal = sessionsSignal {
            emitStage(.sessions, chatCount: chatCount)
            let sessions = gatherSessions(sessionsSignal)
            if overview != nil {
                let entries = sessions.map { session -> ExportListEntry in
                    let appTitle = [session.appName, session.appVersion].filter { !$0.isEmpty }.joined(separator: " ")
                    let title = appTitle.isEmpty ? session.deviceModel : appTitle
                    var info: [String] = []
                    let device = [session.deviceModel, session.platform, session.systemVersion].filter { !$0.isEmpty }.joined(separator: ", ")
                    if !device.isEmpty { info.append(device) }
                    let location = [session.ip, session.country].filter { !$0.isEmpty }.joined(separator: " — ")
                    if !location.isEmpty { info.append(location) }
                    info.append("Last active: \(formatDate(session.activityDate))")
                    return ExportListEntry(colorIndex: colorIndexForInt(session.hash), initials: initialsFor(title), title: session.isCurrent ? "\(title) (current)" : title, subtitle: nil, info: info, href: nil)
                }
                overview?.writeListPage(fileName: "sessions.html", title: "Active sessions", about: nil, entries: entries)
                menu.append(ExportMenuItem(title: "Active sessions", counter: "\(sessions.count)", href: "sessions.html"))
            }
            jsonWriter?.writeSection("sessions", object: [
                "about": FullExportRun.sessionsAbout,
                "list": sessions.map { session -> [String: Any] in
                    return [
                        "last_active": isoDate(session.activityDate),
                        "last_active_unixtime": "\(session.activityDate)",
                        "last_ip": session.ip,
                        "last_country": session.country,
                        "last_region": session.region,
                        "application_name": session.appName,
                        "application_version": session.appVersion,
                        "device_model": session.deviceModel,
                        "platform": session.platform,
                        "system_version": session.systemVersion,
                        "created": isoDate(session.creationDate),
                        "created_unixtime": "\(session.creationDate)"
                    ]
                }
            ])

            if let webSessionsSignal = webSessionsSignal {
                let webSessions = gatherWebSessions(webSessionsSignal)
                if overview != nil, !webSessions.isEmpty {
                    let entries = webSessions.map { session -> ExportListEntry in
                        var info: [String] = []
                        let where_ = [session.browser, session.platform].filter { !$0.isEmpty }.joined(separator: ", ")
                        if !where_.isEmpty { info.append(where_) }
                        let location = [session.ip, session.region].filter { !$0.isEmpty }.joined(separator: " — ")
                        if !location.isEmpty { info.append(location) }
                        info.append("Last active: \(formatDate(session.dateActive))")
                        return ExportListEntry(colorIndex: colorIndexForInt(session.hash), initials: initialsFor(session.domain.isEmpty ? "Web" : session.domain), title: session.domain.isEmpty ? "Website" : session.domain, subtitle: nil, info: info, href: nil)
                    }
                    overview?.writeListPage(fileName: "web_sessions.html", title: "Connected websites", about: FullExportRun.webSessionsAbout, entries: entries)
                    menu.append(ExportMenuItem(title: "Connected websites", counter: "\(webSessions.count)", href: "web_sessions.html"))
                }
                jsonWriter?.writeSection("web_sessions", object: [
                    "about": FullExportRun.webSessionsAbout,
                    "list": webSessions.map { session -> [String: Any] in
                        return [
                            "last_active": isoDate(session.dateActive),
                            "last_active_unixtime": "\(session.dateActive)",
                            "last_ip": session.ip,
                            "last_region": session.region,
                            "domain_name": session.domain,
                            "browser": session.browser,
                            "platform": session.platform,
                            "created": isoDate(session.dateCreated),
                            "created_unixtime": "\(session.dateCreated)"
                        ]
                    }
                ])
            }
        }

        if !isCancelled, settings.sections.contains(.otherData) {
            emitStage(.other, chatCount: chatCount)
            let other = gatherOtherData()
            if overview != nil {
                var entries: [ExportListEntry] = []
                for (i, gif) in other.gifs.enumerated() {
                    entries.append(ExportListEntry(colorIndex: i % 8, initials: "GIF", title: gif.fileName, subtitle: "Saved GIF", info: [], href: gif.relativePath))
                }
                for (i, sticker) in other.stickers.enumerated() {
                    let emoji = sticker.emojis.joined(separator: " ")
                    entries.append(ExportListEntry(colorIndex: i % 8, initials: sticker.emojis.first ?? "S", title: emoji.isEmpty ? sticker.fileName : emoji, subtitle: "Favorite sticker", info: [], href: sticker.relativePath))
                }
                overview?.writeListPage(fileName: "other_data.html", title: "Miscellaneous data", about: FullExportRun.otherAbout, entries: entries)
                menu.append(ExportMenuItem(title: "Miscellaneous data", counter: "\(other.gifs.count + other.stickers.count)", href: "other_data.html"))
            }
            jsonWriter?.writeSection("other_data", object: [
                "saved_gifs": other.gifs.map { item -> [String: Any] in
                    var d: [String: Any] = ["file_name": item.fileName]
                    if let path = item.relativePath { d["file"] = path }
                    return d
                },
                "favorite_stickers": other.stickers.map { item -> [String: Any] in
                    var d: [String: Any] = ["emoji": item.emojis]
                    if let path = item.relativePath { d["file"] = path }
                    return d
                }
            ])
        }

        jsonWriter?.beginChats(about: FullExportRun.chatsAbout)
        let chatsDirectory = baseURL.appendingPathComponent("chats", isDirectory: true)
        let chatsLengthUnit = ChatExportName.LengthUnit.forVolume(containing: chatsDirectory)
        var paneItems: [ExportChatPaneItem] = []
        for (index, chat) in chats.enumerated() {
            if isCancelled { break }
            let isRestricted = blockingFirst(chatExportVerifiedRestriction(context: ChatExportContext(context), peerId: chat.peerId), timeout: 30.0) ?? nil
            if isRestricted != false {
                if isRestricted == nil, !isCancelled {
                    failedChats.append(ExportFailedChat(peerId: chat.peer.id.toInt64(), reason: ExportFailure(.unverified)))
                }
                continue
            }
            let folder = ChatExportName(chat.title, prefix: String(format: "%04ld", index) + "_", isDirectory: true).component(lengthUnit: chatsLengthUnit)
            let chatURL = chatsDirectory.appendingPathComponent(folder, isDirectory: true)
            let chatSettings = ChatExportSettings(mediaTypes: settings.mediaTypes, sizeLimit: settings.sizeLimit, path: settings.path)
            jsonWriter?.beginChat(name: chat.title, type: chat.jsonType, id: chat.bareId)
            let run = ChatExportRun(context: ChatExportContext(context), peerId: chat.peerId, peerTitle: chat.title, settings: chatSettings, cancelled: cancelled, outputURL: chatURL, format: settings.format, jsonSink: jsonWriter != nil ? { [weak jsonWriter] object in jsonWriter?.appendMessage(object) } : nil, jsonMediaPrefix: "chats/\(folder)/", emit: { [weak self] update in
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
                paneItems.append(ExportChatPaneItem(colorIndex: chat.colorIndex, initials: chat.initials, title: chat.title, subtitle: subtitle, messagesHref: relative, photoSrc: photoSrc))
            }
        }

        if isCancelled {
            return
        }
        if overview != nil, !paneItems.isEmpty {
            overview?.writeChatsPane(fileName: "chats.html", title: "Chats", chats: paneItems)
            let chatsItem = ExportMenuItem(title: "Chats", counter: "\(paneItems.count)", href: "chats.html")
            if let personalIndex = menu.firstIndex(where: { $0.href == "personal_information.html" }) {
                menu.insert(chatsItem, at: personalIndex + 1)
            } else {
                menu.insert(chatsItem, at: 0)
            }
        }

        let account = overview != nil ? accountHeaderInfo() : nil
        overview?.writeIndex(fileName: "export_results.html", title: "Telegram Data Export", accountName: account?.name, accountAvatarSrc: account?.avatarSrc, accountColorIndex: account?.colorIndex ?? 0, accountInitials: account?.initials ?? "", menu: menu, chatsHeader: nil, chats: [])
        jsonWriter?.finish()

        if isCancelled {
            return
        }
        if let error = overview?.writeError ?? jsonWriter?.writeError {
            emit(.failed(ExportFailure(.files, detail: error.localizedDescription)))
            return
        }
        let indexURL = overview != nil ? baseURL.appendingPathComponent("export_results.html") : baseURL.appendingPathComponent("result.json")
        emit(.completed(indexURL, failedChats: failedChats, encrypted: false))
    }

    private func emitStage(_ stage: ExportProgress.Stage, chatCount: Int) {
        emit(.progress(ExportProgress(stage: stage, chatCount: chatCount, failedChats: failedChats)))
    }

    private func forwardChatProgress(_ update: ExportUpdate, chatIndex: Int, chatCount: Int, chat: ChatEntry) {
        switch update {
        case let .progress(progress):
            emit(.progress(ExportProgress(stage: .chats, chatIndex: chatIndex, chatCount: chatCount, peerId: chat.peer.id.toInt64(), processed: progress.processed, total: progress.total, media: progress.media, failedChats: failedChats)))
        case let .failed(reason):
            if isCancelled { return }
            failedChats.append(ExportFailedChat(peerId: chat.peer.id.toInt64(), reason: reason))
            emit(.progress(ExportProgress(stage: .chats, chatIndex: chatIndex, chatCount: chatCount, failedChats: failedChats)))
        case .completed, .encrypting:
            break
        }
    }

    // MARK: - Account data

    private func gatherPersonalInfo() -> PersonalInfo? {
        let peerId = context.account.peerId
        let signal = context.account.postbox.transaction { transaction -> PersonalInfo in
            let user = transaction.getPeer(peerId) as? TelegramUser
            let about = (transaction.getPeerCachedData(peerId: peerId) as? CachedUserData)?.about
            return PersonalInfo(user: user, about: about)
        }
        return blockingFirst(signal, timeout: 30.0)
    }

    private func accountHeaderInfo() -> (name: String, avatarSrc: String?, colorIndex: Int, initials: String) {
        let peerId = context.account.peerId
        let user = (blockingFirst(context.account.postbox.transaction { transaction -> TelegramUser? in
            return transaction.getPeer(peerId) as? TelegramUser
        }, timeout: 15.0)) ?? nil
        let name = user?.displayTitle ?? "You"
        var avatarSrc: String?
        let existing = baseURL.appendingPathComponent("profile_pictures").appendingPathComponent("photo.jpg")
        if FileManager.default.fileExists(atPath: existing.path) {
            avatarSrc = "profile_pictures/photo.jpg"
        } else {
            avatarSrc = downloadAllAccountPhotos(user).first
        }
        return (name, avatarSrc, colorIndexFor(peerId), initialsFor(name))
    }

    private func downloadAllAccountPhotos(_ user: TelegramUser?) -> [String] {
        guard let user = user, let peerReference = PeerReference(user) else {
            return []
        }
        var images: [TelegramMediaImage] = (blockingFirst(context.engine.peers.requestPeerPhotos(peerId: user.id), timeout: 60.0) ?? []).map { $0.image }
        if images.isEmpty {
            let representations = user.profileImageRepresentations
            if !representations.isEmpty {
                images = [TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])]
            }
        }
        guard !images.isEmpty else {
            return []
        }
        let mediaBox = context.account.postbox.mediaBox
        let directory = baseURL.appendingPathComponent("profile_pictures", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        var result: [String] = []
        for (index, image) in images.enumerated() {
            if isCancelled {
                break
            }
            guard let representation = largestImageRepresentation(image.representations) else {
                continue
            }
            let reference = MediaResourceReference.avatar(peer: peerReference, resource: representation.resource)
            let fetchDisposable = fetchedMediaResource(mediaBox: mediaBox, userLocation: .peer(user.id), userContentType: .image, reference: reference).start()
            let data = waitForResource(mediaBox: mediaBox, resource: representation.resource, timeout: 30.0)
            fetchDisposable.dispose()
            guard let data = data, FileManager.default.fileExists(atPath: data.storagePath) else {
                continue
            }
            let fileName = index == 0 ? "photo.jpg" : "photo_\(index).jpg"
            let destination = directory.appendingPathComponent(fileName)
            if !FileManager.default.fileExists(atPath: destination.path) {
                guard data.export(to: destination.path) else {
                    continue
                }
            }
            result.append("profile_pictures/\(fileName)")
        }
        return result
    }

    private func gatherContacts() -> [ContactEntry] {
        let signal = context.engine.data.get(TelegramEngine.EngineData.Item.Contacts.List(includePresences: false))
        guard let list = blockingFirst(signal, timeout: 60.0) else {
            return []
        }
        var result: [ContactEntry] = []
        for peer in list.peers {
            if isCancelled {
                break
            }
            let underlying = peer._asPeer()
            let name = underlying.displayTitle
            var phone: String?
            if case let .user(user) = peer {
                phone = user.phone
            }
            let photoSrc = copyCachedAvatar(underlying, fileName: "contact_\(UInt64(bitPattern: underlying.id.toInt64())).jpg")
            result.append(ContactEntry(name: name, phone: phone, colorIndex: colorIndexFor(underlying.id), initials: initialsFor(name), photoSrc: photoSrc))
        }
        result.sort { $0.name.lowercased() < $1.name.lowercased() }
        return result
    }

    private func copyCachedAvatar(_ peer: Peer, fileName: String) -> String? {
        guard let representation = largestImageRepresentation(peer.profileImageRepresentations) else {
            return nil
        }
        let mediaBox = context.account.postbox.mediaBox
        guard let data = blockingFirst(mediaBox.resourceData(representation.resource) |> take(1), timeout: 3.0), data.complete, FileManager.default.fileExists(atPath: data.storagePath) else {
            return nil
        }
        let directory = baseURL.appendingPathComponent("avatars", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        let destination = directory.appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: destination.path) {
            guard data.export(to: destination.path) else {
                return nil
            }
        }
        return "avatars/\(fileName)"
    }

    private func gatherSessions(_ signal: Signal<ActiveSessionsContextState, NoError>) -> [RecentAccountSession] {
        let ready = signal |> filter { !$0.isLoadingMore } |> take(1)
        guard let state = blockingFirst(ready, timeout: 30.0) else {
            return []
        }
        return state.sessions
    }

    // MARK: - Chat enumeration

    private func gatherChats() -> [ChatEntry] {
        let sections = settings.sections
        let signal = context.account.postbox.transaction { transaction -> [ChatEntry] in
            var ids: [PeerId] = []
            var seen = Set<PeerId>()
            for id in transaction.chatListGetAllPeerIds(groupId: .root) + transaction.chatListGetAllPeerIds(groupId: Namespaces.PeerGroup.archive) {
                if seen.insert(id).inserted {
                    ids.append(id)
                }
            }
            var result: [ChatEntry] = []
            let visibility = FeatureHiddenChatsHooks.context(for: self.context.account).current
            for id in ids where visibility.isVisible(id) {
                guard let peer = transaction.getPeer(id) else {
                    continue
                }
                guard let categorized = self.categorize(peer) else {
                    continue
                }
                guard sections.contains(categorized.section) else {
                    continue
                }
                let title = peer.displayTitle
                result.append(ChatEntry(peerId: id, peer: peer, title: title, typeLabel: categorized.label, jsonType: categorized.jsonType, bareId: chatExportPeerId(id), colorIndex: colorIndexFor(id), initials: initialsFor(title)))
            }
            return result
        }
        return blockingFirst(signal, timeout: 60.0) ?? []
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

    private func accountPeerReference() -> PeerReference? {
        let signal = context.account.postbox.transaction { transaction -> PeerReference? in
            return transaction.getPeer(self.context.account.peerId).flatMap(PeerReference.init)
        }
        return (blockingFirst(signal, timeout: 15.0)) ?? nil
    }

    private func storyDateBadge(_ timestamp: Int32) -> String {
        let formatter = DateFormatter()
        formatter.locale = SystemLanguage.formats
        formatter.dateFormat = "d MMM yyyy"
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    }

    private func downloadStoryMedia(_ item: EngineStoryItem, index: Int, peerReference: PeerReference) -> (mediaPath: String?, thumbPath: String?) {
        let media = item.media._asMedia()
        let mediaBox = context.account.postbox.mediaBox
        let directory = baseURL.appendingPathComponent("stories", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)

        func fetchCopy(resource: MediaResource, contentType: MediaResourceUserContentType, fileName: String) -> String? {
            if isCancelled {
                return nil
            }
            let reference = MediaResourceReference.media(media: .story(peer: peerReference, id: item.id, media: media), resource: resource)
            let fetchDisposable = fetchedMediaResource(mediaBox: mediaBox, userLocation: .peer(context.account.peerId), userContentType: contentType, reference: reference).start()
            let data = waitForResource(mediaBox: mediaBox, resource: resource, timeout: 120.0)
            fetchDisposable.dispose()
            guard let data = data, FileManager.default.fileExists(atPath: data.storagePath) else {
                return nil
            }
            let destination = directory.appendingPathComponent(fileName)
            if !FileManager.default.fileExists(atPath: destination.path) {
                guard data.export(to: destination.path) else {
                    return nil
                }
            }
            return "stories/\(fileName)"
        }

        if let image = media as? TelegramMediaImage {
            guard let representation = largestImageRepresentation(image.representations) else {
                return (nil, nil)
            }
            let path = fetchCopy(resource: representation.resource, contentType: .story, fileName: "photo_\(index).jpg")
            return (path, path)
        } else if let file = media as? TelegramMediaFile, file.isVideo {
            var thumbPath: String?
            if let thumbRep = largestImageRepresentation(file.previewRepresentations) {
                thumbPath = fetchCopy(resource: thumbRep.resource, contentType: .story, fileName: "thumb_\(index).jpg")
            }
            var mediaPath: String?
            if (file.size ?? 0) <= settings.sizeLimit {
                mediaPath = fetchCopy(resource: file.resource, contentType: .story, fileName: "video_\(index).mp4")
            }
            return (mediaPath, thumbPath)
        }
        return (nil, nil)
    }

    private func gatherOtherData() -> (gifs: [OtherMediaItem], stickers: [OtherMediaItem]) {
        let listSignal = context.account.postbox.transaction { transaction -> ([TelegramMediaFile], [(TelegramMediaFile, [String])]) in
            var gifFiles: [TelegramMediaFile] = []
            for entry in transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudRecentGifs) {
                if let item = entry.contents.get(RecentMediaItem.self) {
                    gifFiles.append(item.media._parse())
                }
            }
            var stickerFiles: [(TelegramMediaFile, [String])] = []
            for entry in transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudSavedStickers) {
                if let item = entry.contents.get(SavedStickerItem.self) {
                    stickerFiles.append((item.file._parse(), item.stringRepresentations))
                }
            }
            return (gifFiles, stickerFiles)
        }
        guard let (gifFiles, stickerFiles) = blockingFirst(listSignal, timeout: 30.0) else {
            return ([], [])
        }
        var gifs: [OtherMediaItem] = []
        for (index, file) in gifFiles.enumerated() {
            if isCancelled { break }
            let path = downloadOtherMedia(file, subdir: "other_data/gifs", index: index, contentType: .file, defaultExtension: "mp4")
            gifs.append(OtherMediaItem(relativePath: path, emojis: [], fileName: file.fileName ?? "gif_\(index).mp4"))
        }
        var stickers: [OtherMediaItem] = []
        for (index, entry) in stickerFiles.enumerated() {
            if isCancelled { break }
            let path = downloadOtherMedia(entry.0, subdir: "other_data/stickers", index: index, contentType: .sticker, defaultExtension: "webp")
            stickers.append(OtherMediaItem(relativePath: path, emojis: entry.1, fileName: entry.0.fileName ?? "sticker_\(index).webp"))
        }
        return (gifs, stickers)
    }

    private func downloadOtherMedia(_ file: TelegramMediaFile, subdir: String, index: Int, contentType: MediaResourceUserContentType, defaultExtension: String) -> String? {
        let mediaBox = context.account.postbox.mediaBox
        let reference = MediaResourceReference.standalone(resource: file.resource)
        let fetchDisposable = fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: contentType, reference: reference).start()
        let data = waitForResource(mediaBox: mediaBox, resource: file.resource, timeout: 60.0)
        fetchDisposable.dispose()
        guard let data = data, FileManager.default.fileExists(atPath: data.storagePath) else {
            return nil
        }
        let directory = baseURL.appendingPathComponent(subdir, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        let baseName = file.fileName.flatMap { $0.isEmpty ? nil : $0 } ?? "media_\(index).\(defaultExtension)"
        let safeName = ChatExportName(baseName, prefix: "\(index)_").component(lengthUnit: .forVolume(containing: directory))
        let destination = directory.appendingPathComponent(safeName)
        if !FileManager.default.fileExists(atPath: destination.path) {
            guard data.export(to: destination.path) else {
                return nil
            }
        }
        return "\(subdir)/\(safeName)"
    }

    private func gatherFrequentContacts() -> [FrequentContact] {
        let botsSignal = context.account.postbox.transaction { transaction -> [(Peer, String, Double)] in
            var result: [(Peer, String, Double)] = []
            for entry in transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudRecentInlineBots) {
                let peerId = RecentPeerItemId(entry.id).peerId
                guard let peer = transaction.getPeer(peerId), let contents = entry.contents.get(RecentPeerItem.self) else {
                    continue
                }
                result.append((peer, "inline_bots", contents.rating))
            }
            return result
        }
        var raw = blockingFirst(botsSignal, timeout: 30.0) ?? []
        if let recent = blockingFirst(context.engine.peers.recentPeers() |> take(1), timeout: 30.0), case let .peers(peers) = recent {
            for peer in peers {
                raw.append((peer, "people", 0))
            }
        }
        var result: [FrequentContact] = []
        for (peer, category, rating) in raw {
            let name = peer.displayTitle
            let photoSrc = copyCachedAvatar(peer, fileName: "frequent_\(UInt64(bitPattern: peer.id.toInt64())).jpg")
            result.append(FrequentContact(name: name, category: category, rating: rating, colorIndex: colorIndexFor(peer.id), initials: initialsFor(name), photoSrc: photoSrc))
        }
        return result
    }

    private func gatherWebSessions(_ signal: Signal<WebSessionsContextState, NoError>) -> [WebAuthorization] {
        let ready = signal |> filter { !$0.isLoadingMore } |> take(1)
        guard let state = blockingFirst(ready, timeout: 30.0) else {
            return []
        }
        return state.sessions
    }

    // MARK: - Helpers

    static func folderName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return "Telegram_Export_" + formatter.string(from: Date())
    }

    private func destinationURL() -> URL {
        return ChatExportName(FullExportRun.folderName(), isDirectory: true).availableURL(in: URL(fileURLWithPath: settings.path, isDirectory: true))
    }

    private func waitForResource(mediaBox: MediaBox, resource: MediaResource, timeout: Double) -> MediaResourceData? {
        return blockingFirst(mediaBox.resourceData(resource) |> filter { $0.complete } |> take(1), timeout: timeout)
    }

    private func formatDate(_ timestamp: Int32) -> String {
        let formatter = DateFormatter()
        formatter.locale = SystemLanguage.formats
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    }

    private func blockingFirst<T>(_ signal: Signal<T, NoError>, timeout: Double) -> T? {
        return exportBlockingFirst(signal, timeout: timeout, isCancelled: { self.isCancelled })
    }
}
