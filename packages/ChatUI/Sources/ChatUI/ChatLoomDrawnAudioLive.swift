import Cocoa
import ArchiveUtils
import AudioPlayerCore
import ChatHistoryModel
import ChatModeTypes
import CoreMedia
import DocumentXPC
import FetchManager
import InAppSettings
import LocalAnimations
import Localization
import LoomCore
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import FoundationUtils
import ColorPalette
import TGUIKit

final class ChatLoomDrawnAudioLive: NSObject, APDelegate {
    static let prefix = "chataudio:"
    static let tapEvent = "chatAudio"
    static let scrubEvent = "chatAudioScrub"
    static let stateName = "live"
    private static var associationKey = 0
    private static let owners = NSMapTable<AnyObject, ChatLoomDrawnAudioLive>.weakToWeakObjects()

    enum RoundDownloadProgress: Equatable {
        case absent
        case visible
        case completing(CFTimeInterval)

        static let fadeDuration: Double = 0.25

        var completionTime: CFTimeInterval? {
            guard case let .completing(time) = self else { return nil }
            return time
        }

        mutating func update(_ status: MediaResourceStatus, at time: CFTimeInterval) -> Bool {
            guard status == .Local else {
                self = .visible
                return false
            }
            guard self == .visible else { return false }
            self = .completing(time)
            return true
        }

        mutating func finish(_ time: CFTimeInterval) -> Bool {
            guard self == .completing(time) else { return false }
            self = .absent
            return true
        }
    }

    private final class Tracked {
        let id: String
        let key: Int
        let prefix: String
        let kind: ChatLoomDrawnAudio.Kind
        let parameters: ChatMediaLayoutParameters
        weak var item: ChatHistoryMessageRow?
        let message: Message
        let file: TelegramMediaFile
        let status = MetaDisposable()
        let fetch = MetaDisposable()
        let open = MetaDisposable()
        var roundDownloadProgress = RoundDownloadProgress.absent

        init(id: String, key: Int, prefix: String, kind: ChatLoomDrawnAudio.Kind, item: ChatHistoryMessageRow, parameters: ChatMediaLayoutParameters, message: Message, file: TelegramMediaFile) {
            self.id = id
            self.parameters = parameters
            self.key = key
            self.prefix = prefix
            self.kind = kind
            self.item = item
            self.message = message
            self.file = file
        }

        deinit {
            status.dispose()
            fetch.dispose()
            open.dispose()
        }
    }

    private struct TranscriptHighlight {
        let layout: TextViewLayout
        let range: NSRange
        let color: NSColor
        let origin: CGPoint
        let image: CGImage
    }

    private struct TranscribeTransition {
        let source: String
        let animation: LocalAnimatedSticker
        let color: NSColor
    }

    private struct ResourceKey: Hashable {
        let message: MessageId
        let resource: MediaResourceId
    }

    private struct ResourceState {
        let status: MediaResourceStatus
        let archive: ArchiveStatus?
        let needsSave: Bool
    }

    private weak var root: LoomView?
    private weak var owner: ChatLoomDrawnRows?
    private let context: any AccountContextProtocol
    let images: ChatLoomDrawnAudioImages
    private var tracked: [String: Tracked] = [:]
    private var resourceStates: [ResourceKey: ResourceState] = [:]
    private var transcribeStates: [UInt32: String] = [:]
    private var transcriptHighlight: TranscriptHighlight?
    private enum BarPhase {
        case playing(since: CFTimeInterval)
        case paused(at: CFTimeInterval, from: [CGFloat])
    }
    private var barPhases: [UInt32: BarPhase] = [:]
    private static var reveals: [UInt32: CFTimeInterval] = [:]
    private static let all = NSHashTable<ChatLoomDrawnAudioLive>.weakObjects()

    private static var flying: Set<UInt32> = []

    static func setFlying(stableId: UInt32, _ value: Bool) {
        if value { flying.insert(stableId) } else { flying.remove(stableId) }
        for live in all.allObjects { live.refreshAll() }
    }

    static func drawnVoiceButton(stableId: UInt32, window: NSWindow) -> NSRect? {
        for live in all.allObjects {
            guard let root = live.root, root.window === window,
                  let entry = live.tracked.values.first(where: { $0.message.stableId == stableId && $0.kind == .voice && live.isCurrent($0) }),
                  let button = live.regions(for: entry.key).first(where: { $0.region == .button })?.frame,
                  let list = root.runtime.lazyForEaches.first, let rows = list.lazyRows else { continue }
            let id = "m\(entry.key)"
            for case let row? in rows {
                var tagged: Element?
                row.forEachDescendant { if tagged == nil, $0.style.id == id { tagged = $0 } }
                guard let tagged else { continue }
                let rowRect = root.rect(of: tagged)
                return root.convert(button.offsetBy(dx: rowRect.minX, dy: rowRect.minY), to: nil)
            }
        }
        return nil
    }

    static func revealWaveform(stableId: UInt32) {
        if reveals.count >= 64 { reveals.removeAll() }
        reveals[stableId] = CACurrentMediaTime()
        for live in all.allObjects { live.refreshAll() }
    }
    private var values: [String: Value] = [:]
    private var admitted: [String: [String]] = [:]
    private var scheduled = false
    private weak var player: APController?
    private var scrubbing: (id: String, resume: Bool)?
    private var transcribeTransitions: [UInt32: TranscribeTransition] = [:]
    private var players: [String: MessageId] = [:]
    private var previousEmit: ((String, [Value]) -> Void)?

    private init(root: LoomView, owner: ChatLoomDrawnRows, context: any AccountContextProtocol) {
        self.root = root
        self.owner = owner
        self.context = context
        self.images = ChatLoomDrawnAudioImages(context: context, fallback: nil)
        super.init()
    }

    deinit {
        player?.remove(listener: self)
        if let images = owner?.images {
            for names in admitted.values { images.release(names) }
        }
    }

    static func install(on root: LoomView, owner: ChatLoomDrawnRows, context: any AccountContextProtocol) {
        let live = ChatLoomDrawnAudioLive(root: root, owner: owner, context: context)
        objc_setAssociatedObject(root, &associationKey, live, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        owners.setObject(live, forKey: owner)
        all.add(live)
        live.previousEmit = root.onEmit
        root.onEmit = { [weak live] name, arguments in
            guard let live else { return }
            if !live.handle(name, arguments) { live.previousEmit?(name, arguments) }
        }
        live.attachPlayer()
    }

    static func live(for owner: ChatLoomDrawnRows) -> ChatLoomDrawnAudioLive? {
        owners.object(forKey: owner)
    }

    var fileActionsChanged: (() -> Void)?

    private static func fileAction(_ state: ResourceState?) -> Bool? {
        guard let state, state.status == .Local, state.archive == nil else { return nil }
        return state.needsSave
    }

    func localFileNeedsSave(message: MessageId, file: TelegramMediaFile) -> Bool? {
        return Self.fileAction(resourceStates[ResourceKey(message: message, resource: file.resource.id)])
    }

    func draggableAttachment(key: Int, at point: CGPoint) -> (Media, Message, CGRect)? {
        guard let registration = owner?.registration(for: key), registration.families.contains(.files),
              case let .record(record) = registration.value, case let .record(audio)? = record["audio"],
              let target = ChatLoomDrawnAudio.attachmentDragTarget(in: audio, at: point),
              let entry = message(for: target.id), entry.kind == .file, !entry.parameters.isProtected,
              resourceStates[ResourceKey(message: entry.message.id, resource: entry.file.resource.id)]?.status == .Local else { return nil }
        return (entry.file, entry.message, target.frame)
    }

    private func message(for id: String) -> Tracked? {
        guard let entry = tracked[id] else { return nil }
        guard isCurrent(entry) else {
            forget(id)
            return nil
        }
        return entry
    }

    private func forget(_ id: String) {
        if let stableId = tracked[id]?.message.stableId {
            transcribeStates[stableId] = nil
            transcribeTransitions[stableId] = nil
        }
        tracked[id] = nil
        values[id] = nil
        if let names = admitted.removeValue(forKey: id) { owner?.images.release(names) }
    }

    private func isCurrent(_ entry: Tracked) -> Bool {
        guard let owner, entry.item != nil, let registration = owner.registration(for: entry.key) else { return false }
        if let first = registration.registrations.first { return first.id.hasPrefix(entry.prefix + ".") }
        guard case let .record(record) = registration.value, case let .record(audio)? = record["audio"] else { return false }
        return audio["g"]?.asString == entry.prefix
    }

    private func sweep() {
        for (id, entry) in tracked where !isCurrent(entry) {
            forget(id)
        }
    }

    func track(key: Int, slot: String, prefix: String, kind: ChatLoomDrawnAudio.Kind, item: ChatHistoryMessageRow, parameters: ChatMediaLayoutParameters, message: Message, file: TelegramMediaFile) {
        let id = slot.isEmpty ? "\(key)" : "\(key)/\(slot)"
        let entry = Tracked(id: id, key: key, prefix: prefix, kind: kind, item: item, parameters: parameters, message: message, file: file)
        tracked[id] = entry
        attachPlayer()
        subscribeStatus(entry)
        autoDownload(entry)
        refresh(entry)
    }

    private func subscribeStatus(_ entry: Tracked) {
        let file = entry.file
        let message = entry.message
        let kind = entry.kind
        let signal: Signal<MediaResourceStatus, NoError>
        switch kind {
        case .music:
            if let fetchManager = accountFetchManager(for: context) {
                signal = chatMusicFetchStatus(fetchManager: fetchManager, message: message, file: file)
            } else {
                signal = .single(.Local)
            }
        case .round:
            signal = chatMessageFileStatus(context: context, message: message, file: file)
        case .voice, .file:
            signal = messageMediaFileStatus(context: context, messageId: message.id, fileReference: .message(message: .init(message), media: file))
        }
        let pending: Signal<MediaResourceStatus, NoError>
        if message.flags.contains(.Unsent), !message.flags.contains(.Failed) {
            pending = combineLatest(signal, context.account.pendingMessageManager.pendingMessageStatus(message.id)) |> map { status, pending in
                if let progress = pending.0?.progress.progress { return .Fetching(isActive: true, progress: progress) }
                return kind == .voice && message.flags.isSending ? .Fetching(isActive: true, progress: 0) : status
            }
        } else {
            pending = signal
        }
        var archive: Signal<ArchiveStatus?, NoError> = .single(nil)
        if let resource = file.resource as? LocalFileArchiveMediaResource {
            archive = archiver.archive(.resource(resource)) |> map { Optional($0) }
        }
        let updating = kind == .file ? entry.parameters.getUpdatingMediaProgress(message.id) : .single(nil)
        let needsSave = kind == .file ? fileNeedsManualSave(file, postbox: context.account.postbox) : .single(false)
        let key = ResourceKey(message: message.id, resource: file.resource.id)
        entry.status.set((combineLatest(pending, archive, updating, needsSave) |> deliverOnMainQueue).start(next: { [weak self, weak entry] status, archive, updating, needsSave in
            guard let self, let entry, self.tracked[entry.id] === entry else { return }
            var status = status
            if case let .progress(progress)? = archive { status = .Fetching(isActive: true, progress: Float(progress)) }
            if let updating { status = .Fetching(isActive: true, progress: updating) }
            if self.resourceStates.count >= 2048, self.resourceStates[key] == nil {
                self.resourceStates.removeAll(keepingCapacity: true)
            }
            let previous = self.resourceStates[key]
            self.resourceStates[key] = ResourceState(status: status, archive: archive, needsSave: needsSave)
            if kind == .file, Self.fileAction(previous) != Self.fileAction(self.resourceStates[key]) {
                self.fileActionsChanged?()
            }
            if kind == .round, !Self.hasRoundVideoSpoiler(message) {
                let time = CACurrentMediaTime()
                if entry.roundDownloadProgress.update(status, at: time) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + RoundDownloadProgress.fadeDuration) { [weak self, weak entry] in
                        guard let self, let entry, self.tracked[entry.id] === entry, entry.roundDownloadProgress.finish(time) else { return }
                        self.refresh(entry)
                    }
                }
            }
            self.refresh(entry)
        }))
    }

    private func autoDownload(_ entry: Tracked) {
        let parameters = entry.parameters
        if LockdownContentPolicy.restrictsAutomaticMedia { return }
        if parameters.automaticDownloadFunc(entry.message) {
            fetch(entry, userInitiated: false)
            if entry.kind == .music { preload(entry) }
        } else if parameters.preload, entry.kind == .music {
            preload(entry)
        }
    }

    private func preload(_ entry: Tracked) {
        guard !TelegramUtilsHooks.shared.isLite(.any) else { return }
        let reference = FileMediaReference.message(message: MessageReference(entry.message), media: entry.file)
        entry.open.set(fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: reference.userLocation, userContentType: reference.userContentType, reference: reference.resourceReference(entry.file.resource), range: (0 ..< 500 * 1024, .default), statsCategory: .audio).start())
    }

    private func fetch(_ entry: Tracked, userInitiated: Bool) {
        entry.fetch.set(messageMediaFileInteractiveFetched(context: context, messageId: entry.message.id, messageReference: .init(entry.message), file: entry.file, userInitiated: entry.kind == .round ? false : userInitiated).start())
    }

    private func cancel(_ entry: Tracked) {
        entry.fetch.set(nil)
        entry.parameters.cancelOperation(entry.message, entry.file)
    }

    private func attachPlayer() {
        let current = ChatMediaUIHooks.shared.getAudioPlayer(context)
        guard current !== player else { return }
        let outgoingSong = player?.currentSong
        player?.remove(listener: self)
        player = current
        current?.add(listener: self)
        if let outgoingSong { refreshRoundPlayback(for: outgoingSong) }
    }

    private func songState(_ message: Message) -> APState? {
        guard let song = player?.currentSong, song.entry.isEqual(to: message) else { return nil }
        return song.state
    }

    private func refreshAll() {
        attachPlayer()
        for entry in tracked.values { refresh(entry) }
    }

    private func refresh(_ entry: Tracked) {
        guard tracked[entry.id] === entry, let item = entry.item else {
            schedule()
            return
        }
        var fields = record(kind: entry.kind, parameters: entry.parameters, item: item, message: entry.message, file: entry.file,
                            roundCompletionTime: entry.roundDownloadProgress.completionTime)
        fields["g"] = .string(entry.prefix)
        if scrubbing?.id == entry.id { fields["sc"] = .bool(true) }
        guard let owner else { return }
        owner.images.beginScope()
        let resolved = resolve(fields, images: owner.images)
        let names = owner.images.endScope()
        guard let value = resolved else {
            owner.images.release(names)
            return
        }
        let previous = admitted[entry.id]
        admitted[entry.id] = names
        if let previous { owner.images.release(previous) }
        let name = entry.id
        guard values[name] != value else { return }
        values[name] = value
        schedule()
    }

    private func resolve(_ fields: [String: ChatLoomDrawnAudio.Field], images: ChatLoomBubbleImages) -> Value? {
        var pictures: [CGImage] = []
        for name in fields.keys.sorted() {
            if case let .image(image) = fields[name]! { pictures.append(image) }
        }
        guard let names = images.admit(pictures) else { return nil }
        var cursor = 0
        var record: [String: Value] = [:]
        for name in fields.keys.sorted() {
            switch fields[name]! {
            case let .number(number): record[name] = .double(Double(number))
            case let .string(string): record[name] = .string(string)
            case let .bool(bool): record[name] = .bool(bool)
            case let .list(items):
                record[name] = .list(items.map { item -> Value in
                    if case let .number(number) = item { return .double(Double(number)) }
                    return .null
                })
            case .image:
                record[name] = .string(names[cursor])
                cursor += 1
            default: record[name] = .null
            }
        }
        return .record(LoomRecord(record))
    }

    private func schedule() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.sweep()
            guard let root = self.root else { return }
            ChatLoomLiveRows.publish(self.values, name: Self.stateName, on: root, continues: ChatLoomLiveRows.sameGeneration)
        }
    }

    func initial(kind: ChatLoomDrawnAudio.Kind, parameters: ChatMediaLayoutParameters, item: ChatHistoryMessageRow, message: Message, file: TelegramMediaFile) -> [String: ChatLoomDrawnAudio.Field] {
        attachPlayer()
        return record(kind: kind, parameters: parameters, item: item, message: message, file: file)
    }

    private func radial(_ status: MediaResourceStatus, message: Message, floor minimum: Float = 0) -> (String, CGFloat) {
        switch status {
        case let .Fetching(_, progress), let .Paused(progress):
            let sentGrouped = message.groupingKey != nil && (message.flags.contains(.Sending) || message.flags.contains(.Unsent))
            if progress == 1.0, sentGrouped { return ("success", 1) }
            return ("fetching", CGFloat(max(progress, minimum)))
        case .Remote:
            return ("remote", 0)
        case .Local:
            return ("icon", 0)
        }
    }

    private func highlight(at time: TimeInterval, for source: ChatMediaLayoutParameters) -> TranscriptHighlight? {
        let data = (source as? ChatMediaVoiceLayoutParameters)?.transcribeData
            ?? (source as? ChatCompactAttachmentParameters)?.voice?.transcription
        guard let data, let text = data.text, text.blocks.count == 1, !text.appendingAnimation,
              let block = text.blocks.first, block.isRevealed, !block.canReveal, let blockRange = text.blockRanges.first,
              let word = data.timedWords.last(where: { $0.start <= time && time < $0.end }),
              let overlap = word.range.intersection(blockRange), overlap.length > 0 else { return nil }
        let range = NSRange(location: overlap.location - blockRange.location, length: overlap.length)
        guard range.location >= 0, range.location <= block.text.attributedString.length,
              range.length <= block.text.attributedString.length - range.location else { return nil }
        if let cached = transcriptHighlight, cached.layout === block.text, cached.range == range, cached.color == data.fontColor {
            return cached
        }
        let (origin, image) = block.text.generateBlock(for: range, backgroundColor: data.fontColor.withAlphaComponent(0.18))
        guard let image else { return nil }
        let result = TranscriptHighlight(layout: block.text, range: range, color: data.fontColor, origin: origin, image: image)
        transcriptHighlight = result
        return result
    }

    static func mountsRoundPlayer(_ message: Message) -> Bool {
        !hasRoundVideoSpoiler(message)
    }

    static func hasRoundVideoSpoiler(_ message: Message) -> Bool {
        message.autoclearTimeout != nil && message.id.peerId.namespace != Namespaces.Peer.SecretChat
    }

    private func record(kind: ChatLoomDrawnAudio.Kind, parameters source: ChatMediaLayoutParameters, item: ChatHistoryMessageRow, message: Message, file: TelegramMediaFile, roundCompletionTime: CFTimeInterval? = nil) -> [String: ChatLoomDrawnAudio.Field] {
        let resourceState = resourceStates[ResourceKey(message: message.id, resource: file.resource.id)]
        let known = resourceState?.status
        let song = songState(message)
        var fields: [String: ChatLoomDrawnAudio.Field] = [:]
        switch kind {
        case .voice:
            guard let width = (source as? ChatMediaVoiceLayoutParameters)?.waveformWidth
                ?? (source as? ChatCompactAttachmentParameters)?.waveformWidth else { return [:] }
            let presentation = source.presentation
            let status = known ?? (message.flags.isSending ? .Fetching(isActive: true, progress: 0) : .Local)
            var playing = false
            if case .playing? = song { playing = true }
            let state = radial(status, message: message)
            fields["st"] = .string(state.0)
            fields["p"] = .number(state.1)
            fields["ic"] = .image(ChatLoomDrawnAudio.playIcon(presentation, playing: playing))
            fields["io"] = .number(playing ? 0 : 1)
            let scale = item.presentation.scaleFactor
            switch song {
            case let .playing(current, _, progress)?, let .paused(current, _, progress)?:
                fields["cur"] = .bool(true)
                fields["w"] = .number(floorToScreenPixels(scale, width * CGFloat(progress)))
                fields["d"] = .string(String.durationTransformed(elapsed: Int(round(current))))
            case let .fetching(progress)?:
                fields["cur"] = .bool(true)
                fields["w"] = .number(floorToScreenPixels(scale, width * CGFloat(progress)))
            case .stoped?, .waiting?, .none:
                fields["cur"] = .bool(message.consumableContent?.consumed != true)
                fields["w"] = .number(width)
            }
            if case let .playing(time, _, _)? = song, let highlight = highlight(at: time, for: source) {
                fields["hi"] = .image(highlight.image)
                fields["hx"] = .number(highlight.origin.x)
                fields["hy"] = .number(highlight.origin.y + ChatLoomDrawnAudio.transcriptionTop)
                fields["hw"] = .number(highlight.image.backingSize.width)
                fields["hh"] = .number(highlight.image.backingSize.height)
            }
            if Self.flying.contains(message.stableId) { fields["hb"] = .bool(true) }
            if let since = Self.reveals[message.stableId], CACurrentMediaTime() - since < 0.88 {
                fields["rv"] = .number(CGFloat(since))
            }
            if message.autoclearTimeout != nil, message.id.namespace == Namespaces.Message.Cloud, status == .Local {
                fields["badge"] = .bool(true)
                fields["bi"] = .image(ChatLoomDrawnAudio.singleTimeBadge(foreground: presentation.activityForeground, background: presentation.activityBackground, blendMode: presentation.blendingMode))
            }
        case .music:
            guard let parameters = source as? ChatMediaMusicLayoutParameters else { return [:] }
            let unsent = message.flags.contains(.Unsent) && !message.flags.contains(.Failed)
            let now = CACurrentMediaTime()
            switch song {
            case .none, .stoped?:
                barPhases[message.stableId] = nil
            case .playing?:
                fields["bars"] = .string("playing")
                if case let .playing(since)? = barPhases[message.stableId] {
                    fields["bs"] = .number(CGFloat(since))
                } else {
                    barPhases[message.stableId] = .playing(since: now)
                    fields["bs"] = .number(CGFloat(now))
                }
            default:
                fields["bars"] = .string("paused")
                switch barPhases[message.stableId] {
                case let .playing(since)?:
                    let from = (0 ..< 4).map { ChatLoomDrawnAudio.barScale(elapsed: now - since, duration: ChatLoomDrawnAudio.barDuration(stableId: message.stableId, index: $0)) }
                    barPhases[message.stableId] = .paused(at: now, from: from)
                    fields["bs"] = .number(CGFloat(now))
                    fields["bf"] = .list(from.map { .number($0) })
                case let .paused(at, from)? where now - at < 0.25:
                    fields["bs"] = .number(CGFloat(at))
                    fields["bf"] = .list(from.map { .number($0) })
                default:
                    break
                }
            }
            if let status = known {
                switch status {
                case .Fetching, .Paused:
                    if fields["bars"] == nil || unsent {
                        let state = radial(status, message: message)
                        fields["prog"] = .bool(true)
                        fields["st"] = .string(state.0)
                        fields["p"] = .number(state.1)
                    }
                default:
                    break
                }
            }
            _ = parameters
        case .file:
            guard let status = known else { return [:] }
            let presentation = source.presentation
            let hasThumb = !file.previewRepresentations.isEmpty
            if hasThumb {
                if status != .Local {
                    let state = radial(status, message: message)
                    fields["tst"] = .string(state.0)
                    fields["tp"] = .number(state.1)
                }
            } else {
                let state = radial(status, message: message, floor: 0.1)
                fields["st"] = .string(state.0)
                fields["p"] = .number(state.1)
                fields["ic"] = .image((source as? ChatCompactAttachmentParameters)?.fileThumb ?? presentation.fileThumb)
            }
            let archive = resourceState?.archive
            switch archive {
            case let .progress(progress)?:
                if case .Fetching = status {
                    fields["a"] = .string("text")
                    fields["at"] = .string(progress == 0 ? L.message.statusArchivePreparing : L.message.statusArchiving1("\(Int(progress * 100))%"))
                    fields["p"] = .number(0.1)
                }
            case .none?, .waiting?:
                fields["a"] = .string("text")
                fields["at"] = .string(L.message.statusArchivePreparing)
            default:
                break
            }
            if fields["a"] == nil {
                switch status {
                case let .Fetching(_, progress), let .Paused(progress):
                    fields["a"] = .string("text")
                    if message.flags.contains(.Unsent), !message.flags.contains(.Failed) {
                        fields["at"] = .string(L.messages.fileStateFetchingOut2("\(Int(progress * 100.0))%"))
                    } else {
                        let current = String.prettySized(with: Int(Float(file.elapsedSize) * progress), removeToken: false, forceDecimal: true)
                        fields["at"] = .string("\(current) / \(String.prettySized(with: file.elapsedSize))")
                    }
                case .Local:
                    fields["a"] = .string(archive != nil ? "text" : (resourceState?.needsSave == true ? "save" : "finder"))
                    if archive != nil { fields["at"] = .string(L.message.statusArchived) }
                case .Remote:
                    fields["a"] = .string("download")
                }
            }
        case .round:
            guard let parameters = source as? ChatMediaVideoMessageLayoutParameters else { return [:] }
            let spoiler = Self.hasRoundVideoSpoiler(message)
            if known == .Local, let roundCompletionTime {
                fields["st"] = .string("fetching")
                fields["p"] = .number(1)
                fields["completeAt"] = .number(CGFloat(roundCompletionTime))
            } else if let status = known, !(status == .Local && !spoiler) {
                switch status {
                case let .Fetching(_, progress), let .Paused(progress):
                    fields["st"] = .string("fetching")
                    fields["p"] = .number(CGFloat(progress))
                case .Local:
                    fields["st"] = .string("play")
                case .Remote:
                    fields["st"] = .string("remote")
                }
                if spoiler, message.id.namespace == Namespaces.Message.Cloud {
                    fields["badge"] = .bool(true)
                    fields["bi"] = .image(ChatLoomDrawnAudio.singleTimeBadge(foreground: .white, background: .blackTransparent, blendMode: .normal))
                }
            }
            switch song {
            case let .playing(current, _, progress)?:
                fields["ring"] = .number(CGFloat(progress))
                fields["d"] = .string(String.durationTransformed(elapsed: Int(current)))
                fields["mute"] = .bool(false)
            case let .paused(current, _, progress)?:
                fields["ring"] = .number(CGFloat(progress))
                fields["ringForce"] = .bool(true)
                fields["d"] = .string(String.durationTransformed(elapsed: Int(current)))
                fields["mute"] = .bool(true)
            default:
                fields["d"] = .string(String.durationTransformed(elapsed: parameters.duration))
                fields["mute"] = .bool(true)
            }
            fields["unread"] = .bool(!(message.consumableContent?.consumed ?? false))
        }
        return fields
    }

    private static func id(_ value: Value) -> String? {
        if case let .int(key) = value { return "\(key)" }
        return value.asString
    }

    func handle(_ name: String, _ arguments: [Value]) -> Bool {
        switch name {
        case Self.tapEvent:
            guard arguments.count >= 2, let id = Self.id(arguments[0]), let part = arguments[1].asString else { return false }
            guard let entry = message(for: id) else { return true }
            tap(entry, part: part)
            return true
        case Self.scrubEvent:
            guard arguments.count >= 3, let id = Self.id(arguments[0]), let fraction = arguments[1].asDouble else { return false }
            guard let entry = message(for: id) else { return true }
            scrub(entry, fraction: fraction, ended: arguments[2].isTruthy)
            return true
        default:
            return ChatLoomDrawnCard.handleTap(name, arguments, owner: owner)
        }
    }

    private func tap(_ entry: Tracked, part: String) {
        guard let item = entry.item, item.chatInteraction.presentation.state != .selecting else { return }
        let status = resourceStates[ResourceKey(message: entry.message.id, resource: entry.file.resource.id)]?.status
            ?? (entry.kind == .voice ? .Local : nil)
        switch part {
        case "transcribe":
            (entry.parameters as? ChatMediaVoiceLayoutParameters)?.transcribe()
            (entry.parameters as? ChatCompactAttachmentParameters)?.voice?.transcribe()
            (entry.parameters as? ChatMediaVideoMessageLayoutParameters)?.transcribe()
        case "finder":
            if status == .Local, !entry.parameters.isProtected { showInFinder(entry.file, account: context.account) }
        case "save":
            if status == .Local, !entry.parameters.isProtected { saveToDownloadFolder(entry.file, messageId: entry.message.id, account: context.account, window: context.window) }
        case "download":
            if case .Remote? = status { fetch(entry, userInitiated: true) }
        case "open":
            open(entry)
        case "button", "thumb", "player", "cover":
            if part == "button", entry.kind == .voice, Self.flying.contains(entry.message.stableId) { return }
            guard let status else { return }
            switch status {
            case .Fetching, .Paused:
                guard part != "thumb" else { break }
                guard part != "player" || entry.kind != .round else { break }
                if entry.message.flags.contains(.Unsent), !entry.message.flags.contains(.Failed) {
                    let engine = context.engine.messages
                    let id = entry.message.id
                    _ = context.account.postbox.transaction({ transaction -> Void in
                        engine.deleteMessages(transaction: transaction, ids: [id])
                    }).start()
                }
                cancel(entry)
            case .Remote:
                fetch(entry, userInitiated: true)
            case .Local:
                open(entry)
            }
        default:
            break
        }
        refresh(entry)
    }

    private func report(_ entry: Tracked) {
        if let kind = EngineFeedMediaKind(media: entry.file) {
            entry.parameters.feedInteraction?.reportFeedEvent?(entry.message.id, .openMedia(kind))
        }
    }

    private func open(_ entry: Tracked) {
        let message = entry.message
        let file = entry.file
        switch entry.kind {
        case .voice, .round:
            let parameters = entry.parameters
            if message.autoclearTimeout != nil, message.id.peerId.namespace != Namespaces.Peer.SecretChat {
                report(entry)
                showSingleTimeMedia(context: context, message: message)
            } else if let controller = ChatMediaUIHooks.shared.getAudioPlayer(context), controller.playOrPause(message.id) {
            } else {
                let controller: APController
                let isWebpage = (parameters as? ChatMediaVoiceLayoutParameters)?.isWebpage ?? (parameters as? ChatMediaVideoMessageLayoutParameters)?.isWebpage ?? false
                if isWebpage {
                    let name = entry.kind == .voice ? L.audioController.voiceMessage : L.audioController.videoMessage
                    if entry.kind == .voice, let voice = parameters as? ChatMediaVoiceLayoutParameters {
                        controller = APSingleResourceController(context: context, wrapper: APSingleWrapper(resource: voice.resource, name: name, performer: message.author?.displayTitle, duration: voice.duration, id: message.chatStableId, file: file), streamable: false, volume: FastSettings.volumeRate)
                    } else {
                        controller = APSingleResourceController(context: context, wrapper: APSingleWrapper(resource: file.resource, mimeType: file.mimeType, name: name, performer: message.author?.displayTitle, duration: file.duration, id: file.fileId, file: file), streamable: false)
                    }
                } else {
                    controller = APChatVoiceController(context: context, chatLocationInput: parameters.chatLocationInput(message), mode: parameters.chatMode, index: MessageIndex(message), volume: FastSettings.volumeRate)
                }
                report(entry)
                (parameters as? ChatMediaVoiceLayoutParameters)?.showPlayer(controller)
                (parameters as? ChatCompactAttachmentParameters)?.voice?.showPlayer(controller)
                (parameters as? ChatMediaVideoMessageLayoutParameters)?.showPlayer(controller)
                controller.start()
            }
        case .music:
            guard let parameters = entry.parameters as? ChatMediaMusicLayoutParameters else { return }
            if message.flags.contains(.Unsent), !message.flags.contains(.Failed) { return }
            if let controller = ChatMediaUIHooks.shared.getAudioPlayer(context), controller.playOrPause(message.id) {
            } else {
                let controller: APController
                if parameters.isWebpage {
                    controller = APSingleResourceController(context: context, wrapper: APSingleWrapper(resource: parameters.resource, mimeType: parameters.file.mimeType, name: parameters.title, performer: parameters.performer, duration: parameters.file.duration, id: message.chatStableId, file: parameters.file), streamable: true, volume: FastSettings.volumeRate)
                } else {
                    controller = APChatMusicController(context: context, chatLocationInput: parameters.chatLocationInput(message), mode: parameters.chatMode, index: MessageIndex(message), volume: FastSettings.volumeRate)
                }
                report(entry)
                parameters.showPlayer(controller)
                controller.start()
            }
        case .file:
            openFile(entry)
        }
        attachPlayer()
    }

    private func openFile(_ entry: Tracked) {
        let message = entry.message
        let media = entry.file
        let table = entry.item?.interactionDelegate
        report(entry)
        if lockdownFileRule(media) != .allow {
            ChatMediaUIHooks.shared.showQuickLookPreview(context, media, message.chatStableId, table)
            return
        }
        let ext = ((media.fileName ?? "") as NSString).pathExtension.lowercased()
        let documentFormat = DocumentFilePreview.format(extension: ext, mimeType: media.mimeType)
        if let documentFormat, documentFormat != "md", documentFormat != "markdown" {
            ChatMediaUIHooks.shared.showQuickLookPreview(context, media, message.chatStableId, table)
            return
        }
        if documentFormat == nil && (media.isGraphicFile || media.isVideoFile) {
            entry.parameters.showMedia(message)
            return
        }
        let isMarkdown = documentFormat == "md" || documentFormat == "markdown"
        if #available(macOS 12.0, *), isMarkdown {
            let file = FileMediaReference.message(message: MessageReference(message), media: media)
            entry.open.set(ChatNavigationHooks.shared.openMarkdownDocument(context, file))
            return
        }
        ChatMediaUIHooks.shared.showQuickLookPreview(context, media, message.chatStableId, table)
    }

    private func scrub(_ entry: Tracked, fraction: Double, ended: Bool) {
        guard let controller = ChatMediaUIHooks.shared.getAudioPlayer(context), let song = controller.currentSong,
              song.entry.isEqual(to: entry.message) else {
            scrubbing = nil
            return
        }
        if scrubbing?.id != entry.id {
            var resume = false
            if case .playing = song.state {
                _ = controller.pause()
                resume = true
            }
            scrubbing = (entry.id, resume)
        }
        controller.set(trackProgress: Float(min(max(fraction, 0), 1)))
        if ended {
            if scrubbing?.resume == true { _ = controller.play() }
            scrubbing = nil
        }
    }

    func songDidChanged(song: APSongItem, for controller: APController, animated: Bool) { refreshAll() }
    func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) { refreshAll() }
    func songDidStartPlaying(song: APSongItem, for controller: APController, animated: Bool) { refreshAll() }
    func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) {
        refreshRoundPlayback(for: song)
        refreshAll()
    }
    func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) {
        guard controller === ChatMediaUIHooks.shared.getAudioPlayer(context) else { return }
        refreshRoundPlayback(for: song, forceTimebaseReset: true)
    }
    private func refreshRoundPlayback(for song: APSongItem, forceTimebaseReset: Bool = false) {
        for (source, id) in players where song.entry.isEqual(to: id) {
            ChatLoomRoundVideoLayer.refreshPlayback(source: source, forceTimebaseReset: forceTimebaseReset)
        }
    }
    func audioDidCompleteQueue(for controller: APController, animated: Bool) {
        refreshAll()
        if let song = controller.currentSong { refreshRoundPlayback(for: song) }
    }

    func waveform(stableId: UInt32, waveform: AudioWaveform?, size: CGSize, color: NSColor) -> String {
        images.waveform(stableId: stableId, waveform: waveform, size: size, color: color)
    }

    func fileName(stableId: UInt32, name: ChatLoomDrawnAudio.FileName, key: String, color: NSColor, scale: CGFloat) -> String {
        images.fileName(stableId: stableId, name: name, key: key, background: color, scale: scale)
    }

    func cover(message: Message, file: TelegramMediaFile) -> String {
        images.cover(message: message, file: file)
    }

    func thumb(message: Message, file: TelegramMediaFile) -> String {
        images.thumb(message: message, file: file)
    }

    func transcribeGlyph(stableId: UInt32, state: String, color: NSColor) -> (image: String, animation: String) {
        let family = ChatLoomDrawnLottie.family(state)
        let resting: LocalAnimatedSticker
        switch family {
        case "locked": resting = .transcription_locked
        case "expanded": resting = .text_to_voice
        default: resting = .voice_to_text
        }
        let image = images.transcribe(resting)
        if let previous = transcribeStates[stableId], previous != family {
            transcribeTransitions[stableId] = nil
            if family != "locked", previous != "locked" {
                let source = "\(Self.prefix)lottie:\(stableId):\(family):\(ChatLoomTextBubble.color(color))"
                let animation: LocalAnimatedSticker = family == "expanded" ? .voice_to_text : .text_to_voice
                transcribeTransitions[stableId] = TranscribeTransition(source: source, animation: animation, color: color)
            }
        }
        transcribeStates[stableId] = family
        return (image, transcribeTransitions[stableId]?.source ?? "")
    }

    func modelSource(stableId: UInt32) -> String {
        "\(Self.prefix)model:\(stableId)"
    }

    func secretThumb(message: Message, file: TelegramMediaFile) -> String {
        images.secret(message: message, file: file)
    }

    func playerSource(stableId: UInt32) -> String {
        "\(Self.playerPrefix)\(stableId)"
    }

    private func entry(stableId: UInt32) -> Tracked? {
        tracked.values.first { $0.message.stableId == stableId && isCurrent($0) }
    }

    func control(source: String, size: NSSize) -> LoomNativeControl? {
        guard source.hasPrefix(Self.prefix) else { return nil }
        let parts = source.dropFirst(Self.prefix.count).split(separator: ":").map(String.init)
        guard parts.count >= 2 else { return nil }
        switch parts[0] {
        case "lottie":
            guard let id = UInt32(parts[1]), let transition = transcribeTransitions[id], transition.source == source else { return nil }
            return ChatLoomDrawnLottie(animation: transition.animation, color: transition.color, size: size) { [weak self] in
                guard let self, self.transcribeTransitions[id]?.source == source else { return }
                self.transcribeTransitions[id] = nil
                if let item = self.entry(stableId: id)?.item { ChatLoomDrawnRichTextRefresh.invalidate(item) }
            }
        case "model":
            guard let id = UInt32(parts[1]), let entry = entry(stableId: id),
                  let parameters = entry.parameters as? ChatFileLayoutParameters else { return nil }
            return ChatLoomModelPreview(context: context, message: entry.message, file: entry.file, presentation: parameters.presentation,
                                        restricted: parameters.isCopyProtected || entry.message.containsSecretMedia || entry.message.isCopyProtected(),
                                        fetch: { [weak self, weak entry] in if let self, let entry { self.fetch(entry, userInitiated: true) } },
                                        fallback: { [weak self, weak entry] in if let self, let entry { self.openFile(entry) } })
        default:
            return nil
        }
    }

    private static let playerPrefix = prefix + "player:"

    static func hostsLayer(_ source: String) -> Bool {
        source.hasPrefix(playerPrefix)
    }

    func hostedLayer(source: String, size: CGSize) -> LoomHostedLayer? {
        guard Self.hostsLayer(source), let id = UInt32(source.dropFirst(Self.playerPrefix.count)),
              let entry = entry(stableId: id), let compact = entry.item as? ChatCompactMediaAudioItem, entry.kind == .round,
              Self.mountsRoundPlayer(entry.message) else { return nil }
        if players.count >= 512 { players.removeAll(keepingCapacity: true) }
        players[source] = entry.message.id
        let playerSize = size.width > 0 && size.height > 0 ? size : compact.geometry.media.size
        return ChatLoomRoundVideoLayer(source: source, context: context, message: entry.message, file: entry.file, size: playerSize, protected: entry.parameters.isProtected)
    }

    func regions(for key: Int) -> [(region: ChatLoomDrawnAudio.MediaRegion, frame: CGRect)] {
        guard let entry = message(for: "\(key)"), let item = entry.item, case let width = item.oldWidth,
              let drawn = ChatLoomDrawnAudio.make(item, width: width, textOffset: owner?.textOffset ?? 0, live: nil) else { return [] }
        return drawn.mediaRegions
    }

    func thumbs(for key: Int) -> [(message: MessageId, frame: CGRect)] {
        guard let entry = message(for: "\(key)"), let item = entry.item, case let width = item.oldWidth,
              let drawn = ChatLoomDrawnAudio.make(item, width: width, textOffset: owner?.textOffset ?? 0, live: nil) else { return [] }
        return drawn.thumbs
    }
}

extension ChatLoomDrawnAudio {
    private static var badges: [String: CGImage] = [:]

    static func singleTimeBadge(foreground: NSColor, background: NSColor, blendMode: CGBlendMode) -> CGImage {
        let key = "\(ChatLoomTextBubble.color(foreground))|\(ChatLoomTextBubble.color(background))|\(blendMode.rawValue)"
        if let image = badges[key] { return image }
        let view = SingleTimeVoiceBadgeView(frame: NSMakeRect(0, 0, 20, 20))
        view.update(size: NSMakeSize(30, 30), text: "1", foreground: foreground, background: background, blendMode: blendMode)
        let image = view.image ?? generateImage(NSMakeSize(30, 30), contextGenerator: { _, _ in })!
        if badges.count >= 16 { badges.removeAll() }
        badges[key] = image
        return image
    }
}

final class ChatLoomDrawnAudioImages: LoomImageSource {
    private enum Raster {
        case waveform(AudioWaveform?, CGSize, NSColor)
        case name(ChatLoomDrawnAudio.FileName, NSColor, CGFloat)
    }

    private let context: any AccountContextProtocol
    private var fallback: LoomImageSource?

    func attach(fallback: LoomImageSource?) -> LoomImageSource {
        if fallback !== self { self.fallback = fallback }
        return self
    }

    func contentIdentity(_ name: String) -> String {
        if name.hasPrefix(Self.thumbPrefix) || name.hasPrefix(Self.secretPrefix), let cut = name.lastIndex(of: ":") {
            return String(name[..<cut])
        }
        return fallback?.contentIdentity(name) ?? name
    }
    private static let glyphPrefix = "chataudio:glyph:"
    private static let thumbPrefix = ChatLoomDrawnAudioLive.prefix + "thumb:"
    private static let secretPrefix = ChatLoomDrawnAudioLive.prefix + "secret:"
    private let pipeline = LoomImagePipeline()
    private var rasters: [String: Raster] = [:]
    private var rendered: [String: CGImage] = [:]
    private var order: [String] = []
    private var references: [String: (CGFloat) -> LoomMessageImages.Source] = [:]
    private static let rasterLimit = 512

    init(context: any AccountContextProtocol, fallback: LoomImageSource?) {
        self.context = context
        self.fallback = fallback
        pipeline.register(Self.glyphPrefix) { name, size, scale, deliver in
            guard makeLottieRenderer != nil, let glyph = LocalAnimatedSticker(rawValue: String(name.dropFirst(Self.glyphPrefix.count))) else {
                deliver(nil, true)
                return nil
            }
            LoomImagePipeline.background {
                let image = glyph.data.flatMap { makeLottieImage(from: $0, key: glyph.rawValue, size: size, scale: scale) }
                deliver(image?.precomposed(scale: scale), true)
            }
            return nil
        }
        LoomMessageImages.register(pipeline, prefix: ChatLoomDrawnAudioLive.prefix) { [weak self] name, scale in
            guard let make = self?.references[name] else { return .single(nil) }
            return .single(make(scale))
        }
    }

    func transcribe(_ glyph: LocalAnimatedSticker) -> String {
        Self.glyphPrefix + glyph.rawValue
    }

    private func store(_ name: String, _ raster: Raster) -> String {
        if rasters[name] == nil {
            order.append(name)
            if order.count > Self.rasterLimit {
                let drop = order.removeFirst()
                rasters[drop] = nil
                rendered[drop] = nil
            }
        }
        rasters[name] = raster
        return name
    }

    func waveform(stableId: UInt32, waveform: AudioWaveform?, size: CGSize, color: NSColor) -> String {
        let name = "\(ChatLoomDrawnAudioLive.prefix)wave:\(stableId):\(Int(size.width)):\(ChatLoomTextBubble.color(color))"
        return store(name, .waveform(waveform, size, color))
    }

    func fileName(stableId: UInt32, name: ChatLoomDrawnAudio.FileName, key: String, background: NSColor, scale: CGFloat) -> String {
        let size = name.size
        let full = "\(ChatLoomDrawnAudioLive.prefix)name:\(stableId):\(key):\(size.width)x\(size.height):\(ChatLoomTextBubble.color(background)):\(scale)"
        return store(full, .name(name, background, scale))
    }

    func cover(message: Message, file: TelegramMediaFile) -> String {
        let iconSize = CGSize(width: 40, height: 40)
        let resource: TelegramMediaResource?
        if file.previewRepresentations.isEmpty {
            resource = file.mimeType.contains("ogg") ? nil : ExternalMusicAlbumArtResource(title: file.musicText.0, performer: file.musicText.1, isThumbnail: true)
        } else {
            resource = file.previewRepresentations.first!.resource
        }
        guard let resource else { return "" }
        let representations = [TelegramMediaImageRepresentation(dimensions: PixelDimensions(iconSize), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)]
        let coverFile = TelegramMediaFile(fileId: MediaId(namespace: 0, id: Int64(message.stableId)), partialReference: nil, resource: file.resource, previewRepresentations: representations, videoThumbnails: [], immediateThumbnailData: nil, mimeType: file.mimeType, size: file.size, attributes: file.attributes, alternativeRepresentations: [])
        let name = "\(ChatLoomDrawnAudioLive.prefix)cover:\(message.stableId):\(resource.id.stringRepresentation)"
        if references.count >= 2048 { references.removeAll(keepingCapacity: true) }
        let account = context.account
        let reference = FileMediaReference.message(message: MessageReference(message), media: coverFile)
        references[name] = { scale in LoomMessageImages.Source(signal: chatMessageImageFile(account: account, fileReference: reference, scale: scale), dimensions: iconSize) }
        return name
    }

    func thumb(message: Message, file: TelegramMediaFile) -> String {
        let name = "\(Self.thumbPrefix)\(message.stableId):\(file.fileId.id)"
        let dimensions = file.previewRepresentations.first?.dimensions.size ?? CGSize(width: 70, height: 70)
        if references.count >= 2048 { references.removeAll(keepingCapacity: true) }
        let account = context.account
        let reference = FileMediaReference.message(message: MessageReference(message), media: file)
        references[name] = { scale in LoomMessageImages.Source(signal: chatMessageImageFile(account: account, fileReference: reference, scale: scale), dimensions: dimensions) }
        return name
    }

    func secret(message: Message, file: TelegramMediaFile) -> String {
        let name = "\(Self.secretPrefix)\(message.stableId):\(file.fileId.id)"
        let image = TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations, immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: nil, flags: TelegramMediaImageFlags())
        let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
        let account = context.account
        if references.count >= 2048 { references.removeAll(keepingCapacity: true) }
        references[name] = { scale in LoomMessageImages.Source(signal: chatSecretPhoto(account: account, imageReference: reference, scale: scale), dimensions: file.dimensions?.size ?? CGSize(width: 240, height: 240)) }
        return name
    }

    private func raster(_ name: String, scale: CGFloat) -> CGImage? {
        if let image = rendered[name] { return image }
        guard let raster = rasters[name] else { return nil }
        let image: CGImage?
        switch raster {
        case let .waveform(waveform, size, color):
            image = generateImage(size, contextGenerator: { size, ctx in
                ctx.clear(CGRect(origin: .zero, size: size))
                ctx.translateBy(x: 0, y: size.height)
                ctx.scaleBy(x: 1, y: -1)
                ChatLoomDrawnAudioImages.drawWaveform(waveform, size: size, color: color, in: ctx)
            }, scale: scale)
        case let .name(name, background, scale):
            let size = name.size
            image = generateImage(size, contextGenerator: { size, ctx in
                ctx.clear(CGRect(origin: .zero, size: size))
                ctx.translateBy(x: 0, y: size.height)
                ctx.scaleBy(x: 1, y: -1)
                name.draw(in: ctx, scale: scale, background: background)
            }, scale: scale)
        }
        rendered[name] = image
        return image
    }

    static func drawWaveform(_ waveform: AudioWaveform?, size: CGSize, color: NSColor, in ctx: CGContext) {
        let sampleWidth: CGFloat = 2
        let halfSampleWidth: CGFloat = 1
        let distance: CGFloat = 2
        ctx.setFillColor(color.cgColor)
        guard let waveform else {
            ctx.fill(NSMakeRect(halfSampleWidth, size.height - sampleWidth, size.width - sampleWidth, sampleWidth))
            ctx.fillEllipse(in: NSMakeRect(0.0, size.height - sampleWidth, sampleWidth, sampleWidth))
            ctx.fillEllipse(in: NSMakeRect(size.width - sampleWidth, size.height - sampleWidth, sampleWidth, sampleWidth))
            return
        }
        guard size.width.isFinite, size.width >= sampleWidth + distance else { return }
        let count = Int(floor(size.width / (sampleWidth + distance)))
        var peaks = [UInt16](repeating: 0, count: count)
        var maximum: UInt16 = 0
        waveform.samples.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let samples = raw.bindMemory(to: UInt16.self)
            let sourceCount = waveform.samples.count / 2
            guard sourceCount > 0 else { return }
            for index in 0 ..< sourceCount {
                let sample = samples[index]
                maximum = max(maximum, sample)
                let bucket = index * count / sourceCount
                peaks[bucket] = max(peaks[bucket], sample)
            }
        }
        let peakHeight: CGFloat = 12.0
        let inverseScale = 1.0 / max(1.0, CGFloat(maximum))
        for i in 0 ..< count {
            let offset = CGFloat(i) * (sampleWidth + distance)
            var sampleHeight = CGFloat(peaks[i]) * peakHeight * inverseScale
            if abs(sampleHeight) > peakHeight { sampleHeight = peakHeight }
            let adjusted = sampleHeight - sampleWidth * 1.5
            if adjusted.isLessThanOrEqualTo(sampleWidth) {
                ctx.fillEllipse(in: CGRect(x: offset, y: size.height - sampleWidth, width: sampleWidth, height: sampleWidth))
            } else {
                let rect = CGRect(x: offset, y: size.height - adjusted, width: sampleWidth, height: adjusted - halfSampleWidth)
                ctx.fillEllipse(in: CGRect(x: rect.minX, y: rect.minY - halfSampleWidth, width: sampleWidth, height: sampleWidth))
                ctx.fillEllipse(in: CGRect(x: rect.minX, y: rect.maxY - halfSampleWidth, width: sampleWidth, height: sampleWidth))
                ctx.fill(rect)
            }
        }
    }

    private func owns(_ name: String) -> Bool {
        name.hasPrefix(ChatLoomDrawnAudioLive.prefix)
    }

    func handles(_ name: String) -> Bool {
        owns(name) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        if owns(name) { return references[name] != nil && pipeline.appliesTransforms(name) }
        return fallback?.appliesTransforms(name) ?? false
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if owns(name) {
            if rasters[name] != nil {
                update(raster(name, scale: scale), false)
                return nil
            }
            return pipeline.loadImage(name, size: size, scale: scale, update: update)
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if owns(name) {
            if rasters[name] != nil {
                update(raster(name, scale: scale), false)
                return nil
            }
            return pipeline.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }
}

final class ChatLoomDrawnLottie: LoomNativeControl {
    private let player: LottiePlayerView

    init?(animation: LocalAnimatedSticker, color: NSColor, size: NSSize, finished: @escaping () -> Void) {
        guard let data = animation.data else { return nil }
        player = LottiePlayerView(frame: size.bounds)
        player.isEventLess = true
        let colors: [LottieColor] = [.init(keyPath: "", color: color)]
        let lottie = LottieAnimation(compressed: data, key: .init(key: .bundle(animation.rawValue), size: size),
                                    playPolicy: .onceEnd, colors: colors, runOnQueue: .mainQueue(), metalSupport: false)
        lottie.onFinish = finished
        player.set(lottie)
    }

    var view: NSView { player }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    static func family(_ state: String) -> String {
        if state.hasPrefix("expanded") { return "expanded" }
        if state == "collapsed" || state.hasPrefix("possible") { return "collapsed" }
        return state
    }
}

final class ChatLoomModelPreview: LoomNativeControl {
    private let preview: ChatModelPreviewView
    private let disposable = MetaDisposable()
    private var lease: MediaBoxPlaintextLease?
    private var path: String?
    private let context: any AccountContextProtocol
    private let file: TelegramMediaFile
    private let restricted: Bool

    init?(context: any AccountContextProtocol, message: Message, file: TelegramMediaFile, presentation: ChatMediaPresentation, restricted: Bool,
          fetch: @escaping () -> Void, fallback: @escaping () -> Void) {
        guard let hooks = ChatModelPreviewHooks.shared else { return nil }
        self.context = context
        self.file = file
        self.restricted = restricted
        preview = hooks.makeView()
        preview.fetchHandler = fetch
        preview.fallbackHandler = fallback
        let background = presentation.grayText.withAlphaComponent(0.1)
        let foreground = presentation.grayText
        let isDark = theme.colors.isDark
        preview.update(path: nil, fileName: file.fileName, mimeType: file.mimeType, backgroundColor: background, foregroundColor: foreground, isDark: isDark)
        preview.openHandler = { [weak self] in self?.open() }
        let leaseName = file.fileName ?? "model"
        let signal = context.account.postbox.mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1) |> deliverOn(Queue.concurrentDefaultQueue()) |> map { data -> MediaBoxPlaintextLease? in
            data.lease(fileName: leaseName)
        } |> deliverOnMainQueue
        disposable.set(signal.start(next: { [weak self] lease in
            guard let self, let lease else {
                lease?.release()
                return
            }
            self.lease?.release()
            self.lease = lease
            self.path = lease.path
            self.preview.update(path: lease.path, fileName: file.fileName, mimeType: file.mimeType, backgroundColor: background, foregroundColor: foreground, isDark: isDark)
        }))
    }

    deinit {
        disposable.dispose()
        lease?.release()
    }

    var view: NSView { preview }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    private func open() {
        guard let path, let hooks = ChatModelPreviewHooks.shared else { return }
        let file = self.file
        let account = context.account
        let restricted = self.restricted
        hooks.open(ChatModelPreviewOpenRequest(window: context.window, path: path, fileName: file.fileName, mimeType: file.mimeType, fileSize: file.elapsedSize, canOpenExternally: !restricted, showInFinder: restricted ? nil : {
            showInFinder(file, account: account)
        }, saveAs: restricted ? nil : {
            saveAs(file, account: account)
        }, morphSource: { [weak preview] in preview }))
    }
}

final class ChatLoomRoundVideoLayer: LoomHostedLayer {
    private static let live = NSMapTable<NSString, ChatLoomRoundVideoLayer>.strongToWeakObjects()

    static func refreshPlayback(source: String, forceTimebaseReset: Bool) {
        live.object(forKey: source as NSString)?.updatePlayer(forceTimebaseReset: forceTimebaseReset)
    }

    static func pointerMoved() {
        guard live.count != 0, TelegramUtilsHooks.shared.isLite(.video),
              let players = live.objectEnumerator()?.allObjects as? [ChatLoomRoundVideoLayer] else { return }
        for player in players where player.visible { player.updatePlayer() }
    }

    static var all: [ChatLoomRoundVideoLayer] {
        live.objectEnumerator()?.allObjects as? [ChatLoomRoundVideoLayer] ?? []
    }

    let layer: CALayer = SimpleLayer()
    private let thumb = TransformImageLayer()
    private let player = GIFPlayerSurface()
    private let context: any AccountContextProtocol
    private let message: Message
    private let file: TelegramMediaFile
    private let statusDisposable = MetaDisposable()
    private weak var hostView: NSView?
    private var visible = false
    private var playbackData: AVGifData?
    private var playbackTimebase: CMTimebase?
    private var data: AVGifData? {
        didSet { updatePlayer() }
    }
    private(set) var isPlaying = false

    func placement(in view: NSView) -> (rect: CGRect, visible: CGRect)? {
        guard hostView === view, let root = view.layer, layer.superlayer != nil else { return nil }
        return (layer.convert(layer.bounds, to: root), view.visibleRect)
    }

    init(source: String, context: any AccountContextProtocol, message: Message, file: TelegramMediaFile, size: CGSize, protected: Bool = false) {
        self.context = context
        self.message = message
        self.file = file
        if protected, #available(macOS 10.15, *) {
            player.layer.preventsCapture = true
            thumb.preventsCapture = true
        }
        thumb.frame = size.bounds
        player.layer.frame = size.bounds
        for clipped in [thumb, player.layer] as [CALayer] {
            clipped.masksToBounds = true
            clipped.cornerRadius = size.height / 2
        }
        layer.addSublayer(thumb)
        layer.addSublayer(player.layer)
        Self.live.setObject(self, forKey: source as NSString)

        let arguments = TransformImageArguments(corners: ImageCorners(radius: 0), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets())
        thumb.setSignal(signal: cachedMedia(media: file, arguments: arguments, scale: System.backingScale), clearInstantly: true)
        thumb.setSignal(chatMessageVideo(account: context.account, fileReference: FileMediaReference.message(message: MessageReference(message), media: file), scale: System.backingScale), cacheImage: { [weak file] result in
            if let file {
                cacheMedia(result, media: file, arguments: arguments, scale: System.backingScale)
            }
        })
        thumb.set(arguments: arguments)

        let signal = chatMessageFileStatus(context: context, message: message, file: file, approximateSynchronousValue: false)
        statusDisposable.set((combineLatest(signal, context.account.postbox.mediaBox.resourceData(file.resource)) |> deliverOnResourceQueue |> map { status, resource -> AVGifData? in
            if resource.complete {
                return AVGifData.dataFrom(resource.storagePath)
            } else if status == .Local, let resource = file.resource as? LocalFileReferenceMediaResource {
                return AVGifData.dataFrom(resource.localFilePath)
            }
            return nil
        } |> deliverOnMainQueue).start(next: { [weak self] data in
            self?.data = data
        }))
    }

    deinit {
        statusDisposable.dispose()
        player.set(data: nil)
    }

    var playsMedia: Bool { true }

    func hosted(in view: NSView?) {
        hostView = view
        thumb.visibilityView = view
        if view != nil { player.allowImmediateRetry() }
    }

    func setPlayable(_ playable: Bool) {
        visible = playable
        updatePlayer()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let bounds = CGRect(origin: .zero, size: size)
        if thumb.frame != bounds {
            thumb.frame = bounds
            player.layer.frame = bounds
            thumb.cornerRadius = size.height / 2
            player.layer.cornerRadius = size.height / 2
        }
        updatePlayer()
    }

    private var hovered: Bool {
        guard let view = hostView, let window = view.window, let root = view.layer, layer.superlayer != nil else { return false }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return view.visibleRect.contains(point) && layer.convert(layer.bounds, to: root).contains(point)
    }

    private func updatePlayer(forceTimebaseReset: Bool = false) {
        let audio = ChatMediaUIHooks.shared.getAudioPlayer(context)
        let timebase: CMTimebase? = audio?.currentSong?.stableId == message.chatStableId ? audio?.timebase : nil
        var accept = visible
        if accept, timebase == nil, TelegramUtilsHooks.shared.isLite(.video) {
            accept = hovered
        }
        isPlaying = accept
        let nextData = accept ? data : nil
        player.set(data: nextData, timebase: timebase)
        if nextData != nil, nextData == playbackData,
           playbackTimebase !== timebase || (forceTimebaseReset && timebase != nil) {
            player.reset(with: timebase)
        }
        playbackData = nextData
        playbackTimebase = timebase
    }
}

enum ChatLoomLiveRows {
    static func sameGeneration(_ shown: Value, _ next: Value) -> Bool {
        guard case let .record(old) = shown, case let .record(new) = next else { return false }
        return old["g"] == new["g"]
    }

    static func firstShown(_ values: [String: Value], shown: Value?, continues: (Value, Value) -> Bool) -> [String: Value]? {
        guard case let .record(record)? = shown else { return values.isEmpty ? nil : values }
        var first = record.dictionary
        var arrived = false
        for (key, value) in values {
            if let old = first[key], old == value || continues(old, value) { continue }
            first[key] = value
            arrived = true
        }
        return arrived ? first : nil
    }

    static func publish(_ values: [String: Value], name: String, on view: LoomView, continues: (Value, Value) -> Bool) {
        if let first = firstShown(values, shown: view.runtime.value(of: name), continues: continues) {
            let structural = view.structuralAnimation
            view.structuralAnimation = 0
            view.runtime.set(name, .record(LoomRecord(first)))
            view.updateNow()
            view.structuralAnimation = structural
            if first == values { return }
        }
        view.runtime.set(name, .record(LoomRecord(values)))
        view.updateNow()
    }
}
