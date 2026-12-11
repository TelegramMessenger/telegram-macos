import Cocoa
import ArchiveUtils
import AudioPlayerCore
import ChatModeTypes
import FetchManager
import Localization
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit

struct ChatLoomDrawnRichSnapshot: Equatable {
    let status: MediaResourceStatus
    let archive: ArchiveStatus?
    let needsSave: Bool

    init(_ status: MediaResourceStatus, archive: ArchiveStatus? = nil, needsSave: Bool = false) {
        self.status = status
        self.archive = archive
        self.needsSave = needsSave
    }

    func withNeedsSave(_ needsSave: Bool) -> ChatLoomDrawnRichSnapshot {
        ChatLoomDrawnRichSnapshot(status, archive: archive, needsSave: needsSave)
    }
}

enum ChatLoomDrawnRichStatus {
    struct Local {
        let id: String
        let value: (ChatLoomDrawnRichSnapshot) -> Value?
    }

    private final class Watch {
        weak var item: HostedRowItem?
        var snapshot: ChatLoomDrawnRichSnapshot?
        var starting = true
        let local: Local?
        let disposable = MetaDisposable()

        init(item: HostedRowItem, local: Local?) {
            self.item = item
            self.local = local
        }

        deinit {
            disposable.dispose()
        }
    }

    static let limit = 256
    static let progressInterval: TimeInterval = 0.25

    private static var watches: [String: Watch] = [:]
    private static var order: [String] = []
    private static var throttled: Set<String> = []
    private static var pending: [ObjectIdentifier: WeakReference<HostedRowItem>] = [:]
    private static var scheduled = false

    static func snapshot(_ id: String, item: HostedRowItem, local: Local? = nil, updatesVideoProgress: Bool = false,
                         signal: () -> Signal<ChatLoomDrawnRichSnapshot, NoError>) -> ChatLoomDrawnRichSnapshot? {
        if let watch = watches[id], watch.item === item { return watch.snapshot }
        let inherited = watches[id]?.snapshot
        if watches[id] == nil { order.append(id) }
        let watch = Watch(item: item, local: local)
        watch.snapshot = inherited
        watches[id] = watch
        trim(keeping: id)
        watch.disposable.set((signal() |> deliverOnMainQueue).start(next: { [weak watch] value in
            guard let watch, watch.snapshot != value else { return }
            let previous = watch.snapshot
            watch.snapshot = value
            if !watch.starting { Self.changed(id, watch: watch, from: previous, to: value, updatesVideoProgress: updatesVideoProgress) }
        }))
        watch.starting = false
        return watch.snapshot
    }

    private static func trim(keeping id: String) {
        guard order.count > limit else { return }
        for (key, watch) in watches where watch.item == nil && key != id {
            watches[key] = nil
        }
        order = order.filter { watches[$0] != nil }
        while order.count > limit, let first = order.first, first != id {
            order.removeFirst()
            watches[first] = nil
            throttled.remove(first)
        }
    }

    static func phase(_ status: MediaResourceStatus?) -> Int {
        switch status {
        case nil: return 0
        case .Local?: return 1
        case .Remote?: return 2
        case .Fetching?: return 3
        case .Paused?: return 4
        }
    }

    static func phase(_ archive: ArchiveStatus?) -> Int {
        switch archive {
        case nil: return 0
        case .none?: return 1
        case .waiting?: return 2
        case .progress?: return 3
        case .done?: return 4
        case .fail?: return 5
        }
    }

    private static func changed(_ id: String, watch: Watch, from previous: ChatLoomDrawnRichSnapshot?, to next: ChatLoomDrawnRichSnapshot,
                                updatesVideoProgress: Bool) {
        guard let item = watch.item else {
            if watches[id] === watch {
                watches[id] = nil
                order.removeAll { $0 == id }
                throttled.remove(id)
            }
            return
        }
        if let local = watch.local {
            if let previous, local.value(previous) != nil, let value = local.value(next) {
                ChatLoomDrawnRowState.set(item, id: local.id, value: value)
                return
            }
            ChatLoomDrawnRowState.set(item, id: local.id, value: nil)
        }
        if phase(previous?.status) != phase(next.status) || phase(previous?.archive) != phase(next.archive) {
            invalidate(item)
            return
        }
        guard throttled.insert(id).inserted else { return }
        let interval: TimeInterval
        if updatesVideoProgress, case .Fetching = next.status {
            interval = ChatLoomVisualStore.videoProgressInterval
        } else {
            interval = progressInterval
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) {
            guard Self.throttled.remove(id) != nil, let item = Self.watches[id]?.item else { return }
            Self.invalidate(item)
        }
    }

    static func invalidate(_ item: HostedRowItem) {
        pending[ObjectIdentifier(item)] = WeakReference(value: item)
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async {
            Self.scheduled = false
            let items = Self.pending.values.compactMap(\.value)
            Self.pending.removeAll()
            for item in items { ChatLoomDrawnRichTextRefresh.invalidate(item) }
        }
    }
}

enum ChatLoomDrawnRowState {
    static let stateName = "ticks"

    private final class Entry {
        weak var item: HostedRowItem?
        var values: [String: Value] = [:]

        init(item: HostedRowItem) {
            self.item = item
        }
    }

    private struct Handler {
        weak var owner: AnyObject?
        let apply: ([(item: HostedRowItem, values: [String: Value])]) -> Void
    }

    private static var entries: [ObjectIdentifier: Entry] = [:]
    private static var handlers: [Handler] = []
    private static var scheduled = false

    static func register(_ owner: AnyObject, _ apply: @escaping ([(item: HostedRowItem, values: [String: Value])]) -> Void) {
        handlers = handlers.filter { $0.owner != nil && $0.owner !== owner }
        handlers.append(Handler(owner: owner, apply: apply))
    }

    static func set(_ item: HostedRowItem, id: String, value: Value?) {
        let key = ObjectIdentifier(item)
        let entry: Entry
        if let current = entries[key], current.item === item {
            entry = current
        } else {
            guard value != nil else { return }
            entry = Entry(item: item)
            entries[key] = entry
        }
        guard entry.values[id] != value else { return }
        entry.values[id] = value
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async {
            Self.scheduled = false
            Self.flush()
        }
    }

    private static func flush() {
        var values: [(item: HostedRowItem, values: [String: Value])] = []
        for (key, entry) in entries {
            guard let item = entry.item, !entry.values.isEmpty else {
                entries[key] = nil
                continue
            }
            values.append((item, entry.values))
        }
        handlers = handlers.filter { $0.owner != nil }
        for handler in handlers { handler.apply(values) }
    }
}

enum ChatLoomDrawnCountdown {
    struct Reading: Equatable {
        let text: String
        let live: Bool
    }

    private final class Entry {
        weak var item: HostedRowItem?
        let id: String
        let read: () -> Reading?
        var value: Reading

        init(item: HostedRowItem, id: String, value: Reading, read: @escaping () -> Reading?) {
            self.item = item
            self.id = id
            self.value = value
            self.read = read
        }
    }

    private static var entries: [ObjectIdentifier: Entry] = [:]
    private static var ticker: Foundation.Timer?

    static func watch(_ item: HostedRowItem, id: String, read: @escaping () -> Reading?) {
        guard let value = read() else { return }
        entries[ObjectIdentifier(item)] = Entry(item: item, id: id, value: value, read: read)
        guard value.live, ticker == nil else { return }
        let timer = Foundation.Timer(timeInterval: 1, repeats: true) { _ in
            Self.fire()
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private static func fire() {
        var live = false
        for (key, entry) in entries {
            guard let item = entry.item else {
                entries[key] = nil
                continue
            }
            if entry.value.live, let next = entry.read() {
                entry.value = next
                ChatLoomDrawnRowState.set(item, id: entry.id, value: .string(next.text))
            }
            live = live || entry.value.live
        }
        if !live {
            ticker?.invalidate()
            ticker = nil
        }
    }
}

final class ChatLoomDrawnRichPlayback: NSObject, APDelegate {
    static let shared = ChatLoomDrawnRichPlayback()
    static let limit = 128

    private final class Entry {
        weak var item: HostedRowItem?
        let stableId: ChatHistoryEntryId
        let resource: MediaResourceId
        var phase: Int
        let progress: Bool

        init(item: HostedRowItem, stableId: ChatHistoryEntryId, resource: MediaResourceId, phase: Int, progress: Bool) {
            self.item = item
            self.stableId = stableId
            self.resource = resource
            self.phase = phase
            self.progress = progress
        }
    }

    private enum BarPhase {
        case playing(since: CFTimeInterval)
        case paused(at: CFTimeInterval, from: [CGFloat])
    }

    private weak var player: APController?
    private var entries: [String: Entry] = [:]
    private var barPhases: [String: BarPhase] = [:]
    private var throttled = false

    deinit {
        player?.remove(listener: self)
    }

    private static func phase(_ state: APState?) -> Int {
        switch state {
        case nil, .stoped?: return 0
        case .waiting?: return 1
        case .playing?: return 2
        case .paused?: return 3
        case .fetching?: return 4
        }
    }

    private func attach(_ context: any AccountContextProtocol) {
        let current = ChatMediaUIHooks.shared.getAudioPlayer(context)
        guard current !== player else { return }
        player?.remove(listener: self)
        player = current
        current?.add(listener: self)
    }

    static func matches(_ song: APSongItem, stableId: ChatHistoryEntryId, resource: MediaResourceId?) -> Bool {
        guard song.entry.stableId == stableId else { return false }
        return resource == nil || resource == song.resource.id
    }

    private func current(_ stableId: ChatHistoryEntryId, resource: MediaResourceId) -> APState? {
        guard let song = player?.currentSong, Self.matches(song, stableId: stableId, resource: resource) else { return nil }
        return song.state
    }

    func state(_ message: Message, file: TelegramMediaFile, slot: String, item: HostedRowItem, context: any AccountContextProtocol, progress: Bool) -> APState? {
        attach(context)
        let stableId = message.chatStableId
        let resource = file.resource.id
        let state = current(stableId, resource: resource)
        let key = "\(ChatLoomDrawnRichMediaStatus.messageId(message)):\(slot)"
        if let entry = entries[key], entry.item === item, entry.resource == resource {
            entry.phase = Self.phase(state)
        } else {
            if entries.count >= Self.limit { entries = entries.filter { $0.value.item != nil } }
            if entries.count >= Self.limit { entries.removeAll() }
            entries[key] = Entry(item: item, stableId: stableId, resource: resource, phase: Self.phase(state), progress: progress)
        }
        return state
    }

    func bars(_ message: Message, slot: String, state: APState?) -> (mode: String, since: CGFloat, from: [CGFloat]?)? {
        let id = "\(ChatLoomDrawnRichMediaStatus.messageId(message)):\(slot)"
        let now = CACurrentMediaTime()
        if barPhases.count >= 256 { barPhases.removeAll() }
        switch state {
        case nil, .stoped?:
            barPhases[id] = nil
            return nil
        case .playing?:
            if case let .playing(since)? = barPhases[id] { return ("playing", CGFloat(since), nil) }
            barPhases[id] = .playing(since: now)
            return ("playing", CGFloat(now), nil)
        default:
            switch barPhases[id] {
            case let .playing(since)?:
                let from = (0 ..< 4).map { ChatLoomDrawnAudio.barScale(elapsed: now - since, duration: ChatLoomDrawnAudio.barDuration(stableId: message.stableId, index: $0)) }
                barPhases[id] = .paused(at: now, from: from)
                return ("paused", CGFloat(now), from)
            case let .paused(at, from)? where now - at < 0.25:
                return ("paused", CGFloat(at), from)
            default:
                return ("paused", 0, nil)
            }
        }
    }

    private func refresh() {
        var ticking = false
        for (key, entry) in entries {
            guard let item = entry.item else {
                entries[key] = nil
                continue
            }
            let state = current(entry.stableId, resource: entry.resource)
            let phase = Self.phase(state)
            if phase != entry.phase {
                entry.phase = phase
                ChatLoomDrawnRichStatus.invalidate(item)
            } else if entry.progress, phase == 2 || phase == 4 {
                ticking = true
            }
        }
        guard ticking, !throttled else { return }
        throttled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + ChatLoomDrawnRichStatus.progressInterval) { [weak self] in
            guard let self else { return }
            self.throttled = false
            for entry in self.entries.values where entry.progress && (entry.phase == 2 || entry.phase == 4) {
                if let item = entry.item { ChatLoomDrawnRichStatus.invalidate(item) }
            }
        }
    }

    func songDidChanged(song: APSongItem, for controller: APController, animated: Bool) { refresh() }
    func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) { refresh() }
    func songDidStartPlaying(song: APSongItem, for controller: APController, animated: Bool) { refresh() }
    func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) { refresh() }
    func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) {}
    func audioDidCompleteQueue(for controller: APController, animated: Bool) { refresh() }
}

enum ChatLoomDrawnRichMediaStatus {
    static let diameter: CGFloat = 40

    struct Radial {
        let state: String
        let progress: CGFloat
        var icon: CGImage? = nil
        var iconOffset: CGFloat = 0
    }

    static func radial(_ id: String, _ radial: Radial, frame: CGRect, background: NSColor, foreground: NSColor, cutout: Bool = false) -> ChatLoomDrawnElement {
        var element = ChatLoomDrawnElement.rect(id, frame, color: .clear)
        element.custom = "rsRadial"
        element.extra = [
            "st": .string(radial.state), "p": ChatLoomDrawnRecord.number(radial.progress),
            "ic": radial.icon.map { .string(ChatLoomDrawnGeneratedImages.name($0)) } ?? .null,
            "io": ChatLoomDrawnRecord.number(radial.iconOffset), "cut": .bool(cutout),
            "bg": ChatLoomDrawnRecord.color(background), "fg": ChatLoomDrawnRecord.color(foreground)
        ]
        return element
    }

    static func dark(_ id: String, _ radial: Radial, frame: CGRect) -> ChatLoomDrawnElement {
        self.radial(id, radial, frame: frame, background: .blackTransparent, foreground: .white)
    }

    static func activity(_ id: String, _ radial: Radial, frame: CGRect, presentation: ChatMediaPresentation) -> ChatLoomDrawnElement {
        self.radial(id, radial, frame: frame, background: presentation.activityBackground, foreground: presentation.activityForeground,
                    cutout: presentation.blendingMode == .clear)
    }

    static func text(_ id: String, _ string: String, at origin: CGPoint, color: NSColor, monospaced: Bool) -> ChatLoomDrawnElement {
        var element = ChatLoomDrawnElement.rect(id, CGRect(origin: origin, size: .zero), color: .clear)
        element.custom = "rsText"
        element.extra = ["s": .string(string), "tc": ChatLoomDrawnRecord.color(color), "mono": .bool(monospaced)]
        return element
    }

    static func fetching(_ status: MediaResourceStatus) -> Radial? {
        switch status {
        case let .Fetching(_, progress), let .Paused(progress):
            return Radial(state: "fetching", progress: CGFloat(progress))
        case .Remote:
            return Radial(state: "remote", progress: 0)
        case .Local:
            return nil
        }
    }

    static func messageId(_ message: Message) -> String {
        "\(message.id.peerId.toInt64())_\(message.id.namespace)_\(message.id.id)"
    }

    static func photoSnapshot(_ image: TelegramMediaImage, item: HostedRowItem, message: Message, slot: String, account: Account) -> ChatLoomDrawnRichSnapshot? {
        ChatLoomDrawnRichStatus.snapshot("photo:\(messageId(message)):\(slot)", item: item) {
            chatMessagePhotoStatus(account: account, photo: image) |> map { ChatLoomDrawnRichSnapshot($0) }
        }
    }

    static func addPhoto(_ image: TelegramMediaImage, message: Message, slot: String, frame: CGRect, id: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let item = chrome.rowItem, let context = chrome.rowContext, let snapshot = photoSnapshot(image, item: item, message: message, slot: slot, account: context.account),
              let radial = fetching(snapshot.status) else { return true }
        return chrome.element(dark(id, radial, frame: frame))
    }

    static func addHidden(_ media: Media, message: Message, slot: String, frame: CGRect, id: String, secret: Bool,
                          approximate: Bool, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let item = chrome.rowItem, let context = chrome.rowContext else { return false }
        let snapshot: ChatLoomDrawnRichSnapshot?
        if let image = media as? TelegramMediaImage {
            snapshot = ChatLoomDrawnRichStatus.snapshot("hidden:\(messageId(message)):\(slot)", item: item) {
                chatMessagePhotoStatus(account: context.account, photo: image, approximateSynchronousValue: approximate) |> map { ChatLoomDrawnRichSnapshot($0) }
            }
        } else if let file = media as? TelegramMediaFile {
            snapshot = ChatLoomDrawnRichStatus.snapshot("hidden:\(messageId(message)):\(slot)", item: item) {
                chatMessageFileStatus(context: context, message: message, file: file, approximateSynchronousValue: approximate) |> map { ChatLoomDrawnRichSnapshot($0) }
            }
        } else {
            return true
        }
        guard let status = snapshot?.status else { return true }
        let isImage = media is TelegramMediaImage
        let isVideo = (media as? TelegramMediaFile)?.isVideo == true
        let radial: Radial
        switch status {
        case let .Fetching(_, progress), let .Paused(progress):
            radial = Radial(state: "fetching", progress: CGFloat(progress))
        case .Remote:
            radial = Radial(state: "remote", progress: 0)
        case .Local:
            if isImage, !secret { return true }
            if secret {
                radial = Radial(state: "icon", progress: 0, icon: theme.icons.chatSecretThumb)
            } else if isVideo {
                radial = Radial(state: "play", progress: 0)
            } else {
                radial = Radial(state: "none", progress: 0)
            }
        }
        return chrome.element(dark(id, radial, frame: frame))
    }

    static func fileSignal(_ file: TelegramMediaFile, message: Message, context: any AccountContextProtocol, approximate: Bool, archives: Bool) -> Signal<ChatLoomDrawnRichSnapshot, NoError> {
        return combineLatest(fileStatusSignal(file, message: message, context: context, approximate: approximate, archives: archives), fileNeedsManualSave(file, postbox: context.account.postbox))
            |> map { snapshot, needsSave in snapshot.withNeedsSave(needsSave) }
    }

    private static func fileStatusSignal(_ file: TelegramMediaFile, message: Message, context: any AccountContextProtocol, approximate: Bool, archives: Bool) -> Signal<ChatLoomDrawnRichSnapshot, NoError> {
        var archive: Signal<ArchiveStatus?, NoError> = .single(nil)
        if archives, let resource = file.resource as? LocalFileArchiveMediaResource {
            archive = archiver.archive(.resource(resource)) |> map { Optional($0) }
        }
        if message.flags.contains(.Unsent) && !message.flags.contains(.Failed) {
            return combineLatest(chatMessageFileStatus(context: context, message: message, file: file), context.account.pendingMessageManager.pendingMessageStatus(message.id), archive)
                |> map { status, pending, archive -> ChatLoomDrawnRichSnapshot in
                    if let archive, case let .progress(progress) = archive {
                        return ChatLoomDrawnRichSnapshot(.Fetching(isActive: true, progress: Float(progress)), archive: archive)
                    }
                    if let pending = pending.0 {
                        return ChatLoomDrawnRichSnapshot(.Fetching(isActive: true, progress: pending.progress.progress), archive: archive)
                    }
                    return ChatLoomDrawnRichSnapshot(status, archive: archive)
                }
        }
        return combineLatest(chatMessageFileStatus(context: context, message: message, file: file, approximateSynchronousValue: approximate), archive)
            |> map { status, archive -> ChatLoomDrawnRichSnapshot in
                if let archive, case let .progress(progress) = archive {
                    return ChatLoomDrawnRichSnapshot(.Fetching(isActive: true, progress: Float(progress)), archive: archive)
                }
                return ChatLoomDrawnRichSnapshot(status, archive: archive)
            }
    }

    static func archiveText(_ status: MediaResourceStatus, archive: ArchiveStatus) -> String? {
        switch archive {
        case let .progress(progress):
            guard case .Fetching = status else { return nil }
            return progress == 0 ? L.message.statusArchivePreparing : L.message.statusArchiving1("\(Int(progress * 100))%")
        case .none, .waiting:
            return L.message.statusArchivePreparing
        case .done, .fail:
            return nil
        }
    }

    static func addFile(_ file: TelegramMediaFile, parameters: ChatFileLayoutParameters, message: Message, slot: String, rect: CGRect, top: CGFloat,
                        id: String, approximate: Bool, canSave: Bool = false, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let item = chrome.rowItem, let context = chrome.rowContext else { return false }
        let archives = file.resource is LocalFileArchiveMediaResource
        guard let snapshot = ChatLoomDrawnRichStatus.snapshot("file:\(messageId(message)):\(slot):\(file.resource.id.stringRepresentation)", item: item, signal: {
            fileSignal(file, message: message, context: context, approximate: approximate, archives: archives)
        }) else { return true }
        let status = snapshot.status
        let presentation = parameters.presentation
        let hasThumb = !file.previewRepresentations.isEmpty
        let leftInset: CGFloat = hasThumb ? 80 : 50
        let center = top + floorToScreenPixels(System.backingScale, (rect.height - top) / 2)
        let action = CGPoint(x: rect.minX + leftInset, y: rect.minY + (hasThumb ? center + 2 : top + 20))
        if let archive = snapshot.archive, let text = archiveText(status, archive: archive) {
            guard chrome.element(self.text("\(id).at", text, at: action, color: presentation.grayText, monospaced: false)) else { return false }
        } else if case .Local = status, snapshot.archive != nil {
            guard chrome.element(self.text("\(id).at", L.message.statusArchived, at: action, color: presentation.grayText, monospaced: false)) else { return false }
        } else {
            switch status {
            case let .Fetching(_, progress), let .Paused(progress):
                let text: String
                if message.flags.contains(.Unsent) && !message.flags.contains(.Failed) {
                    text = L.messages.fileStateFetchingOut2("\(Int(progress * 100.0))%")
                } else {
                    let current = String.prettySized(with: Int(Float(file.elapsedSize) * progress), removeToken: false, forceDecimal: true)
                    text = "\(current) / \(String.prettySized(with: file.elapsedSize))"
                }
                guard chrome.element(self.text("\(id).at", text, at: action, color: presentation.grayText, monospaced: true)) else { return false }
            case .Local:
                if canSave && snapshot.needsSave && !parameters.isCopyProtected {
                    guard chrome.add("\(id).as", parameters.saveLayout, at: action) != nil else { return false }
                } else {
                    guard chrome.add("\(id).af", parameters.finderLayout, at: action) != nil else { return false }
                }
            case .Remote:
                guard chrome.add("\(id).ad", parameters.downloadLayout, at: action) != nil else { return false }
            }
        }
        if hasThumb {
            guard let radial = fetching(status) else { return true }
            return chrome.element(dark("\(id).tp", radial, frame: CGRect(x: rect.minX + 15, y: rect.minY + top + 15, width: diameter, height: diameter)))
        }
        let radial: Radial
        switch status {
        case let .Fetching(_, progress), let .Paused(progress):
            radial = Radial(state: "fetching", progress: CGFloat(max(progress, 0.1)))
        case .Local:
            radial = Radial(state: "icon", progress: 0, icon: presentation.fileThumb)
        case .Remote:
            radial = Radial(state: "remote", progress: 0)
        }
        return chrome.element(activity("\(id).fp", radial, frame: CGRect(x: rect.minX, y: rect.minY + top, width: diameter, height: diameter), presentation: presentation))
    }

    static func addMusic(_ file: TelegramMediaFile, parameters: ChatMediaMusicLayoutParameters, message: Message, slot: String, cover: CGRect,
                         id: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let item = chrome.rowItem, let context = chrome.rowContext else { return false }
        let snapshot = ChatLoomDrawnRichStatus.snapshot("music:\(messageId(message)):\(slot)", item: item) {
            guard let fetchManager = accountFetchManager(for: context) else { return .single(ChatLoomDrawnRichSnapshot(.Local)) }
            return chatMusicFetchStatus(fetchManager: fetchManager, message: message, file: file) |> map { ChatLoomDrawnRichSnapshot($0) }
        }
        let playback = ChatLoomDrawnRichPlayback.shared
        let state = playback.state(message, file: file, slot: slot, item: item, context: context, progress: false)
        let bars = playback.bars(message, slot: slot, state: state)
        var progress: Radial?
        switch snapshot?.status {
        case let .Fetching(_, value)?, let .Paused(value)?:
            if bars == nil || (message.flags.contains(.Unsent) && !message.flags.contains(.Failed)) {
                progress = Radial(state: "fetching", progress: CGFloat(value))
            }
        default:
            break
        }
        if let progress {
            return chrome.element(activity("\(id).mp", progress, frame: cover, presentation: parameters.presentation))
        }
        guard let bars else { return true }
        var element = ChatLoomDrawnElement.rect("\(id).mb", cover, color: .clear)
        element.custom = "rsBars"
        element.extra = [
            "ba": .record(LoomRecord([
                "bd": .list((0 ..< 4).map { ChatLoomDrawnRecord.number(ChatLoomDrawnAudio.barDuration(stableId: message.stableId, index: $0)) }),
                "bc": ChatLoomDrawnRecord.color(NSColor.black.withAlphaComponent(0.5))
            ])),
            "bv": .record(LoomRecord([
                "bars": .string(bars.mode), "bs": ChatLoomDrawnRecord.number(bars.since),
                "bf": bars.from.map { .list($0.map(ChatLoomDrawnRecord.number)) } ?? .null
            ]))
        ]
        return chrome.element(element)
    }

    static func voiceStatus(_ message: Message, item: HostedRowItem, slot: String, context: any AccountContextProtocol) -> MediaResourceStatus {
        if message.flags.contains(.Unsent) && !message.flags.contains(.Failed) {
            let snapshot = ChatLoomDrawnRichStatus.snapshot("voice:\(messageId(message)):\(slot)", item: item) {
                context.account.pendingMessageManager.pendingMessageStatus(message.id) |> map { pending -> ChatLoomDrawnRichSnapshot in
                    if let pending = pending.0 {
                        return ChatLoomDrawnRichSnapshot(.Fetching(isActive: true, progress: pending.progress.progress))
                    }
                    return ChatLoomDrawnRichSnapshot(.Local)
                }
            }
            return snapshot?.status ?? .Local
        }
        return message.flags.isSending ? .Fetching(isActive: true, progress: 0) : .Local
    }

    static func addVoice(_ file: TelegramMediaFile, parameters: ChatMediaVoiceLayoutParameters, message: Message, slot: String, rect: CGRect,
                         id: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let item = chrome.rowItem, let context = chrome.rowContext else { return false }
        let presentation = parameters.presentation
        let scale = System.backingScale
        let wave = ChatLoomDrawnWebpageMedia.voiceWaveformFrame(parameters).offsetBy(dx: rect.minX, dy: rect.minY)
        guard ChatLoomDrawnChrome.valid(wave),
              let base = ChatLoomDrawnWebpageMedia.waveformImage(parameters.waveform, width: wave.width, color: presentation.grayText.withAlphaComponent(0.4), scale: scale),
              let fill = ChatLoomDrawnWebpageMedia.waveformImage(parameters.waveform, width: wave.width, color: presentation.waveformForeground, scale: scale) else { return false }
        let state = ChatLoomDrawnRichPlayback.shared.state(message, file: file, slot: slot, item: item, context: context, progress: true)
        var current = message.consumableContent?.consumed != true
        var width = wave.width
        var elapsed: TimeInterval?
        var playing = false
        switch state {
        case let .playing(time, _, progress)?:
            playing = true
            current = true
            width = floorToScreenPixels(scale, wave.width * CGFloat(progress))
            elapsed = time
        case let .paused(time, _, progress)?:
            current = true
            width = floorToScreenPixels(scale, wave.width * CGFloat(progress))
            elapsed = time
        case let .fetching(progress)?:
            current = true
            width = floorToScreenPixels(scale, wave.width * CGFloat(progress))
        case .stoped?, .waiting?, nil:
            break
        }
        var element = ChatLoomDrawnElement.rect("\(id).wave", wave, color: .clear)
        element.custom = "rsWave"
        element.extra = [
            "wa": .record(LoomRecord([
                "wb": .string(ChatLoomDrawnGeneratedImages.name(base)), "wf": .string(ChatLoomDrawnGeneratedImages.name(fill)),
                "ww": ChatLoomDrawnRecord.number(wave.width), "wh": ChatLoomDrawnRecord.number(wave.height)
            ])),
            "wv": .record(LoomRecord(["cur": .bool(current), "w": ChatLoomDrawnRecord.number(width)]))
        ]
        guard chrome.element(element) else { return false }
        chrome.anchor(ChatLoomDrawnScrub.voice(slot), wave)
        let duration = elapsed.map { parameters.duration(for: $0) } ?? parameters.durationLayout
        duration.measure(width: rect.width - ChatLoomDrawnWebpageMedia.voiceLeftInset)
        let center = floorToScreenPixels(scale, diameter / 2.0)
        guard let label = chrome.add("\(id).vd", duration, at: CGPoint(x: rect.minX + ChatLoomDrawnWebpageMedia.voiceLeftInset, y: rect.minY + center + 2),
                                     morph: true) else { return false }
        if message.consumableContent?.consumed == false {
            let unread = CGRect(x: label.maxX + 3, y: wave.maxY + 10, width: 5, height: 5)
            guard chrome.element(.circle("\(id).unread", unread, color: presentation.activityBackground)) else { return false }
        }
        let status = voiceStatus(message, item: item, slot: slot, context: context)
        let radial: Radial
        switch status {
        case let .Fetching(_, progress), let .Paused(progress):
            radial = Radial(state: "fetching", progress: CGFloat(progress))
        case .Remote:
            radial = Radial(state: "remote", progress: 0)
        case .Local:
            radial = Radial(state: "icon", progress: 0, icon: playing ? presentation.pauseThumb : presentation.playThumb, iconOffset: playing ? 0 : 1)
        }
        let control = CGRect(x: rect.minX, y: rect.minY, width: diameter, height: diameter)
        guard chrome.element(activity("\(id).vp", radial, frame: control, presentation: presentation)) else { return false }
        if message.autoclearTimeout != nil, message.id.namespace == Namespaces.Message.Cloud, status == .Local,
           ChatLoomDrawnRichActions.status(file, parent: message, context: context) == .Local {
            let icon = ChatLoomDrawnAudio.singleTimeBadge(foreground: presentation.activityForeground, background: presentation.activityBackground, blendMode: presentation.blendingMode)
            let frame = CGRect(x: control.maxX - 15, y: wave.maxY + 2, width: 20, height: 20)
            return chrome.element(ChatLoomDrawnGeneratedImages.element("\(id).once", icon, frame))
        }
        return true
    }

    static func modelControl(file: TelegramMediaFile, message: Message, parameters: ChatMediaLayoutParameters?, context: any AccountContextProtocol) -> LoomNativeControl? {
        let presentation = parameters?.presentation ?? .Empty
        let restricted = (parameters as? ChatFileLayoutParameters)?.isCopyProtected == true || message.containsSecretMedia || message.isCopyProtected()
        let fetch = ChatLoomDrawnRichFetch()
        return ChatLoomModelPreview(context: context, message: message, file: file, presentation: presentation, restricted: restricted, fetch: {
            fetch.disposable.set(messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: .init(message), file: file, userInitiated: true).start())
        }, fallback: {})
    }
}

final class ChatLoomDrawnRichFetch {
    let disposable = MetaDisposable()

    deinit {
        disposable.dispose()
    }
}
