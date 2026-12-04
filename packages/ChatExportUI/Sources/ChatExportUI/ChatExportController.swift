import Cocoa
import ShortPeerRow
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import Localization
import TelegramTheme
import TelegramContext
import InputDataUI
import LoomCore
import LoomUI
import AlertsUI
import FilePanels
import MessageTextUtils
import TelegramUtils
import ColorPalette
import AppAnalytics

func exportString(_ key: String) -> String {
    switch key {
    case "MenuTitle": return L.chatExport.menuTitle
    case "Title": return L.chatExport.title
    case "MediaHeader": return L.chatExport.mediaHeader
    case "MediaSection": return L.chatExport.mediaSection
    case "Photos": return L.chatExport.photos
    case "VideoFiles": return L.chatExport.videoFiles
    case "VoiceMessages": return L.chatExport.voiceMessages
    case "VideoMessages": return L.chatExport.videoMessages
    case "Stickers": return L.chatExport.stickers
    case "GIFs": return L.chatExport.gifs
    case "Files": return L.chatExport.files
    case "SizeLimitHeader": return L.chatExport.sizeLimitHeader
    case "SizeLimit": return L.chatExport.sizeLimit
    case "SizeLimitInfo": return L.chatExport.sizeLimitInfo
    case "SizeLimitInfoUnlimited": return L.chatExport.sizeLimitInfoUnlimited
    case "Unlimited": return L.chatExport.unlimited
    case "MessagesProgressNoTotal": return L.chatExport.messagesProgressNoTotal
    case "PathHeader": return L.chatExport.pathHeader
    case "Folder": return L.chatExport.folder
    case "ChoosePath": return L.chatExport.choosePath
    case "Export": return L.chatExport.export
    case "Cancel": return L.chatExport.cancel
    case "DownloadingFiles": return L.chatExport.downloadingFiles
    case "Downloading": return L.chatExport.downloading
    case "WaitingMedia": return L.chatExport.waitingMedia
    case "ExportingTitle": return L.chatExport.exportingTitle
    case "Preparing": return L.chatExport.preparing
    case "MessagesProgress": return L.chatExport.messagesProgress
    case "Failed": return L.chatExport.failed
    case "Completed": return L.chatExport.completed
    default: return key
    }
}

struct MediaTypeDescriptor {
    public let identifier: String
    public let title: String
    public let option: ChatExportMediaTypes
}

var mediaTypeDescriptors: [MediaTypeDescriptor] {
    return [
        MediaTypeDescriptor(identifier: "_id_export_photos", title: exportString("Photos"), option: .photos),
        MediaTypeDescriptor(identifier: "_id_export_video_files", title: exportString("VideoFiles"), option: .videoFiles),
        MediaTypeDescriptor(identifier: "_id_export_voice", title: exportString("VoiceMessages"), option: .voiceMessages),
        MediaTypeDescriptor(identifier: "_id_export_video_messages", title: exportString("VideoMessages"), option: .videoMessages),
        MediaTypeDescriptor(identifier: "_id_export_stickers", title: exportString("Stickers"), option: .stickers),
        MediaTypeDescriptor(identifier: "_id_export_gifs", title: exportString("GIFs"), option: .gifs),
        MediaTypeDescriptor(identifier: "_id_export_files", title: exportString("Files"), option: .files)
    ]
}

private let unlimitedSizeLimit: Int32 = -1
let sizeLimitPresets: [Int32] = [10, 50, 100, 500, 1024, 2048, unlimitedSizeLimit]

func sizeLimitTitle(_ mb: Int32) -> String {
    if mb == unlimitedSizeLimit {
        return exportString("Unlimited")
    }
    if mb >= 1024 && mb % 1024 == 0 {
        return "\(mb / 1024) GB"
    }
    return "\(mb) MB"
}

func sizeLimitBytes(_ mb: Int32) -> Int64 {
    if mb == unlimitedSizeLimit {
        return Int64.max
    }
    return Int64(mb) * 1024 * 1024
}

func sizeLimitInfoText(_ mb: Int32) -> String {
    if mb == unlimitedSizeLimit {
        return exportString("SizeLimitInfoUnlimited")
    }
    return exportString("SizeLimitInfo").replacingOccurrences(of: "{size}", with: sizeLimitTitle(mb))
}

func rangeDateTitle(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = appAppearance.locale
    formatter.dateStyle = .medium
    formatter.timeStyle = .none
    return formatter.string(from: date)
}


// MARK: - Progress helpers

func chatExportProgressInfo(_ update: ChatExportUpdate?) -> (hasPercent: Bool, percent: Int, processed: Int, line: String) {
    switch update {
    case let .progress(processed, total, _, _):
        if total > 0 {
            // Cap in-progress at 99% — 100% is only shown on actual completion,
            // so a temporarily under-reported total never reads as "done".
            let percent = max(0, min(99, Int((Double(processed) / Double(total)) * 100.0)))
            let line = exportString("MessagesProgress")
                .replacingOccurrences(of: "{done}", with: "\(processed)")
                .replacingOccurrences(of: "{total}", with: "\(total)") + " (\(percent)%)"
            return (true, percent, processed, line)
        } else {
            let line = exportString("MessagesProgressNoTotal").replacingOccurrences(of: "{done}", with: "\(processed)")
            return (false, 0, processed, line)
        }
    case let .encrypting(fraction):
        return (true, max(0, min(99, Int(fraction * 100))), 0, encryptingProgressText(fraction))
    case .completed:
        return (true, 100, 0, exportString("Completed"))
    case .failed:
        return (false, 0, 0, exportString("Failed"))
    case nil:
        return (false, 0, 0, exportString("Preparing"))
    }
}

func chatExportMedia(_ update: ChatExportUpdate?) -> ChatExportMediaProgress? {
    if case let .progress(_, _, _, media) = update {
        return media
    }
    return nil
}


// MARK: - Export session (single run, multicast progress)

public final class ChatExportSession {
    public let context: any AccountContextProtocol
    public let peerTitle: String
    public let downloadsMedia: Bool

    private let statePipe = ValuePipe<ChatExportUpdate>()
    private let lastState = Atomic<ChatExportUpdate?>(value: nil)
    private let disposable = MetaDisposable()
    private let finishedFlag = Atomic<Bool>(value: false)

    let passwordBox: ExportPasswordBox?

    public var onFinished: ((URL?) -> Void)?
    var onEncryptedExport: ((URL) -> Void)?

    public init(context: any AccountContextProtocol, peerId: PeerId, peerTitle: String, settings: ChatExportSettings, password: String? = nil) {
        self.context = context
        self.peerTitle = peerTitle
        self.downloadsMedia = !settings.mediaTypes.isEmpty
        self.passwordBox = settings.encrypted ? password.map { ExportPasswordBox(password: $0) } : nil
        disposable.set((exportChatToHtml(context: context, peerId: peerId, peerTitle: peerTitle, settings: settings, password: settings.encrypted ? password : nil) |> deliverOnMainQueue).start(next: { [weak self] update in
            guard let self = self else {
                return
            }
            _ = self.lastState.swap(update)
            self.statePipe.putNext(update)
            switch update {
            case let .completed(url, encrypted):
                if encrypted {
                    self.onEncryptedExport?(url)
                }
                self.finish(url)
            case let .failed(reason):
                showModalText(for: context.window, text: reason)
                self.finish(nil)
            default:
                break
            }
        }))
    }

    public var updates: Signal<ChatExportUpdate, NoError> {
        return statePipe.signal()
    }

    public var current: ChatExportUpdate? {
        return lastState.with { $0 }
    }

    private func finish(_ url: URL?) {
        if finishedFlag.swap(true) {
            return
        }
        disposable.dispose()
        onFinished?(url)
        runningExport.release(self)
    }

    public func cancel() {
        finish(nil)
    }

    deinit {
        disposable.dispose()
    }
}

// MARK: - Navigation header banner

private final class ChatExportHeaderView: NavigationHeaderView {
    private let container = Control()
    private let textView = LoomAttributedText(frame: .zero, alignment: .natural, usesNativeFontSmoothing: true)
    private let disposable = MetaDisposable()
    private weak var session: ChatExportSession?
    private var text: String = "" {
        didSet {
            container.setAccessibilityLabel(text)
        }
    }

    public override init(_ header: NavigationHeader) {
        super.init(header)
        addSubview(container)
        container.addSubview(textView)

        container.set(handler: { [weak self] _ in
            self?.openModal()
        }, for: .Click)

        updateColors()
        ready.set(.single(true))
    }

    private func updateColors() {
        backgroundColor = .clear
        container.backgroundColor = theme.colors.accent
        needsLayout = true
    }

    public override func update(with contextObject: Any) {
        super.update(with: contextObject)
        guard let session = contextObject as? ChatExportSession else {
            return
        }
        self.session = session
        apply(session.current)
        disposable.set((session.updates |> deliverOnMainQueue).start(next: { [weak self] update in
            self?.apply(update)
        }))
    }

    private func apply(_ update: ChatExportUpdate?) {
        let info = chatExportProgressInfo(update)
        if case let .encrypting(fraction)? = update {
            self.text = encryptingProgressText(fraction)
        } else if info.hasPercent {
            self.text = exportString("ExportingTitle") + " — \(info.percent)%"
        } else if info.processed > 0 {
            self.text = exportString("ExportingTitle") + " — \(info.processed)"
        } else {
            self.text = exportString("ExportingTitle")
        }
        needsLayout = true
    }

    private func openModal() {
        guard let session = session else {
            return
        }
        if let modal = chatExportProgressScreen(session: session) {
            showModal(with: modal, for: session.context.window)
        }
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        updateColors()
    }

    public override func layout() {
        super.layout()
        let hInset: CGFloat = 12
        let topInset: CGFloat = 12
        let contentHeight: CGFloat = 35
        container.frame = NSMakeRect(hInset, topInset, max(0, frame.width - hInset * 2), contentHeight)
        container.layer?.cornerRadius = contentHeight / 2
        container.layer?.masksToBounds = true

        let caption = NSAttributedString.initialize(string: text, color: theme.colors.underSelectedColor, font: .medium(.text))
        textView.update(caption, width: max(1, container.frame.width - 40), lineLimit: 1)
        textView.centerY(x: 20)
    }

    public required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

// MARK: - Downloading-state modal


// MARK: - Start / banner presentation

public func startChatExport(context: any AccountContextProtocol, peerId: PeerId, peerTitle: String, settings: ChatExportSettings) {
    if presentRunningExport() {
        return
    }
    var password: String?
    if settings.encrypted {
        guard let generated = makeExportPassword() else {
            showModalText(for: context.window, text: encryptedExportMissingPasswordText())
            return
        }
        password = generated
    }
    let navigation = context.bindings.rootNavigation()
    let session = ChatExportSession(context: context, peerId: peerId, peerTitle: peerTitle, settings: settings, password: password)
    _ = runningExport.claim(session)

    session.onFinished = { [weak navigation] url in
        navigation?.additionalHeader?.hide(true)
        if let url = url, !settings.encrypted {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            showModalText(for: context.window, text: exportString("Completed"))
        }
    }
    session.onEncryptedExport = { [weak session] url in
        if let box = session?.passwordBox, let ready = encryptedExportReady(context: context, box: box, folderURL: url) {
            showModal(with: ready, for: context.window)
        }
    }

    navigation.set(additionalHeader: AdditionalNavigationHeader(47, initializer: { header, contextObject, view -> (NavigationHeaderView, CGFloat) in
        let newView = view as? ChatExportHeaderView ?? ChatExportHeaderView(header)
        newView.update(with: contextObject)
        return (newView, 47)
    }))
    navigation.additionalHeader?.show(true, contextObject: session)

    if let modal = chatExportProgressScreen(session: session) {
        showModal(with: modal, for: context.window)
    }
}

// MARK: - Settings modal



private func presentRunningExport() -> Bool {
    switch runningExport.session {
    case let session as ChatExportSession:
        if let modal = chatExportProgressScreen(session: session) {
            showModal(with: modal, for: session.context.window)
        }
        return true
    case let session as FullExportSession:
        if let modal = fullExportProgressScreen(session: session) {
            showModal(with: modal, for: session.context.window)
        }
        return true
    default:
        return runningExport.session != nil
    }
}

public func showChatExportModal(context: any AccountContextProtocol, peer: Peer) {
    if presentRunningExport() {
        return
    }
    var state = ChatExportLoomLibrary.initialState()
    state["peerId"] = .int(Int(peer.id.toInt64()))
    state["peerTitle"] = .string(peer.displayTitle)
    LoomScreens.open("chat.export", context: context, state: state, presentation: .modal)
}

public func chatExportMenuTitle() -> String {
    return exportString("MenuTitle")
}

// MARK: - Full account export ("Export Telegram Data")

func fullExportString(_ key: String) -> String {
    switch key {
    case "Title": return L.exportData.title
    case "MenuRow": return L.exportData.menuRow
    case "MenuRowInfo": return L.exportData.menuRowInfo
    case "AccountHeader": return L.exportData.accountHeader
    case "PersonalInfo": return L.exportData.personalInfo
    case "PersonalInfoAbout": return L.exportData.personalInfoAbout
    case "Contacts": return L.exportData.contacts
    case "ContactsAbout": return L.exportData.contactsAbout
    case "Stories": return L.exportData.stories
    case "StoriesAbout": return L.exportData.storiesAbout
    case "ChatsHeader": return L.exportData.chatsHeader
    case "ChatsSection": return L.exportData.chatsSection
    case "PersonalChats": return L.exportData.personalChats
    case "BotChats": return L.exportData.botChats
    case "PrivateGroups": return L.exportData.privateGroups
    case "PrivateChannels": return L.exportData.privateChannels
    case "PublicGroups": return L.exportData.publicGroups
    case "PublicChannels": return L.exportData.publicChannels
    case "OtherHeader": return L.exportData.otherHeader
    case "Sessions": return L.exportData.sessions
    case "SessionsAbout": return L.exportData.sessionsAbout
    case "Other": return L.exportData.other
    case "OtherAbout": return L.exportData.otherAbout
    case "FormatHeader": return L.exportData.formatHeader
    case "Format": return L.exportData.format
    case "FormatHtml": return L.exportData.formatHtml
    case "FormatJson": return L.exportData.formatJson
    case "FormatBoth": return L.exportData.formatBoth
    case "ExportingTitle": return L.exportData.exportingTitle
    case "OverallHeader": return L.exportData.overallHeader
    case "ChatsProgress": return L.exportData.chatsProgress
    case "Preparing": return L.exportData.preparing
    case "DelayText": return L.exportData.delayText
    case "DelayLessThanHour": return L.exportData.delayLessThanHour
    case "DelayHours": return L.exportData.delayHours
    case "TakeoutFailed": return L.exportData.takeoutFailed
    default: return exportString(key)
    }
}

public func fullExportRowTitle() -> String {
    return fullExportString("MenuRow")
}

public func fullExportRowInfo() -> String {
    return fullExportString("MenuRowInfo")
}

// MARK: - Progress helpers

func fullExportInfo(_ update: FullExportUpdate?) -> (overallPercent: Int, overallLine: String, chatLine: String, chatPercent: Int, mediaText: String, mediaProgress: Float) {
    switch update {
    case let .progress(p):
        let overallPercent: Int
        let overallLine: String
        if p.chatCount > 0 {
            overallPercent = max(0, min(100, Int((Double(p.chatIndex) / Double(p.chatCount)) * 100.0)))
            overallLine = fullExportString("ChatsProgress")
                .replacingOccurrences(of: "{done}", with: "\(p.chatIndex)")
                .replacingOccurrences(of: "{total}", with: "\(p.chatCount)") + " (\(overallPercent)%)"
        } else {
            overallPercent = 0
            overallLine = p.stage
        }
        let chatPercent = p.total > 0 ? max(0, min(100, Int((Double(p.processed) / Double(p.total)) * 100.0))) : 0
        var chatLine = p.currentTitle
        if p.total > 0 {
            chatLine += " — \(p.processed)/\(p.total)"
        } else if p.processed > 0 {
            chatLine += " — \(p.processed)"
        }
        let mediaText = (p.media?.name).flatMap { $0.isEmpty ? nil : $0 } ?? exportString("WaitingMedia")
        return (overallPercent, overallLine, chatLine, chatPercent, mediaText, p.media?.progress ?? 0)
    case let .encrypting(fraction):
        return (max(0, min(99, Int(fraction * 100))), encryptingProgressText(fraction), "", 0, exportString("WaitingMedia"), 0)
    case let .completed(_, failedChats, _):
        return (100, exportString(failedChats.isEmpty ? "Completed" : "Failed"), "", 100, exportString("WaitingMedia"), 0)
    case .failed:
        return (0, exportString("Failed"), "", 0, exportString("WaitingMedia"), 0)
    case nil:
        return (0, fullExportString("Preparing"), "", 0, exportString("WaitingMedia"), 0)
    }
}

// MARK: - Session (single run, multicast progress)

public final class FullExportSession {
    public let context: any AccountContextProtocol
    public let downloadsMedia: Bool

    private let statePipe = ValuePipe<FullExportUpdate>()
    private let lastState = Atomic<FullExportUpdate?>(value: nil)
    private let disposable = MetaDisposable()
    private let finishedFlag = Atomic<Bool>(value: false)

    let passwordBox: ExportPasswordBox?

    public var onFinished: ((URL?) -> Void)?
    var onEncryptedExport: ((URL) -> Void)?

    public init(context: any AccountContextProtocol, settings: FullExportSettings, password: String? = nil) {
        self.context = context
        self.downloadsMedia = !settings.mediaTypes.isEmpty
        self.passwordBox = settings.encrypted ? password.map { ExportPasswordBox(password: $0) } : nil
        disposable.set((exportAllChatsToHtml(context: context, settings: settings, password: settings.encrypted ? password : nil) |> deliverOnMainQueue).start(next: { [weak self] update in
            guard let self = self else {
                return
            }
            _ = self.lastState.swap(update)
            self.statePipe.putNext(update)
            switch update {
            case let .completed(url, failedChats, encrypted):
                if encrypted {
                    self.onEncryptedExport?(url)
                }
                self.finish(failedChats.isEmpty ? url : nil)
            case .failed:
                self.finish(nil)
            default:
                break
            }
        }))
    }

    public var updates: Signal<FullExportUpdate, NoError> {
        return statePipe.signal()
    }

    public var current: FullExportUpdate? {
        return lastState.with { $0 }
    }

    private func finish(_ url: URL?) {
        if finishedFlag.swap(true) {
            return
        }
        disposable.dispose()
        onFinished?(url)
        runningExport.release(self)
    }

    public func cancel() {
        finish(nil)
    }

    deinit {
        disposable.dispose()
    }
}

// MARK: - Navigation header banner

private final class FullExportHeaderView: NavigationHeaderView {
    private let container = Control()
    private let textView = LoomAttributedText(frame: .zero, alignment: .natural, usesNativeFontSmoothing: true)
    private let disposable = MetaDisposable()
    private weak var session: FullExportSession?
    private var text: String = "" {
        didSet {
            container.setAccessibilityLabel(text)
        }
    }

    public override init(_ header: NavigationHeader) {
        super.init(header)
        addSubview(container)
        container.addSubview(textView)

        container.set(handler: { [weak self] _ in
            self?.openModal()
        }, for: .Click)

        updateColors()
        ready.set(.single(true))
    }

    private func updateColors() {
        backgroundColor = .clear
        container.backgroundColor = theme.colors.accent
        needsLayout = true
    }

    public override func update(with contextObject: Any) {
        super.update(with: contextObject)
        guard let session = contextObject as? FullExportSession else {
            return
        }
        self.session = session
        apply(session.current)
        disposable.set((session.updates |> deliverOnMainQueue).start(next: { [weak self] update in
            self?.apply(update)
        }))
    }

    private func apply(_ update: FullExportUpdate?) {
        if case let .progress(p)? = update, p.chatCount > 0 {
            self.text = fullExportString("ExportingTitle") + " — \(p.chatIndex)/\(p.chatCount)"
        } else if case let .progress(p)? = update {
            self.text = fullExportString("ExportingTitle") + " — " + p.stage
        } else if case let .encrypting(fraction)? = update {
            self.text = encryptingProgressText(fraction)
        } else if case let .completed(_, failedChats, _)? = update {
            self.text = exportString(failedChats.isEmpty ? "Completed" : "Failed")
        } else if case .failed? = update {
            self.text = exportString("Failed")
        } else {
            self.text = fullExportString("ExportingTitle")
        }
        needsLayout = true
    }

    private func openModal() {
        guard let session = session else {
            return
        }
        if let modal = fullExportProgressScreen(session: session) {
            showModal(with: modal, for: session.context.window)
        }
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        updateColors()
    }

    public override func layout() {
        super.layout()
        let hInset: CGFloat = 12
        let topInset: CGFloat = 12
        let contentHeight: CGFloat = 35
        container.frame = NSMakeRect(hInset, topInset, max(0, frame.width - hInset * 2), contentHeight)
        container.layer?.cornerRadius = contentHeight / 2
        container.layer?.masksToBounds = true

        let caption = NSAttributedString.initialize(string: text, color: theme.colors.underSelectedColor, font: .medium(.text))
        textView.update(caption, width: max(1, container.frame.width - 40), lineLimit: 1)
        textView.centerY(x: 20)
    }

    public required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

// MARK: - Downloading-state modal


// MARK: - Start / banner presentation

public func beginFullExport(context: any AccountContextProtocol, settings: FullExportSettings, closeSettings: @escaping () -> Void) {
    if runningExport.session != nil {
        closeSettings()
        _ = presentRunningExport()
        return
    }
    let preparation = NSObject()
    guard runningExport.claim(preparation) else { return }
    closeSettings()
    let signal = requestTakeoutSession(context: context, settings: settings) |> take(1) |> deliverOnMainQueue
    let progress = showModalProgress(signal: Signal<Never, NoError>.never(), for: context.window).start()
    _ = signal.startStandalone(next: { result in
        progress.dispose()
        runningExport.release(preparation)
        switch result {
        case let .ready(takeoutId):
            startFullExport(context: context, settings: settings, takeoutId: takeoutId)
        case let .delay(seconds):
            showTakeoutDelayAlert(context: context, seconds: seconds)
        case .failed:
            startFullExport(context: context, settings: settings, takeoutId: nil)
        }
    }, completed: {
        progress.dispose()
        runningExport.release(preparation)
    })
}

private func showTakeoutDelayAlert(context: any AccountContextProtocol, seconds: Int32) {
    let clamped = max(1, Int(seconds))
    let hours = clamped / 3600
    let hoursText = hours <= 0 ? fullExportString("DelayLessThanHour") : fullExportString("DelayHours").replacingOccurrences(of: "{count}", with: "\(hours)")
    let formatter = DateFormatter()
    formatter.dateStyle = .long
    formatter.timeStyle = .short
    let dateText = formatter.string(from: Date().addingTimeInterval(TimeInterval(clamped)))
    let text = fullExportString("DelayText")
        .replacingOccurrences(of: "{hours}", with: hoursText)
        .replacingOccurrences(of: "{date}", with: dateText)
    alert(for: context.window, header: appName, info: text)
}

public func startFullExport(context: any AccountContextProtocol, settings: FullExportSettings, takeoutId: Int64?) {
    if presentRunningExport() {
        if takeoutId != nil {
            finishTakeoutSession(context: context, success: false)
        }
        return
    }
    var password: String?
    if settings.encrypted {
        guard let generated = makeExportPassword() else {
            if takeoutId != nil {
                finishTakeoutSession(context: context, success: false)
            }
            showModalText(for: context.window, text: encryptedExportMissingPasswordText())
            return
        }
        password = generated
    }
    let navigation = context.bindings.rootNavigation()
    let session = FullExportSession(context: context, settings: settings, password: password)
    _ = runningExport.claim(session)

    session.onFinished = { [weak navigation, weak session] url in
        if takeoutId != nil {
            finishTakeoutSession(context: context, success: url != nil)
        }
        if case let .completed(_, failedChats, _)? = session?.current, !failedChats.isEmpty {
            return
        }
        if case .failed? = session?.current {
            return
        }
        navigation?.additionalHeader?.hide(true)
        if let url = url, !settings.encrypted {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            showModalText(for: context.window, text: exportString("Completed"))
        }
    }
    session.onEncryptedExport = { [weak session] url in
        if let box = session?.passwordBox, let ready = encryptedExportReady(context: context, box: box, folderURL: url) {
            showModal(with: ready, for: context.window)
        }
    }

    navigation.set(additionalHeader: AdditionalNavigationHeader(47, initializer: { header, contextObject, view -> (NavigationHeaderView, CGFloat) in
        let newView = view as? FullExportHeaderView ?? FullExportHeaderView(header)
        newView.update(with: contextObject)
        return (newView, 47)
    }))
    navigation.additionalHeader?.show(true, contextObject: session)

    if let modal = fullExportProgressScreen(session: session) {
        showModal(with: modal, for: context.window)
    }
}

// MARK: - Settings modal


public func showFullExportModal(context: any AccountContextProtocol) {
    if presentRunningExport() {
        return
    }
    LoomScreens.open("export.account", context: context, state: FullExportLoomLibrary.initialState(), presentation: .modal)
}
