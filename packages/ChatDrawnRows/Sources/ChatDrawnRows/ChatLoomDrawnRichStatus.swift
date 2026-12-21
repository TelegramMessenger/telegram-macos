import Cocoa
import ChatCore
import TelegramHelpers
import TelegramMedia
import ChatModeTypes
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import HostedRows
import LoomAppKit; import Colors; import FoundationUtils

public struct ChatLoomDrawnRichSnapshot: Equatable {
    public let status: MediaResourceStatus
    public let archive: ArchiveStatus?

    public init(_ status: MediaResourceStatus, archive: ArchiveStatus? = nil) {
        self.status = status
        self.archive = archive
    }
}

public enum ChatLoomDrawnRichStatus {
    public struct Local {
        public let id: String
        public let value: (ChatLoomDrawnRichSnapshot) -> Value?

        public init(id: String, value: @escaping (ChatLoomDrawnRichSnapshot) -> Value?) {
            self.id = id
            self.value = value
        }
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

    public static let limit = 256
    public static let progressInterval: TimeInterval = 0.25

    private static var watches: [String: Watch] = [:]
    private static var order: [String] = []
    private static var throttled: Set<String> = []
    private static var pending: [ObjectIdentifier: Weak<HostedRowItem>] = [:]
    private static var scheduled = false

    public static func snapshot(_ id: String, item: HostedRowItem, local: Local? = nil, updatesVideoProgress: Bool = false,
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

    public static func phase(_ status: MediaResourceStatus?) -> Int {
        ChatLoomVisualStore.phase(status)
    }

    public static func phase(_ archive: ArchiveStatus?) -> Int {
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

    public static func invalidate(_ item: HostedRowItem) {
        pending[ObjectIdentifier(item)] = Weak(item)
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

public enum ChatLoomDrawnRowState {
    public static let stateName = "ticks"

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

    public static func register(_ owner: AnyObject, _ apply: @escaping ([(item: HostedRowItem, values: [String: Value])]) -> Void) {
        handlers = handlers.filter { $0.owner != nil && $0.owner !== owner }
        handlers.append(Handler(owner: owner, apply: apply))
    }

    public static func set(_ item: HostedRowItem, id: String, value: Value?) {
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

public enum ChatLoomDrawnCountdown {
    public struct Reading: Equatable {
        public let text: String
        public let live: Bool

        public init(text: String, live: Bool) {
            self.text = text
            self.live = live
        }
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

    public static func watch(_ item: HostedRowItem, id: String, read: @escaping () -> Reading?) {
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

struct ChatLoomDrawnBarPhases<Key: Hashable> {
    private enum Phase {
        case playing(since: CFTimeInterval)
        case paused(at: CFTimeInterval, from: [CGFloat])
    }

    private var phases: [Key: Phase] = [:]

    mutating func trim(limit: Int) {
        if phases.count >= limit { phases.removeAll() }
    }

    mutating func update(_ key: Key, state: APState?, stableId: UInt32) -> (mode: String, since: CGFloat?, from: [CGFloat]?)? {
        let now = CACurrentMediaTime()
        switch state {
        case nil, .stoped?:
            phases[key] = nil
            return nil
        case .playing?:
            if case let .playing(since)? = phases[key] { return ("playing", CGFloat(since), nil) }
            phases[key] = .playing(since: now)
            return ("playing", CGFloat(now), nil)
        default:
            switch phases[key] {
            case let .playing(since)?:
                let from = (0 ..< 4).map { ChatLoomDrawnAudio.barScale(elapsed: now - since, duration: ChatLoomDrawnAudio.barDuration(stableId: stableId, index: $0)) }
                phases[key] = .paused(at: now, from: from)
                return ("paused", CGFloat(now), from)
            case let .paused(at, from)? where now - at < 0.25:
                return ("paused", CGFloat(at), from)
            default:
                return ("paused", nil, nil)
            }
        }
    }
}

public final class ChatLoomDrawnRichPlayback: NSObject, APDelegate {
    public static let shared = ChatLoomDrawnRichPlayback()
    public static let limit = 128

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

    private weak var player: APController?
    private var entries: [String: Entry] = [:]
    private var barPhases = ChatLoomDrawnBarPhases<String>()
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

    public static func matches(_ song: APSongItem, stableId: ChatHistoryEntryId, resource: MediaResourceId?) -> Bool {
        let same = switch (song.entry.stableId, stableId) { case let (.message(l), .message(r)): l.stableId == r.stableId; case let (.id(l), .maybeId(r)): l == r; default: false }
        return same && (resource == nil || resource == song.resource.id)
    }

    private func current(_ stableId: ChatHistoryEntryId, resource: MediaResourceId) -> APState? {
        guard let song = player?.currentSong, Self.matches(song, stableId: stableId, resource: resource) else { return nil }
        return song.state
    }

    public func state(_ message: Message, file: TelegramMediaFile, slot: String, item: HostedRowItem, context: any AccountContextProtocol, progress: Bool) -> APState? {
        attach(context)
        let stableId = message.chatStableId
        let resource = file.resource.id
        let state = current(stableId, resource: resource)
        let key = "\(ChatLoomDrawnWebpage.messageToken(message)):\(slot)"
        if let entry = entries[key], entry.item === item, entry.resource == resource {
            entry.phase = Self.phase(state)
        } else {
            if entries.count >= Self.limit { entries = entries.filter { $0.value.item != nil } }
            if entries.count >= Self.limit { entries.removeAll() }
            entries[key] = Entry(item: item, stableId: stableId, resource: resource, phase: Self.phase(state), progress: progress)
        }
        return state
    }

    func bars(_ message: Message, slot: String, state: APState?) -> (mode: String, since: CGFloat?, from: [CGFloat]?)? {
        barPhases.trim(limit: 256)
        return barPhases.update("\(ChatLoomDrawnWebpage.messageToken(message)):\(slot)", state: state, stableId: message.stableId)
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

    public func songDidChanged(song: APSongItem, for controller: APController, animated: Bool) { refresh() }
    public func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) { refresh() }
    public func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) { refresh() }
    public func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) {}
    public func audioDidCompleteQueue(for controller: APController, animated: Bool) { refresh() }
}

public enum ChatLoomDrawnRichMediaStatus {
    public static let diameter: CGFloat = 40

    public struct Radial {
        public let state: String
        public let progress: CGFloat
        public let icon: CGImage?
        public let iconOffset: CGFloat

        public init(state: String, progress: CGFloat, icon: CGImage? = nil, iconOffset: CGFloat = 0) {
            self.state = state
            self.progress = progress
            self.icon = icon
            self.iconOffset = iconOffset
        }
    }

    public static func radial(_ id: String, _ radial: Radial, frame: CGRect, background: NSColor, foreground: NSColor, cutout: Bool = false) -> ChatLoomDrawnElement {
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

    public static func dark(_ id: String, _ radial: Radial, frame: CGRect) -> ChatLoomDrawnElement {
        self.radial(id, radial, frame: frame, background: .blackTransparent, foreground: .white)
    }

    public static func activity(_ id: String, _ radial: Radial, frame: CGRect, presentation: ChatMediaPresentation) -> ChatLoomDrawnElement {
        self.radial(id, radial, frame: frame, background: presentation.activityBackground, foreground: presentation.activityForeground,
                    cutout: presentation.blendingMode == .clear)
    }

    public static func fetching(_ status: MediaResourceStatus, minimum: Float = 0) -> Radial? {
        switch status {
        case let .Fetching(_, progress), let .Paused(progress):
            return Radial(state: "fetching", progress: CGFloat(max(progress, minimum)))
        case .Remote:
            return Radial(state: "remote", progress: 0)
        case .Local:
            return nil
        }
    }

    public static func photoSnapshot(_ image: TelegramMediaImage, item: HostedRowItem, message: Message, slot: String, account: Account) -> ChatLoomDrawnRichSnapshot? {
        ChatLoomDrawnRichStatus.snapshot("photo:\(ChatLoomDrawnWebpage.messageToken(message)):\(slot)", item: item) {
            chatMessagePhotoStatus(account: account, photo: image) |> map { ChatLoomDrawnRichSnapshot($0) }
        }
    }

    public static func addPhoto(_ image: TelegramMediaImage, message: Message, slot: String, frame: CGRect, id: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let item = chrome.rowItem, let context = chrome.rowContext, let snapshot = photoSnapshot(image, item: item, message: message, slot: slot, account: context.account),
              let radial = fetching(snapshot.status) else { return true }
        return chrome.element(dark(id, radial, frame: frame))
    }

    public static func addHidden(_ media: Media, message: Message, slot: String, frame: CGRect, id: String, secret: Bool,
                          approximate: Bool, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let item = chrome.rowItem, let context = chrome.rowContext else { return false }
        let snapshot: ChatLoomDrawnRichSnapshot?
        if let image = media as? TelegramMediaImage {
            snapshot = ChatLoomDrawnRichStatus.snapshot("hidden:\(ChatLoomDrawnWebpage.messageToken(message)):\(slot)", item: item) {
                chatMessagePhotoStatus(account: context.account, photo: image, approximateSynchronousValue: approximate) |> map { ChatLoomDrawnRichSnapshot($0) }
            }
        } else if let file = media as? TelegramMediaFile {
            snapshot = ChatLoomDrawnRichStatus.snapshot("hidden:\(ChatLoomDrawnWebpage.messageToken(message)):\(slot)", item: item) {
                chatMessageFileStatus(context: context, message: message, file: file, approximateSynchronousValue: approximate) |> map { ChatLoomDrawnRichSnapshot($0) }
            }
        } else {
            return true
        }
        guard let status = snapshot?.status else { return true }
        let radial: Radial
        if let transfer = fetching(status) {
            radial = transfer
        } else if media is TelegramMediaImage, !secret {
            return true
        } else if secret {
            radial = Radial(state: "icon", progress: 0, icon: theme.icons[.chatSecretThumb])
        } else {
            let isVideo = (media as? TelegramMediaFile)?.isVideo == true
            radial = Radial(state: isVideo ? "play" : "none", progress: 0)
        }
        return chrome.element(dark(id, radial, frame: frame))
    }

    public static func fileSignal(_ file: TelegramMediaFile, message: Message, context: any AccountContextProtocol, approximate: Bool, archives: Bool) -> Signal<ChatLoomDrawnRichSnapshot, NoError> {
        let status = chatMessageFileStatus(context: context, message: message, file: file,
                                           approximateSynchronousValue: approximate && !ChatLoomDrawnRichActions.isPending(message))
        return fileStatus(status, message: message, context: context, archive: archives ? file.resource as? LocalFileArchiveMediaResource : nil)
    }

    static func fileStatus(_ status: Signal<MediaResourceStatus, NoError>, message: Message, context: any AccountContextProtocol,
                           archive: LocalFileArchiveMediaResource?, voice: Bool = false) -> Signal<ChatLoomDrawnRichSnapshot, NoError> {
        var transfer = status
        if ChatLoomDrawnRichActions.isPending(message) {
            transfer = combineLatest(status, context.account.pendingMessageManager.pendingMessageStatus(message.id)) |> map { status, pending in
                if let progress = pending.0?.progress.progress { return .Fetching(isActive: true, progress: progress) }
                return voice && message.flags.isSending ? .Fetching(isActive: true, progress: 0) : status
            }
        }
        guard let archive else { return transfer |> map { ChatLoomDrawnRichSnapshot($0) } }
        return combineLatest(transfer, archiver.archive(.resource(archive))) |> map { status, archive in
            if case let .progress(progress) = archive {
                return ChatLoomDrawnRichSnapshot(.Fetching(isActive: true, progress: Float(progress)), archive: archive)
            }
            return ChatLoomDrawnRichSnapshot(status, archive: archive)
        }
    }

    static func fileText(_ id: String, file: TelegramMediaFile, status: MediaResourceStatus, archive: ArchiveStatus?, message: Message,
                         at origin: CGPoint, color: NSColor) -> ChatLoomDrawnElement {
        var element = ChatLoomDrawnElement.rect(id, CGRect(origin: origin, size: .zero), color: .clear)
        element.custom = "rsFileText"
        element.extra = [
            "transfer": ChatLoomDrawnAudioLive.transferFacts(status, message: message), "archive": ChatLoomDrawnAudioLive.archiveFacts(archive),
            "size": .double(Double(file.elapsedSize)), "tc": ChatLoomDrawnRecord.color(color)
        ]
        return element
    }

    public static func addFile(_ file: TelegramMediaFile, parameters: ChatFileLayoutParameters, message: Message, slot: String, rect: CGRect, top: CGFloat,
                        id: String, approximate: Bool, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let item = chrome.rowItem, let context = chrome.rowContext else { return false }
        let archives = file.resource is LocalFileArchiveMediaResource
        guard let snapshot = ChatLoomDrawnRichStatus.snapshot("file:\(ChatLoomDrawnWebpage.messageToken(message)):\(slot)", item: item, signal: {
            fileSignal(file, message: message, context: context, approximate: approximate, archives: archives)
        }) else { return true }
        let status = snapshot.status
        let presentation = parameters.presentation
        let hasThumb = !file.previewRepresentations.isEmpty
        let leftInset: CGFloat = hasThumb ? 80 : 50
        let center = top + floorToScreenPixels(System.backingScale, (rect.height - top) / 2)
        let action = CGPoint(x: rect.minX + leftInset, y: rect.minY + (hasThumb ? center + 2 : top + 20))
        let textual: Bool
        switch (status, snapshot.archive) {
        case (.Fetching, _), (.Paused, _), (.Local, _?), (_, .none?), (_, .waiting?): textual = true
        case (.Local, nil), (.Remote, _): textual = false
        }
        if textual {
            let element = fileText("\(id).at", file: file, status: status, archive: snapshot.archive, message: message, at: action, color: presentation.grayText)
            guard chrome.element(element) else { return false }
        } else if case .Local = status {
            guard let label = parameters.finderLabel, chrome.add("\(id).af", label, at: action) != nil else { return false }
        } else {
            guard let label = parameters.downloadLabel, chrome.add("\(id).ad", label, at: action) != nil else { return false }
        }
        if hasThumb {
            guard let radial = fetching(status) else { return true }
            return chrome.element(dark("\(id).tp", radial, frame: CGRect(x: rect.minX + 15, y: rect.minY + top + 15, width: diameter, height: diameter)))
        }
        let radial = fetching(status, minimum: 0.1) ?? Radial(state: "icon", progress: 0, icon: presentation.fileThumb)
        return chrome.element(activity("\(id).fp", radial, frame: CGRect(x: rect.minX, y: rect.minY + top, width: diameter, height: diameter), presentation: presentation))
    }

    public static func addMusic(_ file: TelegramMediaFile, parameters: ChatMediaMusicLayoutParameters, message: Message, slot: String, cover: CGRect,
                         id: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let item = chrome.rowItem, let context = chrome.rowContext else { return false }
        let snapshot = ChatLoomDrawnRichStatus.snapshot("music:\(ChatLoomDrawnWebpage.messageToken(message)):\(slot)", item: item) {
            guard let fetchManager = accountFetchManager(for: context) else { return .single(ChatLoomDrawnRichSnapshot(.Local)) }
            return ChatDrawnRowsHooks.shared.musicFetchStatus(fetchManager, message, file) |> map { ChatLoomDrawnRichSnapshot($0) }
        }
        let playback = ChatLoomDrawnRichPlayback.shared
        let state = playback.state(message, file: file, slot: slot, item: item, context: context, progress: false)
        let bars = playback.bars(message, slot: slot, state: state)
        var progress: Radial?
        switch snapshot?.status {
        case let .Fetching(_, value)?, let .Paused(value)?:
            if bars == nil || (ChatLoomDrawnRichActions.isPending(message)) {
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
                "bars": .string(bars.mode), "bs": ChatLoomDrawnRecord.number(bars.since ?? 0),
                "bf": bars.from.map { .list($0.map(ChatLoomDrawnRecord.number)) } ?? .null
            ]))
        ]
        return chrome.element(element)
    }

    public static func voiceStatus(_ message: Message, item: HostedRowItem, slot: String, context: any AccountContextProtocol) -> MediaResourceStatus {
        if ChatLoomDrawnRichActions.isPending(message) {
            let snapshot = ChatLoomDrawnRichStatus.snapshot("voice:\(ChatLoomDrawnWebpage.messageToken(message)):\(slot)", item: item) {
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

    public static func addVoice(_ file: TelegramMediaFile, parameters: ChatMediaVoiceLayoutParameters, message: Message, slot: String, rect: CGRect,
                         id: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let item = chrome.rowItem, let context = chrome.rowContext else { return false }
        let presentation = parameters.presentation
        let scale = System.backingScale
        let wave = ChatLoomDrawnWebpageMedia.voiceWaveformFrame(parameters).offsetBy(dx: rect.minX, dy: rect.minY)
        guard ChatLoomDrawnChrome.valid(wave) else { return false }
        let state = ChatLoomDrawnRichPlayback.shared.state(message, file: file, slot: slot, item: item, context: context, progress: true)
        let playback = ChatLoomDrawnAudioLive.voiceFacts(state, width: wave.width, scale: scale, message: message)
        let playing = playback["state"]?.asString == "playing"
        let levels = parameters.waveform.map(ChatLoomDrawnAudioImages.waveformLevels)
        var element = ChatLoomDrawnElement.rect("\(id).wave", wave, color: .clear)
        element.custom = "rsWave"
        element.extra = [
            "wa": .record(LoomRecord([
                "wp": levels.map { .list($0.samples.map { .double(Double($0)) }) } ?? .null,
                "wm": .double(Double(levels?.maximum ?? 0)),
                "gc": ChatLoomDrawnRecord.color(presentation.grayText),
                "wfc": ChatLoomDrawnRecord.color(presentation.waveformForeground),
                "wbc": ChatLoomDrawnRecord.color(presentation.waveformBackground),
                "ww": ChatLoomDrawnRecord.number(wave.width), "wh": ChatLoomDrawnRecord.number(wave.height)
            ])),
            "playback": .record(playback)
        ]
        guard chrome.element(element) else { return false }
        chrome.anchor(ChatLoomDrawnScrub.voice(slot), wave)
        let durationWidth = rect.width - ChatLoomDrawnWebpageMedia.voiceLeftInset
        let duration = playback["time"]?.asFiniteDouble.map { parameters.elapsedLabel($0, width: durationWidth) } ?? parameters.durationLabel(width: durationWidth)
        let center = floorToScreenPixels(scale, diameter / 2.0)
        guard let label = chrome.add("\(id).vd", duration, at: CGPoint(x: rect.minX + ChatLoomDrawnWebpageMedia.voiceLeftInset, y: rect.minY + center + 2),
                                     morph: true) else { return false }
        if message.consumableContent?.consumed == false {
            let unread = CGRect(x: label.maxX + 3, y: wave.maxY + 10, width: 5, height: 5)
            guard chrome.element(.circle("\(id).unread", unread, color: presentation.activityBackground)) else { return false }
        }
        let status = voiceStatus(message, item: item, slot: slot, context: context)
        let radial = fetching(status) ?? Radial(state: "icon", progress: 0, icon: playing ? presentation.pauseThumb : presentation.playThumb, iconOffset: playing ? 0 : 1)
        let control = CGRect(x: rect.minX, y: rect.minY, width: diameter, height: diameter)
        guard chrome.element(activity("\(id).vp", radial, frame: control, presentation: presentation)) else { return false }
        if message.autoclearTimeout != nil, message.id.namespace == Namespaces.Message.Cloud, status == .Local,
           ChatLoomDrawnRichActions.status(file, parent: message, context: context) == .Local {
            let frame = CGRect(x: control.maxX - 15, y: wave.maxY + 2, width: 20, height: 20)
            var badge = ChatLoomDrawnElement.rect("\(id).once", frame, color: .clear)
            badge.custom = "rsOnce"
            badge.extra = ["bg": ChatLoomDrawnRecord.color(presentation.activityBackground), "fg": ChatLoomDrawnRecord.color(presentation.activityForeground), "cut": .bool(presentation.blendingMode == .clear)]
            return chrome.element(badge)
        }
        return true
    }

    public static func modelControl(file: TelegramMediaFile, message: Message, parameters: ChatMediaLayoutParameters?, context: any AccountContextProtocol) -> LoomNativeControl? {
        let presentation = parameters?.presentation ?? .Empty
        let restricted = (parameters as? ChatFileLayoutParameters)?.isCopyProtected == true || message.containsSecretMedia || message.isCopyProtected()
        let fetch = ChatLoomDrawnRichFetch()
        return ChatLoomModelPreview(context: context, file: file, presentation: presentation, restricted: restricted, fetch: {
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
