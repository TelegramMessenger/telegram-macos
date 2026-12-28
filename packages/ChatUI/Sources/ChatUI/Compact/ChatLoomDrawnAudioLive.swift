import InlineStickerLayer; import InputDataUI
import PlatformServices
import ChatCore
import TelegramHelpers
import TelegramMedia; import OnDeviceSpeech
import InputTextView
import LocalAnimations
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import FoundationUtils
import Foundation; import Colors

final class ChatLoomDrawnAudioLive: APDelegate {
    static let prefix = "chataudio:"
    static let tapEvent = "chatAudio", scrubEvent = "chatAudioScrub"
    static let stateName = "live"
    private static let owners = NSMapTable<AnyObject, ChatLoomDrawnAudioLive>.weakToWeakObjects()

    enum RoundDownloadProgress: Equatable {
        case absent, visible, completing(TimeInterval)

        static let fadeDuration: Double = 0.25

        var completionTime: TimeInterval? {
            guard case let .completing(time) = self else { return nil }
            return time
        }

        mutating func update(_ status: MediaResourceStatus, at time: TimeInterval) -> Bool {
            guard status == .Local else {
                self = .visible
                return false
            }
            guard self == .visible else { return false }
            self = .completing(time)
            return true
        }

        mutating func finish(_ time: TimeInterval) -> Bool {
            guard self == .completing(time) else { return false }
            self = .absent
            return true
        }
    }

    fileprivate final class Tracked {
        let id, prefix: String
        let key: Int
        let kind: ChatLoomDrawnAudio.Kind
        let parameters: ChatMediaLayoutParameters
        weak var item: ChatHistoryMessageRow?
        let message: Message
        let file: TelegramMediaFile
        let status = MetaDisposable(), fetch = MetaDisposable(), open = MetaDisposable()
        var roundDownloadProgress = RoundDownloadProgress.absent
        var eventIndex = 0
        #if DEBUG || SAMPLE_ACCOUNT
        var previewState: APState?
        #endif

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

    struct TranscriptHighlight {
        let source: ChatMediaVoiceLayoutParameters.TranscribeData
        let range: NSRange
        let color: PlatformColor
        let origin: CGPoint
        let image: LoomPixelImage
    }

    private struct TranscribeTransition {
        let source: String
        let animation: LocalAnimatedSticker
        let color: PlatformColor
    }

    private struct ResourceKey: Hashable {
        let message: MessageId
        let resource: MediaResourceId
    }

    private weak var root: LoomView?
    private weak var owner: ChatLoomDrawnRows?
    private let context: any AccountContextProtocol
    let images: ChatLoomDrawnAudioImages
    private var tracked: [String: Tracked] = [:]
    private var resourceStates: [ResourceKey: ChatLoomDrawnRichSnapshot] = [:]
    private var transcribeStates: [UInt32: String] = [:]
    private var transcriptHighlight: TranscriptHighlight?
    private var barPhases = ChatLoomDrawnBarPhases<UInt32>()

    private var values: [String: Value] = [:]
    private var admitted: [String: [String]] = [:]
    private var scheduled = false
    private weak var player: APController?
    private var scrubbing: (id: String, resume: Bool)?
    private var transcribeTransitions: [UInt32: TranscribeTransition] = [:]
    private var players: [String: MessageId] = [:]
    private let mirrors = NSMapTable<NSString, GIFPlayerMirror>.strongToWeakObjects()
    private var previousEmit: ((String, [Value]) -> Void)?

    private init(root: LoomView, owner: ChatLoomDrawnRows, context: any AccountContextProtocol) {
        self.root = root
        self.owner = owner
        self.context = context
        self.images = ChatLoomDrawnAudioImages(context: context, fallback: nil)
    }

    deinit {
        player?.remove(listener: self)
        if let images = owner?.images {
            for names in admitted.values { images.release(names) }
        }
    }

    static func install(on root: LoomView, owner: ChatLoomDrawnRows, context: any AccountContextProtocol) {
        let live = ChatLoomDrawnAudioLive(root: root, owner: owner, context: context)
        root.companions[ObjectIdentifier(ChatLoomDrawnAudioLive.self)] = live
        owners.setObject(live, forKey: owner)
        live.previousEmit = root.onEmit
        root.onEmit = { [weak live] name, arguments in
            guard let live else { return }
            if !live.handle(name, arguments) { live.previousEmit?(name, arguments) }
        }
        live.attachPlayer()
    }

    static func live(for owner: ChatLoomDrawnRows) -> ChatLoomDrawnAudioLive? { owners.object(forKey: owner) }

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
            signal = chatMusicFetchStatus(context: context, message: message, file: file)
        case .round:
            signal = chatMessageFileStatus(context: context, message: message, file: file)
        case .voice, .file:
            signal = messageMediaFileStatus(context: context, messageId: message.id, fileReference: .message(message: .init(message), media: file))
        }
        let transfer = ChatLoomDrawnRichMediaStatus.fileStatus(signal, message: message, context: context,
                                                               archive: file.resource as? LocalFileArchiveMediaResource, voice: kind == .voice)
        let updating = kind == .file ? entry.parameters.getUpdatingMediaProgress(message.id) : .single(nil)
        let key = ResourceKey(message: message.id, resource: file.resource.id)
        entry.status.set((combineLatest(transfer, updating) |> deliverOnMainQueue).start(next: { [weak self, weak entry] snapshot, updating in
            guard let self, let entry, self.tracked[entry.id] === entry else { return }
            let status = updating.map { MediaResourceStatus.Fetching(isActive: true, progress: $0) } ?? snapshot.status
            if self.resourceStates.count >= 2048, self.resourceStates[key] == nil {
                self.resourceStates.removeAll(keepingCapacity: true)
            }
            self.resourceStates[key] = ChatLoomDrawnRichSnapshot(status, archive: snapshot.archive)
            #if DEBUG || SAMPLE_ACCOUNT
            if kind == .voice, status == .Local, OfflineAccountSeed.startStressVoice(message.id) { self.open(entry) }
            #endif
            if kind == .round, !Self.hasRoundVideoSpoiler(message) {
                let time = PlatformClock.now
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
        guard !isLite(.any) else { return }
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
        let current = APController.current(context)
        guard current !== player else { return }
        let outgoingSong = player?.currentSong
        player?.remove(listener: self)
        player = current
        current?.add(listener: self)
        if let outgoingSong { refreshRoundPlayback(for: outgoingSong) }
    }

    private func songState(_ message: Message, file: TelegramMediaFile) -> APState? {
        guard let song = player?.currentSong, song.resource.id == file.resource.id, song.entry.isEqual(to: message) else { return nil }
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
        #if DEBUG || SAMPLE_ACCOUNT
        if let preview = entry.previewState, songState(entry.message, file: entry.file) == nil {
            fields["playback"] = .value(Self.playbackFacts(preview).map(Value.record) ?? .null)
        }
        #endif
        if entry.eventIndex > 0 { fields["eventIndex"] = .number(CGFloat(entry.eventIndex)) }
        if scrubbing?.id == entry.id { fields["sc"] = .bool(true) }
        guard let owner else { return }
        owner.images.beginScope()
        let resolved = ChatLoomDrawnAudio.resolve(fields, images: owner.images)
        let names = owner.images.endScope()
        guard let resolved else {
            owner.images.release(names)
            return
        }
        let value = Value.record(LoomRecord(resolved.fields))
        let previous = admitted[entry.id]
        admitted[entry.id] = names
        if let previous { owner.images.release(previous) }
        let name = entry.id
        guard values[name] != value else { return }
        values[name] = value
        schedule()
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

    private func transferFacts(_ status: MediaResourceStatus?, message: Message) -> ChatLoomDrawnAudio.Field {
        .value(Self.transferFacts(status, message: message))
    }

    static func archiveFacts(_ archive: ArchiveStatus?) -> Value {
        switch archive {
        case nil: return .null
        case .none?: return .record(["state": .string("none")])
        case .waiting?: return .record(["state": .string("waiting")])
        case let .progress(progress)?: return .record(["state": .string("progress"), "progress": .double(progress)])
        case .done?: return .record(["state": .string("done")])
        case .fail?: return .record(["state": .string("fail")])
        }
    }

    private static func playbackFacts(_ song: APState?) -> LoomRecord? {
        switch song {
        case let .playing(current, _, progress)?:
            return ["state": .string("playing"), "time": .double(current), "progress": .double(progress)]
        case let .paused(current, _, progress)?:
            return ["state": .string("paused"), "time": .double(current), "progress": .double(progress)]
        default:
            return nil
        }
    }

    static func transferFacts(_ status: MediaResourceStatus?, message: Message) -> Value {
        let (state, progress): (String, Value) = switch status {
        case let .Fetching(_, fraction)?: ("fetching", .double(Double(fraction)))
        case let .Paused(fraction)?: ("paused", .double(Double(fraction)))
        case .Remote?: ("remote", .null)
        case .Local?: ("local", .null)
        case nil: ("unknown", .null)
        }
        return .record([
            "state": .string(state), "progress": progress,
            "grouped": .bool(message.groupingKey != nil), "sending": .bool(message.flags.contains(.Sending)),
            "unsent": .bool(message.flags.contains(.Unsent)), "failed": .bool(message.flags.contains(.Failed))
        ])
    }

    static func voiceFacts(_ song: APState?, width: CGFloat, scale: CGFloat, message: Message) -> LoomRecord {
        var facts = playbackFacts(song) ?? LoomRecord()
        facts["width"] = .double(width)
        facts["scale"] = .double(scale)
        facts["consumed"] = .bool(message.consumableContent?.consumed == true)
        if case let .fetching(progress)? = song {
            facts["state"] = .string("fetching")
            facts["progress"] = .double(Double(progress))
        }
        return facts
    }

    private func highlight(at time: TimeInterval, for source: ChatMediaLayoutParameters) -> TranscriptHighlight? {
        let data = (source as? ChatMediaVoiceLayoutParameters)?.transcribeData
            ?? (source as? ChatCompactAttachmentParameters)?.voice?.transcription
        guard let data, let highlight = Self.highlight(at: time, in: data, replacing: transcriptHighlight) else { return nil }
        transcriptHighlight = highlight
        return highlight
    }

    static func highlight(at time: TimeInterval, in data: ChatMediaVoiceLayoutParameters.TranscribeData,
                          replacing previous: TranscriptHighlight?) -> TranscriptHighlight? {
        guard let text = data.text, let range = data.spokenRange(at: time) else { return nil }
        if let previous, previous.source === data, previous.range == range, previous.color == data.fontColor { return previous }
        guard let (origin, image) = LoomSelectionShape.blockImage(wordRects(range, in: text), color: data.fontColor.withAlphaComponent(0.18).cgColor, scale: System.backingScale, space: deviceColorSpace, outerRadius: 4, innerRadius: 4, flipped: true) else { return nil }
        return TranscriptHighlight(source: data, range: range, color: data.fontColor, origin: origin, image: image)
    }

    private static func wordRects(_ range: NSRange, in text: TelegramTextLayout) -> [CGRect] {
        let shape = text.shape
        let lines = shape.lines.flatMap { line -> [(CGRect, CGFloat)] in
            guard let word = range.intersection(line.range), let frame = shape.textRects(for: word).first?.rect else { return [] }
            guard let selected = word.intersection(text.selectedRange.range) else {
                return [(frame, line.flush)]
            }
            let visible = NSRange(location: range.location, length: selected.location - range.location)
            let part = (unselected(visible, of: line, in: frame), line.flush)
            return [part, part]
        }
        return LoomSelectionShape.lineRects(lines, width: text.layoutSize.width, join: 10)
    }

    private static func unselected(_ range: NSRange, of line: TextSystem.AttributedParagraphShape.Line, in frame: CGRect) -> CGRect {
        let start = line.line.offsets(at: range.location), end = line.line.offsets(at: NSMaxRange(range))
        let edges = start.primary == end.primary && range.length > 0 ? [start.primary, start.secondary, end.secondary] : [start.primary, end.primary]
        let left = edges.min() ?? 0
        return CGRect(x: left + line.frame.minX, y: frame.minY, width: (edges.max() ?? 0) - left, height: frame.height)
    }

    static func mountsRoundPlayer(_ message: Message) -> Bool { !hasRoundVideoSpoiler(message) }

    static func hasRoundVideoSpoiler(_ message: Message) -> Bool {
        message.autoclearTimeout != nil && message.id.peerId.namespace != Namespaces.Peer.SecretChat
    }

    private func record(kind: ChatLoomDrawnAudio.Kind, parameters source: ChatMediaLayoutParameters, item: ChatHistoryMessageRow, message: Message, file: TelegramMediaFile, roundCompletionTime: TimeInterval? = nil) -> [String: ChatLoomDrawnAudio.Field] {
        let resourceState = resourceStates[ResourceKey(message: message.id, resource: file.resource.id)]
        let known = resourceState?.status
        let song = songState(message, file: file)
        var fields: [String: ChatLoomDrawnAudio.Field] = [:]
        switch kind {
        case .voice:
            guard let width = (source as? ChatMediaVoiceLayoutParameters)?.waveformWidth
                ?? (source as? ChatCompactAttachmentParameters)?.waveformWidth else { return [:] }
            fields["transfer"] = transferFacts(known, message: message)
            fields["playback"] = .value(.record(Self.voiceFacts(song, width: width, scale: item.presentation.scaleFactor, message: message)))
            if case let .playing(time, _, _)? = song, let highlight = highlight(at: time, for: source) {
                fields["hi"] = .image(highlight.image)
                fields["hx"] = .number(highlight.origin.x)
                fields["hy"] = .number(highlight.origin.y + ChatLoomDrawnAudio.transcriptionTop)
                fields["hw"] = .number(highlight.image.backingSize.width)
                fields["hh"] = .number(highlight.image.backingSize.height)
            }
            if message.autoclearTimeout != nil, message.id.namespace == Namespaces.Message.Cloud,
               known == .Local || (known == nil && !message.flags.isSending) {
                fields["badge"] = .bool(true)
            }
        case .music:
            guard source is ChatMediaMusicLayoutParameters else { return [:] }
            fields["transfer"] = transferFacts(known, message: message)
            if let bars = barPhases.update(message.stableId, state: song, stableId: message.stableId) {
                fields["bars"] = .string(bars.mode)
                if let since = bars.since { fields["bs"] = .number(since) }
                if let from = bars.from { fields["bf"] = .list(from.map { .number($0) }) }
            }
        case .file:
            guard let status = known else { return [:] }
            fields["transfer"] = transferFacts(status, message: message)
            if file.previewRepresentations.isEmpty {
                fields["ic"] = .image((source as? ChatCompactAttachmentParameters)?.fileThumb ?? source.presentation.fileThumb)
            }
            fields["archive"] = .value(Self.archiveFacts(resourceState?.archive))
            fields["size"] = .number(CGFloat(file.elapsedSize))
        case .round:
            guard let parameters = source as? ChatMediaVideoMessageLayoutParameters else { return [:] }
            fields["transfer"] = transferFacts(known, message: message)
            fields["playback"] = .value(Self.playbackFacts(song).map(Value.record) ?? .null)
            fields["duration"] = .number(CGFloat(parameters.duration))
            fields["spoiler"] = .bool(Self.hasRoundVideoSpoiler(message))
            fields["cloud"] = .bool(message.id.namespace == Namespaces.Message.Cloud)
            fields["consumed"] = .bool(message.consumableContent?.consumed == true)
            if let roundCompletionTime { fields["completeAt"] = .number(CGFloat(roundCompletionTime)) }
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

    fileprivate func tap(_ entry: Tracked, part: String) {
        guard let item = entry.item, item.chatInteraction.presentation.state != .selecting else { return }
        let status = resourceStates[ResourceKey(message: entry.message.id, resource: entry.file.resource.id)]?.status
            ?? (entry.kind == .voice ? .Local : nil)
        switch part {
        case "expandTranscript":
            item.chatInteraction.transcribeAudio(entry.message, .expand)
        case "transcribe":
            if entry.kind == .voice, let data = (entry.parameters as? ChatCompactAttachmentParameters)?.voice?.transcription,
               !data.isPending, let text = data.text, text.lineCount > 3 {
                return item.chatInteraction.transcribeAudio(entry.message, .fold)
            }
            (entry.parameters as? ChatMediaVoiceLayoutParameters)?.transcribe()
            (entry.parameters as? ChatCompactAttachmentParameters)?.voice?.transcribe()
            (entry.parameters as? ChatMediaVideoMessageLayoutParameters)?.transcribe()
        case "finder":
            if status == .Local, !entry.parameters.isProtected { showInFinder(entry.file, account: context.account) }
        case "download":
            if case .Remote? = status { fetch(entry, userInitiated: true) }
        case "open":
            open(entry)
        case "button", "thumb", "player", "cover":
            guard let status else { return }
            switch status {
            case .Fetching, .Paused:
                guard part != "thumb" else { break }
                guard part != "player" || entry.kind != .round else { break }
                #if DEBUG || SAMPLE_ACCOUNT
                if OfflineAccountSeed.stressCancel(entry.message.id, cancelled: true) { return }
                #endif
                if ChatLoomDrawnRichActions.isPending(entry.message) {
                    let engine = context.engine.messages
                    let id = entry.message.id
                    _ = context.account.postbox.transaction({ transaction -> Void in
                        engine.deleteMessages(transaction: transaction, ids: [id])
                    }).start()
                }
                cancel(entry)
            case .Remote:
                #if DEBUG || SAMPLE_ACCOUNT
                if OfflineAccountSeed.stressCancel(entry.message.id, cancelled: false) { return }
                #endif
                fetch(entry, userInitiated: true)
            case .Local:
                open(entry)
            }
        default:
            break
        }
        refresh(entry)
    }

    private func report(_ entry: Tracked) { ChatLoomDrawnRichActions.report(entry.file, parent: entry.message, parameters: entry.parameters) }

    private func open(_ entry: Tracked) {
        let message = entry.message
        let file = entry.file
        switch entry.kind {
        case .voice, .round:
            let parameters = entry.parameters
            if message.autoclearTimeout != nil, message.id.peerId.namespace != Namespaces.Peer.SecretChat {
                report(entry)
                showSingleTimeMedia(context: context, message: message)
            } else if !parameters.toggleAudio(message, resource: file.resource.id, context: context) {
                let controller = parameters.audioController(for: message, file: file, context: context)
                report(entry)
                (parameters as? ChatMediaVoiceLayoutParameters)?.showPlayer(controller)
                (parameters as? ChatCompactAttachmentParameters)?.voice?.showPlayer(controller)
                (parameters as? ChatMediaVideoMessageLayoutParameters)?.showPlayer(controller)
                controller.start()
            }
        case .music:
            guard let parameters = entry.parameters as? ChatMediaMusicLayoutParameters else { return }
            if ChatLoomDrawnRichActions.isPending(message) { return }
            if !parameters.toggleAudio(message, resource: file.resource.id, context: context) {
                let controller = parameters.audioController(for: message, file: file, context: context)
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
        ChatLoomDrawnRichActions.open(entry.file, parent: entry.message, parameters: entry.parameters, context: context,
                                      delegate: entry.item?.chatHistory, markdown: entry.open)
    }

    private func scrub(_ entry: Tracked, fraction: Double, ended: Bool) {
        guard let controller = APController.current(context), let song = controller.currentSong,
              song.resource.id == entry.file.resource.id, song.entry.isEqual(to: entry.message) else {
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
    func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) {
        refreshRoundPlayback(for: song)
        refreshAll()
    }
    func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) {
        guard controller === APController.current(context) else { return }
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

    func transcribeGlyph(stableId: UInt32, state: String, color: PlatformColor) -> (image: String, animation: String) {
        let family = Self.transcribeFamily(state)
        let resting: LocalAnimatedSticker
        switch family {
        case "locked": resting = .transcription_locked
        case "expanded": resting = .text_to_voice
        default: resting = .voice_to_text
        }
        let image = images.transcribe(resting, color: color)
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

    func playerSource(stableId: UInt32) -> String { "\(Self.playerPrefix)\(stableId)" }

    func modelSource(_ message: Message, file: TelegramMediaFile, ink: PlatformColor) -> String {
        "\(Self.modelName(message, file))\(ChatLoomTextBubble.color(ink)):\(theme.colors.isDark)"
    }

    private static func modelName(_ message: Message, _ file: TelegramMediaFile) -> String { "\(modelPrefix)\(message.stableId):\(file.fileId.namespace):\(file.fileId.id):" }

    func modelControl(source: String) -> LoomNativeControl? { ChatLoomModelPreview(live: self, source: source) }

    fileprivate func modelRow(_ source: String) -> Tracked? {
        guard source.hasPrefix(Self.modelPrefix), let separator = source.lastIndex(of: ":"),
              let entry = tracked[String(source[source.index(after: separator)...])],
              source.hasPrefix(Self.modelName(entry.message, entry.file)), isCurrent(entry) else { return nil }
        return entry
    }

    private func entry(stableId: UInt32) -> Tracked? {
        tracked.values.first { $0.message.stableId == stableId && isCurrent($0) }
    }

    private func lottieLayer(_ source: String) -> LoomHostedLayer? {
        let parts = source.dropFirst(Self.prefix.count).split(separator: ":").map(String.init)
        guard parts.count >= 2, parts[0] == "lottie", let id = UInt32(parts[1]),
              let transition = transcribeTransitions[id], transition.source == source else { return nil }
        let animation = transition.animation
        return ChatLoomDrawnLocalStickerLayer(sticker: animation, policy: .onceEnd, data: { animation.data }, colors: [.init(keyPath: "", color: transition.color)]) { [weak self] in
            guard let self, self.transcribeTransitions[id]?.source == source else { return }
            self.transcribeTransitions[id] = nil
            if let item = self.entry(stableId: id)?.item { ChatLoomDrawnRichTextRefresh.invalidate(item) }
        }
    }

    private static let playerPrefix = prefix + "player:"

    private static let lottiePrefix = prefix + "lottie:"

    private static let modelPrefix = prefix + "model:"

    private static func transcribeFamily(_ state: String) -> String {
        if state.hasPrefix("expanded") { return "expanded" }
        if state == "collapsed" || state.hasPrefix("possible") { return "collapsed" }
        return state
    }

    static func hostsLayer(_ source: String) -> Bool { source.hasPrefix(playerPrefix) || source.hasPrefix(lottiePrefix) }

    static func protectedVideo(context: any AccountContextProtocol, message: Message, file: TelegramMediaFile, size: CGSize, resources: Signal<URL?, NoError>) -> (layer: LoomHostedLayer, surface: LoomHostLayer, stop: () -> Void) {
        let video = ChatLoomRoundVideoLayer(source: nil, context: context, message: message, file: file, size: size, protected: true, resources: resources)
        return (video, video.player.layer, video.stop)
    }

    func hostedLayer(source: String, size: CGSize) -> LoomHostedLayer? {
        if source.hasPrefix(Self.lottiePrefix) { return lottieLayer(source) }
        let mirror = source.hasSuffix(":mirror")
        let key = mirror ? String(source.dropLast(7)) : source
        guard Self.hostsLayer(key), let id = UInt32(key.dropFirst(Self.playerPrefix.count)),
              let entry = entry(stableId: id), let compact = entry.item as? ChatCompactMediaAudioItem, entry.kind == .round,
              Self.mountsRoundPlayer(entry.message) else { return nil }
        let layout = entry.file.videoMessageLayout
        let output = (layout?.aspect ?? 1) > 1 ? mirrors.object(forKey: key as NSString) ?? GIFPlayerMirror(protected: entry.parameters.isProtected) : nil
        if let output { mirrors.setObject(output, forKey: key as NSString) }
        if mirror { return output }
        if players.count >= 512 { players.removeAll(keepingCapacity: true) }
        players[source] = entry.message.id
        let playerSize = size.width > 0 && size.height > 0 ? size : compact.geometry.media.size
        let layer = ChatLoomRoundVideoLayer(source: source, context: context, message: entry.message, file: entry.file, size: playerSize, protected: entry.parameters.isProtected, mirror: output, ticks: layout?.events.map(\.pts) ?? []) { [weak self] index in
            guard let self, let entry = self.entry(stableId: id), entry.eventIndex != index else { return }
            entry.eventIndex = index
            self.refresh(entry)
        }
        #if DEBUG || SAMPLE_ACCOUNT
        if OfflineAccountSeed.stressPlaying(entry.message.id) {
            layer.previewLink = LoomScreenFrames.shared.link(maxFps: 12) { [weak self, weak layer] _ in
                guard let self, let entry = self.entry(stableId: id), let layer, layer.isPlayable,
                      let ticks = layer.player.controlTimebase?.ticks(timescale: 1000) else { return }
                let duration = Double(entry.file.videoDuration)
                guard duration > 0 else { return }
                let time = max(0, Double(ticks) / 1000).truncatingRemainder(dividingBy: duration)
                let state = APState.playing(current: time, duration: duration, progress: time / duration)
                guard entry.previewState != state else { return }
                entry.previewState = state
                self.refresh(entry)
            }
        }
        #endif
        return layer
    }

    private func drawn(_ key: Int) -> ChatLoomDrawnAudio? {
        guard let item = message(for: "\(key)")?.item as? ChatDrawnAudioRow else { return nil }
        return item.audioRow(width: item.oldWidth, live: nil)
    }

    func thumbs(for key: Int) -> [(message: MessageId, frame: CGRect)] { drawn(key)?.thumbs ?? [] }
}

final class ChatLoomDrawnAudioImages: LoomLayeredImageSource {
    private let context: any AccountContextProtocol
    private(set) var fallback: LoomImageSource?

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
    private var references: [String: (CGFloat) -> LoomMessageImages.Source] = [:]

    init(context: any AccountContextProtocol, fallback: LoomImageSource?) {
        self.context = context
        self.fallback = fallback
        pipeline.register(Self.glyphPrefix) { name, size, scale, deliver in
            guard makeLottieRenderer != nil, let spec = Self.glyphSpec(String(name.dropFirst(Self.glyphPrefix.count))) else {
                deliver(nil, true)
                return nil
            }
            LoomImagePipeline.background {
                let image = spec.glyph.data.flatMap { makeLottieImage(from: $0, size: size, scale: scale) }
                deliver(image.map { $0.precomposed(spec.color?.cgColor, scale: scale) }, true)
            }
            return nil
        }
        LoomMessageImages.register(pipeline, prefix: ChatLoomDrawnAudioLive.prefix) { [weak self] name, scale in
            guard let make = self?.references[name] else { return .single(nil) }
            return .single(make(scale))
        }
    }

    func transcribe(_ glyph: LocalAnimatedSticker, color: PlatformColor) -> String {
        let rgb = color.sRGB
        let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent].map { String(format: "%.4f", Double($0)) }
        return Self.glyphPrefix + glyph.rawValue + "@" + components.joined(separator: ",")
    }

    private static func glyphSpec(_ value: String) -> (glyph: LocalAnimatedSticker, color: PlatformColor?)? {
        let parts = value.split(separator: "@", maxSplits: 1).map(String.init)
        guard let first = parts.first, let glyph = LocalAnimatedSticker(rawValue: first) else { return nil }
        let components = parts.count == 2 ? parts[1].split(separator: ",").compactMap { Double($0) } : []
        guard components.count == 4 else { return (glyph, nil) }
        return (glyph, PlatformColor(red: components[0], green: components[1], blue: components[2], alpha: components[3]))
    }

    func cover(message: Message, file: TelegramMediaFile) -> String {
        guard let cover = Self.coverFile(file, id: { _ in Int64(message.stableId) }) else { return "" }
        let name = "\(ChatLoomDrawnAudioLive.prefix)cover:\(message.stableId):\(cover.resource.id.stringRepresentation)"
        let account = context.account
        let reference = FileMediaReference.message(message: MessageReference(message), media: cover.file)
        return register(name, dimensions: CGSize(width: 40, height: 40)) { scale in
            chatMessageImageFile(account: account, fileReference: reference, scale: scale)
        }
    }

    static func coverFile(_ file: TelegramMediaFile, id: (TelegramMediaResource) -> Int64) -> (file: TelegramMediaFile, resource: TelegramMediaResource)? {
        let resource: TelegramMediaResource
        if let preview = file.previewRepresentations.first {
            resource = preview.resource
        } else {
            guard !file.mimeType.contains("ogg") else { return nil }
            resource = ExternalMusicAlbumArtResource(title: file.musicText.0, performer: file.musicText.1, isThumbnail: true)
        }
        let preview = TelegramMediaImageRepresentation(dimensions: PixelDimensions(CGSize(width: 40, height: 40)), resource: resource, progressiveSizes: [],
                                                       immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        let cover = TelegramMediaFile(fileId: MediaId(namespace: 0, id: id(resource)), partialReference: nil, resource: file.resource,
                                      previewRepresentations: [preview], videoThumbnails: [], immediateThumbnailData: nil, mimeType: file.mimeType,
                                      size: file.size, attributes: file.attributes, alternativeRepresentations: [])
        return (cover, resource)
    }

    private func register(_ name: String, dimensions: CGSize, signal: @escaping (CGFloat) -> Signal<ImageDataTransformation, NoError>) -> String {
        if references.count >= 2048 { references.removeAll(keepingCapacity: true) }
        references[name] = { scale in LoomMessageImages.Source(signal: signal(scale), dimensions: dimensions) }
        return name
    }

    func thumb(message: Message, file: TelegramMediaFile) -> String {
        let account = context.account
        let reference = FileMediaReference.message(message: MessageReference(message), media: file)
        let dimensions = file.previewRepresentations.first?.dimensions.size ?? CGSize(width: 70, height: 70)
        return register("\(Self.thumbPrefix)\(message.stableId):\(file.fileId.id)", dimensions: dimensions) { scale in
            chatMessageImageFile(account: account, fileReference: reference, scale: scale)
        }
    }

    func secret(message: Message, file: TelegramMediaFile) -> String {
        let image = TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations, immediateThumbnailData: file.immediateThumbnailData,
                                       reference: nil, partialReference: nil, flags: TelegramMediaImageFlags())
        let account = context.account
        let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
        let dimensions = file.dimensions?.size ?? CGSize(width: 240, height: 240)
        return register("\(Self.secretPrefix)\(message.stableId):\(file.fileId.id)", dimensions: dimensions) { scale in
            chatSecretPhoto(account: account, imageReference: reference, scale: scale)
        }
    }

    private static let sampleStride: CGFloat = 4

    static func waveformLevels(_ waveform: AudioWaveform) -> (samples: [UInt16], maximum: UInt16) {
        let data = waveform.samples
        let samples = (0 ..< data.count / 2).map { index -> UInt16 in
            let offset = data.startIndex + index * 2
            return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
        }
        return (samples, samples.max() ?? 0)
    }

    static func waveformSamples(_ waveform: AudioWaveform, width: CGFloat) -> (peaks: [UInt16], inverse: CGFloat) {
        guard width.isFinite, width >= sampleStride else { return ([], 1) }
        let count = Int(floor(width / sampleStride))
        let levels = waveformLevels(waveform)
        var peaks = [UInt16](repeating: 0, count: count)
        for (index, sample) in levels.samples.enumerated() {
            let bucket = index * count / levels.samples.count
            peaks[bucket] = max(peaks[bucket], sample)
        }
        return (peaks, 1 / max(1, CGFloat(levels.maximum)))
    }

    func owns(_ name: String) -> Bool { name.hasPrefix(ChatLoomDrawnAudioLive.prefix) }

    func appliesTransforms(_ name: String) -> Bool {
        owns(name) ? references[name] != nil && pipeline.appliesTransforms(name) : fallback?.appliesTransforms(name) == true
    }

    func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        pipeline.loadImage(name, size: size, scale: scale, options: options, update: update)
    }
}

final class ChatLoomModelPreview: LoomSlotView {
    let preview: ChatModelPreviewView
    private weak var live: ChatLoomDrawnAudioLive?
    private let loading = MetaDisposable()
    private var source = "", file: MediaId?, lease: MediaBoxPlaintextLease?

    private var row: ChatLoomDrawnAudioLive.Tracked? { live?.modelRow(source) }
    override var hitPolicy: LoomNativeHitPolicy { row?.item?.chatInteraction.presentation.state == .selecting ? .none : .view }

    init?(live: ChatLoomDrawnAudioLive, source: String) {
        guard live.modelRow(source) != nil, let slot = LoomNativeSlots.slot("model.preview.bubble", ()), let owner = slot.owner as? ChatModelPreviewView else { return nil }
        self.live = live
        preview = owner
        super.init(slot.view)
        preview.openHandler = { [weak self] in self?.open() }
        preview.fetchHandler = { [weak self] in self?.tap() }
        preview.fallbackHandler = preview.fetchHandler
        show(source)
    }

    deinit { loading.dispose() }

    override func updateSlot(_ slot: any LoomMediaSlot, theme: LoomTheme, animated: Bool) { show(slot.image) }

    private func show(_ name: String) {
        guard name != source, let row = live?.modelRow(name), let item = row.item else { return }
        source = name
        if file != row.file.fileId {
            (file, lease) = (row.file.fileId, nil)
            let fileName = row.file.fileName ?? "model"
            let signal = item.context.account.postbox.mediaBox.resourceData(row.file.resource) |> filter { $0.complete } |> take(1) |> deliverOn(Queue()) |> map { data -> MediaBoxPlaintextLease? in
                data.lease(fileName: fileName)
            } |> deliverOnMainQueue
            loading.set(signal.start(next: { [weak self] lease in
                self?.lease = lease
                self?.paint()
            }))
        }
        paint()
    }

    private func paint() {
        guard let row else { return }
        let ink = row.parameters.presentation.grayText
        preview.update(path: lease?.path, fileName: row.file.fileName, mimeType: row.file.mimeType, backgroundColor: ink.withAlphaComponent(0.1), foregroundColor: ink, isDark: theme.colors.isDark)
    }

    private func tap() {
        if let row { live?.tap(row, part: "thumb") }
    }

    private func open() {
        guard let row, let item = row.item, let path = lease?.path else { return }
        let file = row.file, context = item.context, account = context.account
        let restricted = row.message.containsSecretMedia || row.message.isCopyProtected(cachedData: item.chatInteraction.presentation.cachedData)
        preview.open(ChatModelPreviewOpenRequest(context: context, path: path, fileName: file.fileName, mimeType: file.mimeType, fileSize: file.elapsedSize, canOpenExternally: !restricted, showInFinder: restricted ? nil : {
            showInFinder(file, account: account)
        }, saveAs: restricted ? nil : {
            saveAs(file, context: context, message: row.message)
        }))
    }
}

final class ChatLoomRoundVideoLayer: LoomSlotArtwork {
    private static let live = NSMapTable<NSString, ChatLoomRoundVideoLayer>.strongToWeakObjects()

    static func refreshPlayback(source: String, forceTimebaseReset: Bool) {
        live.object(forKey: source as NSString)?.updatePlayer(forceTimebaseReset: forceTimebaseReset)
    }

    static func pointerMoved() {
        guard live.count != 0, isLite(.video) else { return }
        #if canImport(ObjectiveC)
        let players = live.objectEnumerator()?.allObjects as? [ChatLoomRoundVideoLayer] ?? []
        #else
        let players = live.allValues
        #endif
        for player in players where player.isPlayable { player.updatePlayer() }
    }

    private let thumb = LoomImageLoad()
    fileprivate let player: GIFPlayerSurface
    #if DEBUG || SAMPLE_ACCOUNT
    fileprivate var previewLink: LoomFrameLink?
    #endif
    private let mirror: GIFPlayerMirror?
    private let context: any AccountContextProtocol
    private let message: Message
    private let controlled: Bool
    private let statusDisposable = MetaDisposable()
    private var playback: RoundVideoPlayback<AVGifData>?
    private var data: AVGifData? { didSet { updatePlayer() } }

    init(source: String?, context: any AccountContextProtocol, message: Message, file: TelegramMediaFile, size: CGSize, protected: Bool = false, resources: Signal<URL?, NoError>? = nil, mirror: GIFPlayerMirror? = nil, ticks: [Int64] = [], onIndex: @escaping (Int) -> Void = { _ in }) {
        self.mirror = mirror
        player = GIFPlayerSurface(mirror: mirror, ticks: ticks, onIndex: onIndex)
        self.context = context
        self.message = message
        controlled = resources != nil
        super.init(playsMedia: resources == nil)
        if protected, #available(macOS 10.15, *) {
            player.layer.preventsCapture = true
            thumb.preventsCapture = true
        }
        thumb.layer.frame = size.bounds
        player.layer.frame = size.bounds
        let radius = controlled ? size.height / 2 : 0
        (thumb.layer.masksToBounds, thumb.layer.cornerRadius) = (true, radius)
        (player.layer.masksToBounds, player.layer.cornerRadius) = (true, radius)
        layer.addSublayer(thumb.layer)
        layer.addSublayer(player.layer)
        if let source { Self.live.setObject(self, forKey: source as NSString) }

        let arguments = TransformImageArguments(corners: LoomImageOptions(radius: 0), imageSize: size, boundingSize: size)
        thumb.display(chatMessageVideo(account: context.account, fileReference: FileMediaReference.message(message: MessageReference(message), media: file), scale: System.backingScale), arguments: arguments, cached: cachedMedia(media: file, arguments: arguments, scale: System.backingScale), cacheImage: { [weak file] result in
            if let file { cacheMedia(result, media: file, arguments: arguments, scale: System.backingScale) }
        })

        if let resources {
            let playback = resources |> deliverOnResourceQueue |> map { url -> AVGifData? in
                lockdownFileRule(file, scope: .extended) == .never ? nil : AVGifData.dataFrom(url?.path)
            } |> deliverOnMainQueue
            statusDisposable.set(playback.start(next: { [weak self] data in
                self?.player.set(data: lockdownFileRule(file, scope: .extended) == .never ? nil : data)
            }))
            return
        }
        let signal = chatMessageFileStatus(context: context, message: message, file: file)
        statusDisposable.set((combineLatest(signal, context.account.postbox.mediaBox.resourceData(file.resource)) |> deliverOnResourceQueue |> map { status, resource -> AVGifData? in
            if resource.complete { return AVGifData.dataFrom(resource.storagePath) }
            return status == .Local ? AVGifData.dataFrom((file.resource as? LocalFileReferenceMediaResource)?.localFilePath) : nil
        } |> deliverOnMainQueue).start(next: { [weak self] in self?.data = $0 }))
    }

    fileprivate func stop() {
        #if DEBUG || SAMPLE_ACCOUNT
        previewLink?.invalidate()
        #endif
        statusDisposable.dispose()
        player.set(data: nil)
        if controlled { thumb.clear() }
    }

    deinit { stop() }

    override func hostChanged() {
        thumb.didDisplay = { [weak host] image in if let host { LoomScopedImageCache.noteDisplayed(image, in: host) } }
        if host != nil { player.allowImmediateRetry() }
    }

    override func playbackChanged() {
        updatePlayer()
    }

    override func arrangeSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        let bounds = CGRect(origin: .zero, size: size)
        if thumb.layer.frame != bounds {
            thumb.layer.frame = bounds
            player.layer.frame = bounds
            thumb.layer.cornerRadius = controlled ? size.height / 2 : 0
            player.layer.cornerRadius = controlled ? size.height / 2 : 0
        }
        updatePlayer()
    }

    private func updatePlayer(forceTimebaseReset: Bool = false) {
        guard !controlled else { return }
        let audio = APController.current(context)
        let timebase = audio?.currentSong?.stableId == .message(message) ? audio?.timebase : nil
        var autoplay = !isLite(.video) || containsPointer(exposed: false)
        #if DEBUG || SAMPLE_ACCOUNT
        if OfflineAccountSeed.stressPlaying(message.id) { autoplay = true }
        #endif
        let next = RoundVideoPlayback(data: data, clock: timebase, playable: isPlayable, autoplay: autoplay)
        player.set(data: next.data, timebase: timebase)
        if next.needsReset(after: playback, forced: forceTimebaseReset) {
            player.reset(with: timebase)
        }
        playback = next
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
        if let first = firstShown(values, shown: view.value(of: name), continues: continues) {
            let structural = view.structuralAnimation
            view.structuralAnimation = 0
            view.set(name, .record(LoomRecord(first)))
            view.updateNow()
            view.structuralAnimation = structural
            if first == values { return }
        }
        view.set(name, .record(LoomRecord(values)))
        view.updateNow(movingRows: view.structuralAnimation)
    }
}
