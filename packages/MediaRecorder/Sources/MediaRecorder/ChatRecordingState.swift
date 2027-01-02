import AppAnalytics; import Foundation; import LoomApp; import Strings; import FoundationUtils
import SwiftSignalKit; import PlatformServices
import TelegramTheme
import TelegramCore
import TelegramContext
import TelegramUtils
import OnDeviceSpeech
import ChatModeTypes
import InputDataUI
import VoiceRecording
public typealias ChatRecordingProblem = VoiceRecordingProblem
public typealias ChatRecordingStatus = AudioRecordingState

extension PreUploadManager: VoiceUpload {}

extension ChatRecordingStatus {
    static let shortestVoice = 0.5

    var offered: Self {
        if case let .interrupted(problem, duration) = self {
            return .interrupted(problem, duration: duration > Self.shortestVoice ? duration : 0)
        }
        return self
    }
}

private func trimmedVideoFile(_ path: String, trimRange: Range<Double>) -> Signal<VideoTake?, NoError> {
    joinedVideo([path], range: trimRange, to: temporaryMediaPath("video_message_part", "mp4")) |> deliverOnMainQueue |> map { output in
        if output != nil { removeFile(at: path) }
        return output
    }
}

public enum ChatRecordingSubmissionState { case idle, preparing, failed }

public struct ChatRecordingPreviewData : ValueEquatable {
    public let path: String
    public let duration: Double
    public let waveform: AudioWaveform?
    public let thumb: LoomPixelImage?
    
    public func isValueEqual(to rhs: ChatRecordingPreviewData) -> Bool {
        path == rhs.path && duration == rhs.duration && waveform == rhs.waveform && thumb === rhs.thumb
    }
    public init(path: String, duration: Double, waveform: AudioWaveform?, thumb: LoomPixelImage?) {
        (self.path, self.duration, self.waveform, self.thumb) = (path, duration, waveform, thumb)
    }
}


open class ChatRecordingState : ValueEquatable {
    public func isValueEqual(to rhs: ChatRecordingState) -> Bool { self === rhs }
    public private(set) var analyticsContext: AnalyticsContext?
    public var analyticsRecordingJourney: AnalyticsRecordingJourney?
    private var analyticsPresentation: AnalyticsPresentation?

    public final func inheritAnalyticsContext(_ context: AnalyticsContext) {
        guard analyticsContext == nil else { return }
        analyticsContext = context
        analyticsPresentation = context.beginPresentation()
    }

    public final var contextBoundData: Signal<[MediaSenderContainer], NoError> {
        guard !claimedDurationLimitData else { return .complete() }
        return (analyticsContext ?? Analytics.shared.unresolvedContext()).preservingPresentation(data |> deliverOnMainQueue)
    }
  
    public var autohold: Bool
    public let holdpromise: ValuePromise<Bool> = ValuePromise()
    
    public var isOneTime: Bool = false
    public private(set) var isCancelled: Bool = false
    public fileprivate(set) var isResting = false
    fileprivate var restoration: (() -> Void)?
    public private(set) var isPreparingSubmission = false
    public let submissionState = ValuePromise<ChatRecordingSubmissionState>(.idle)
    private var place: EngineMediaResource.Id?
    fileprivate private(set) var hasSubmitted = false
    public private(set) var claimedDurationLimitData = false
    private var trimOperationId: UUID?
    private let submissionDisposable = MetaDisposable()
    
    public private(set) var trimRange: Range<Double>?
    public private(set) var trimSourceDuration: Double?
    
    public init(autohold: Bool) {
        self.autohold = autohold
        holdpromise.set(autohold)
    }
    
    public var micLevel: Signal<Float, NoError> { .complete() }
    public var status: Signal<ChatRecordingStatus, NoError> { .complete() }
    public var data: Signal<[MediaSenderContainer], NoError> { .complete() }
    
    public var canPause: Bool { false }

    public var isRoundVideo: Bool { false }
    
    public var previewData: Signal<ChatRecordingPreviewData?, NoError> { .single(nil) }
    
    public func updateTrimRange(_ range: Range<Double>?, duration: Double? = nil) {
        (trimRange, trimSourceDuration) = (range, duration ?? trimSourceDuration)
    }
    
    public var isTrimmed: Bool {
        guard let trimRange, let duration = trimSourceDuration else { return false }
        return trimRange.lowerBound > 0.01 || trimRange.upperBound < duration - 0.01
    }
    
    public var pendingTrimRange: Range<Double>? { isTrimmed ? trimRange : nil }
    
    static let storing = DispatchQueue(label: "org.telegram.UnsentRecordings")

    public final func keep(in chat: ChatLocation, context: any AccountContextProtocol) -> DispatchGroup {
        let kept = DispatchGroup()
        guard !hasSubmitted else { return kept }
        let taken = takenDraft()
        kept.enter()
        taken.ready.notify(queue: Self.storing) { [self] in
            if let draft = taken.draft.with({ $0 }) { place = Self.store(draft, in: chat, context: context, at: place) ?? place }
            kept.leave()
        }
        return kept
    }

    final func takenDraft() -> (draft: Atomic<Draft?>, ready: DispatchGroup) {
        let draft = Atomic<Draft?>(value: nil), ready = DispatchGroup()
        ready.enter()
        takeDraft {
            _ = draft.swap($0)
            ready.leave()
        }
        return (draft, ready)
    }

    static func store(_ draft: Draft, in chat: ChatLocation, context: any AccountContextProtocol, at place: EngineMediaResource.Id? = nil) -> EngineMediaResource.Id? {
        guard chat.peerId.namespace != Namespaces.Peer.SecretChat else { return nil }
        let resources = context.engine.resources
        let place = place ?? EngineMediaResource.Id("\(name(draft.kind, chat))_\(UUID().uuidString)")
        let kept = places(in: chat, resources).filter { $0 != place } + [place]
        if let names = try? PropertyListEncoder().encode(kept.map(\.stringRepresentation)) {
            resources.storeResourceData(id: list(of: chat), data: names, synchronous: true)
        }
        resources.storeResourceData(id: place, data: draft.recording, synchronous: true)
        return places(in: chat, resources).contains(place) ? place : nil
    }

    public final func keptUntilSent(_ media: Signal<[MediaSenderContainer], NoError>, in chat: ChatLocation, context: any AccountContextProtocol) -> Signal<[MediaSenderContainer], NoError> {
        guard chat.peerId.namespace != Namespaces.Peer.SecretChat else { return media }
        let unsent = UnsentRecording(self, in: chat, context: context)
        return media |> deliverOnMainQueue |> mapToSignal(unsent.prepared) |> afterCompleted(unsent.finishedPreparing)
    }

    typealias Draft = (kind: String, recording: Data)

    func takeDraft(_ reply: @escaping (Draft?) -> Void) { reply(nil) }

    fileprivate static let voice = "voice-draft_#", voiceOnce = "voice-draft_#_once", video = "video-draft_#"

    private static func name(_ kind: String, _ chat: ChatLocation) -> String {
        kind.replacingOccurrences(of: "#", with: "\(chat.peerId.toInt64())_\(chat.threadId ?? 0)")
    }

    private static func list(of chat: ChatLocation) -> EngineMediaResource.Id { .init(name("recording-drafts_#", chat)) }

    private static func read(_ place: EngineMediaResource.Id, _ resources: TelegramEngine.Resources) -> Data? {
        resources.completedResourceStoragePath(id: place).flatMap {
            EngineMediaResource.ResourceData(path: $0, availableSize: 0, isComplete: true).read()
        }
    }

    private static func places(in chat: ChatLocation, _ resources: TelegramEngine.Resources) -> [EngineMediaResource.Id] {
        let listed = read(list(of: chat), resources).flatMap { try? PropertyListDecoder().decode([String].self, from: $0) } ?? []
        let earlier = [video, voiceOnce, voice].map { name($0, chat) }.filter { !listed.contains($0) }
        return (earlier + listed).map { .init($0) }.filter { resources.completedResourceStoragePath(id: $0) != nil }
    }

    public static func kept(in chat: ChatLocation, context: any AccountContextProtocol) -> ChatRecordingState? {
        guard chat.peerId.namespace != Namespaces.Peer.SecretChat else { return nil }
        let resources = context.engine.resources
        for id in places(in: chat, resources).reversed() {
            guard let recording = read(id, resources) else { continue }
            let restored = { _ = resources.removeCachedResources(ids: [id], force: true).start() }
            let isVideo = id.stringRepresentation.hasPrefix("video"), isVoiceOnce = id.stringRepresentation.hasPrefix(name(voiceOnce, chat))
            let state: ChatRecordingState? = isVideo ? ChatRecordingVideoState(recording, context: context, restored: restored) : ChatRecordingAudioState(recording, context: context, restored: restored)
            if isVoiceOnce { state?.isOneTime = true }
            state?.isResting = true
            if let state { return state }
        }
        return nil
    }

    public final func restore() { restoration?(); restoration = nil }
    public func start() {}
    public func stop() {}
    public func pause() {}
    public func resume() {}
    public func performTrim(_ range: Range<Double>) -> Signal<Bool, NoError> { .single(false) }
    public final func applyTrimAndResume() -> Signal<Bool, NoError> {
        return deferred { [weak self] in
            guard let self, !self.isCancelled, !self.isPreparingSubmission, !self.hasSubmitted, self.trimOperationId == nil else { return .single(false) }
            guard let range = self.pendingTrimRange else {
                self.updateTrimRange(nil)
                self.resume()
                return .single(true)
            }
            let sourceDuration = self.trimSourceDuration
            let operationId = UUID()
            self.trimOperationId = operationId
            let result = self.trim(range)
            return Signal { [weak self] subscriber in
                let cancelled = Atomic(value: false)
                let settle = { if self?.trimOperationId == operationId { self?.trimOperationId = nil } }
                let disposable = result.start(next: { success in
                    Queue.mainQueue().async {
                        settle()
                        let accepted = self?.accept(success, range, of: sourceDuration) == true && self?.isCancelled == false
                        guard !cancelled.with({ $0 }) else { return }
                        if accepted { self?.resume() }
                        subscriber.putNext(accepted)
                        subscriber.putCompletion()
                    }
                })
                return ActionDisposable {
                    _ = cancelled.swap(true)
                    disposable.dispose()
                    Queue.mainQueue().async(settle)
                }
            }
        }
    }
    fileprivate func trim(_ range: Range<Double>) -> Signal<Bool, NoError> { performTrim(range) |> then(.single(false)) |> take(1) }
    private func accept(_ success: Bool, _ range: Range<Double>, of sourceDuration: Double?) -> Bool {
        guard success, pendingTrimRange == range, trimSourceDuration == sourceDuration else { return false }
        updateTrimRange(nil)
        return true
    }
    public func updatePreviewTrim(_ range: Range<Double>, updatedEnd: Bool, applied: Bool) {}
    public func dispose() {}
    public func closeRecorderModal() {}
    public final func cancel() {
        isCancelled = true
        submissionDisposable.set(nil)
        isPreparingSubmission = false
        stop()
        dispose()
        closeRecorderModal()
    }
    public final func send(from chatInteraction: Any, via: AnalyticsRecordingJourney.Spec.SubmitVia) {
        guard !isCancelled, !hasSubmitted, !isPreparingSubmission, trimOperationId == nil else { return }
        isPreparingSubmission = true
        let request = analyticsRecordingJourney?.prepareSubmission(via: via)
        guard !isCancelled else { request?.end(); return }
        guard let range = pendingTrimRange else { return completeSubmission(from: chatInteraction, request: request) }
        let sourceDuration = trimSourceDuration
        let operation = MetaDisposable()
        submissionDisposable.set(operation)
        submissionState.set(.preparing)
        guard !isCancelled else { request?.end(); return }
        weak var destination = chatInteraction as AnyObject
        operation.set((trim(range) |> deliverOnMainQueue).start(next: { [weak self] success in
            guard let self, !self.isCancelled else { request?.end(); return }
            let accepted = self.accept(success, range, of: sourceDuration)
            guard let destination, accepted else {
                if destination == nil { request?.end() } else { request?.fail(.preparation) }
                self.isPreparingSubmission = false
                self.submissionState.set(.failed)
                return
            }
            self.completeSubmission(from: destination, request: request)
        }))
    }

    public final func claimDurationLimitData() -> Signal<[MediaSenderContainer], NoError>? {
        guard !isCancelled, !hasSubmitted, !isPreparingSubmission, trimOperationId == nil else { return nil }
        let recordedData = contextBoundData
        hasSubmitted = true
        claimedDurationLimitData = true
        return recordedData
    }

    private func completeSubmission(from chatInteraction: Any, request: AnalyticsRecordingRequest?) {
        guard !isCancelled, !hasSubmitted else { request?.end(); return }
        hasSubmitted = true
        isPreparingSubmission = false
        stop()
        let data = request?.observingPreparation(contextBoundData) ?? contextBoundData
        MediaRecorderHooks.setPendingRecording(chatInteraction, data, analyticsContext ?? Analytics.shared.unresolvedContext(), request)
        closeRecorderModal()
        closeOtherModals(in: chatInteraction)
        MediaRecorderHooks.clearRecordingState(chatInteraction)
    }

    public final func discard(from chatInteraction: Any, closingOtherModals: Bool = false) {
        cancel()
        if closingOtherModals { closeOtherModals(in: chatInteraction) }
        MediaRecorderHooks.clearRecordingState(chatInteraction)
    }

    private func closeOtherModals(in chatInteraction: Any) {
        if let chat = chatInteraction as? ChatInteractionProtocol { LoomModals.closeAll(in: chat.interactionContext.hostWindow) }
    }
    
    deinit { submissionDisposable.dispose() }
}

public final class ChatRecordingVideoState : ChatRecordingState {
    private struct Movies: Codable { let movies: [Data], seconds: [Double], trim: Range<Double>?, isOneTime: Bool }

    public let pipeline: VideoRecorderPipeline
    public let previewCommands: Promise<VideoRecorderPreviewCommand> = Promise()
    public private(set) var didRequestStop = false
    public convenience init(context: (any AccountContextProtocol), liveUpload:Bool, autohold: Bool) {
        let id:Int64 = arc4random64()
        let path = temporaryMediaPath("video_message", "mp4")
        self.init(pipeline: VideoRecorderPipeline(path: path, config: VideoMessageConfig.with(appConfiguration: context.appConfiguration), liveUploading: liveUpload ? PreUploadManager(path, engine: context.engine, id: id) : nil), autohold: autohold)
        if context.isPremium { shape = .init(rawValue: Int32(clamping: UserDefaults.settings.integer(forKey: "DVMLastShape"))) ?? .circle }
        pipeline.notStored = { MediaRecorderHooks.videoNotStored(context, $0, $1) }
    }

    init(pipeline: VideoRecorderPipeline, autohold: Bool) {
        self.pipeline = pipeline
        super.init(autohold: autohold)
    }

    fileprivate convenience init?(_ draft: Data, context: any AccountContextProtocol, restored: @escaping () -> Void) {
        guard let draft = try? PropertyListDecoder().decode(Movies.self, from: draft) else { return nil }
        self.init(context: context, liveUpload: false, autohold: true)
        isOneTime = draft.isOneTime
        updateTrimRange(draft.trim, duration: draft.seconds.reduce(0, +))
        restoration = { [pipeline] in pipeline.restore(draft.movies, seconds: draft.seconds, then: restored) }
    }

    override func takeDraft(_ reply: @escaping (ChatRecordingState.Draft?) -> Void) {
        pipeline.take { [trim = pendingTrimRange, isOneTime] takes in
            let draft = Movies(movies: takes.compactMap { FileManager.default.contents(atPath: $0.path) }, seconds: takes.map(\.seconds), trim: trim, isOneTime: isOneTime)
            let isWhole = !takes.isEmpty && draft.movies.count == takes.count
            reply(isWhole ? (try? PropertyListEncoder().encode(draft)).map { (Self.video, $0) } : nil)
        }
    }

    public var shape: TelegramMediaVideoDisplayMetadata.Shape = .circle {
        didSet { UserDefaults.settings.set(Int(shape.rawValue), forKey: "DVMLastShape") }
    }
    public override var isRoundVideo: Bool { true }
    
    public override var micLevel: Signal<Float, NoError> { pipeline.powerAndDuration.get() |> map { $0.0 } }
    
    public override var status: Signal<ChatRecordingStatus, NoError> {
        let pipeline = self.pipeline
        return pipeline.pausedInfo |> mapToSignal { paused -> Signal<ChatRecordingStatus, NoError> in
            if let paused { return .single(.paused(duration: paused.duration)) }
            return pipeline.powerAndDuration.get() |> map { .recording(duration: $0.1) }
        }
    }
    
    public override var canPause: Bool { true }
    
    public override var previewData: Signal<ChatRecordingPreviewData?, NoError> { pipeline.pausedInfo }
    
    public override var data: Signal<[MediaSenderContainer], NoError> {
        let isOneTime = self.isOneTime
        let trimRange = self.pendingTrimRange
        let shape = self.shape, pipeline = self.pipeline
        func container(path: String, duration: Int, id: Int64?) -> MediaSenderContainer {
            let side = CGFloat(pipeline.encodedSide)
            return VideoMessageSenderContainer(path: path, duration: duration, size: CGSize(width: side > 0 ? side : 200, height: side > 0 ? side : 200), id: id, isOneTime: isOneTime, shape: shape, fileOwner: pipeline.liveUploading)
        }
        return pipeline.statePromise.get() |> filter { state in
            switch state { case .finishRecording, .failed, .stopped: true; default: false }
        } |> take(1) |> mapToSignal { state -> Signal<[MediaSenderContainer], NoError> in
            guard case let .finishRecording(path, duration, id, _) = state else { return .complete() }
            guard let trimRange else { return .single([container(path: path, duration: duration, id: id)]) }
            return trimmedVideoFile(path, trimRange: trimRange) |> map { output in
                output.map { [container(path: $0.path, duration: Int($0.seconds.rounded(.up)), id: nil)] } ?? []
            }
        }
    }
    
    public override func start() { if !isResting { pipeline.start() } }
    public override func stop() {
        didRequestStop = true
        if isCancelled { dispose() } else { pipeline.stop() }
    }
    public override func pause() { pipeline.pause() }
    public override func resume() { isResting = false; pipeline.resume() }
    public override func performTrim(_ range: Range<Double>) -> Signal<Bool, NoError> { pipeline.applyTrim(range) }
    public override func updatePreviewTrim(_ range: Range<Double>, updatedEnd: Bool, applied: Bool) {
        let seekTo = updatedEnd && !applied ? range.upperBound : range.lowerBound
        previewCommands.set(.single(VideoRecorderPreviewCommand(trimRange: applied ? range : nil, seekTo: seekTo, play: applied)))
    }
    public override func dispose() { if !claimedDurationLimitData { pipeline.dispose() } }
    public override func closeRecorderModal() { VideoRecorderModal.close() }
}

public final class ChatRecordingAudioState : ChatRecordingState {
    private let queue = Queue()
    private var context: VoiceRecorder?
    private let micLevelValue = ValuePromise<Float>(0.0)
    private let recordingStateValue = ValuePromise<AudioRecordingState>(.paused(duration: 0.0))
    private let path: String
    private let upload: PreUploadManager?
    private let onNotStored: (Double?) -> Void
    public var startsDictation: Bool = false

    public override var micLevel: Signal<Float, NoError> { micLevelValue.get() }
    public override var status: Signal<ChatRecordingStatus, NoError> { recordingStateValue.get() |> map(\.offered) }
    public override var canPause: Bool { true }

    public override var previewData: Signal<ChatRecordingPreviewData?, NoError> {
        query(nil) { $0.takePreviewData() } |> map { voice in
            guard let voice, voice.duration > 0 else { return nil }
            let wave = (voice.displayWaveform ?? voice.waveform).map { AudioWaveform(samples: $0.samples, peak: $0.peak) }
            return ChatRecordingPreviewData(path: voice.path, duration: voice.duration, waveform: wave, thumb: nil)
        }
    }

    func takenRecordedData(notStored: @escaping (_ duration: Double, _ kept: Double) -> Void) -> Signal<RecordedAudioData?, NoError> {
        query(nil) { recorder in
            let voice = recorder.takeData()
            if let duration = recorder.unstoredDuration { notStored(duration, voice?.duration ?? 0) }
            return voice.map { voice in
                let wave = { (w: VoiceWaveform) in AudioWaveform(samples: w.samples, peak: w.peak) }
                return RecordedAudioData(duration: voice.duration, waveform: voice.waveform.map { wave($0).makeBitstream() }, displayWaveform: voice.displayWaveform.map(wave), id: voice.uploadId, path: voice.path)
            }
        }
    }

    public override var data: Signal<[MediaSenderContainer], NoError> {
        let shortest = ChatRecordingStatus.shortestVoice
        let ready = pendingTrimRange.map(trim) ?? .single(true)
        return ready |> mapToSignal { [isOneTime, path, upload, onNotStored] ready in
            guard ready else { return .single([]) }
            return self.takenRecordedData(notStored: { if $0 > shortest { onNotStored($1 > shortest ? $1 : nil) } }) |> map { value in
                guard let value, value.duration > shortest else {
                    removeFile(at: path)
                    return []
                }
                return [VoiceSenderContainer(data: value, id: value.id, isOneTime: isOneTime, fileOwner: upload)]
            }
        }
    }

    public convenience init(context: (any AccountContextProtocol), liveUpload: Bool, autohold: Bool) {
        let path = temporaryMediaPath("voice_message", "ogg")
        let upload = liveUpload ? PreUploadManager(path, engine: context.engine, id: arc4random64()) : nil
        self.init(path: path, upload: upload, autohold: autohold) { MediaRecorderHooks.recordingNotStored(context, $0) }
    }

    init(path: String, upload: PreUploadManager?, autohold: Bool, onNotStored: @escaping (Double?) -> Void = { _ in }) {
        (self.path, self.upload, self.onNotStored) = (path, upload, onNotStored)
        super.init(autohold: autohold)
        let (level, state, queue) = (micLevelValue, recordingStateValue, self.queue)
        queue.async {
            self.context = VoiceRecorder(path: path, queue: queue.queue, codec: OggOpusVoiceCodec(packets: VoicePackets.codec), devices: Platform.current.captureDevices, upload: upload,
                                         reportLevel: { level.set($0) }, reportState: { state.set($0) })
        }
    }

    private func perform(_ f: @escaping (VoiceRecorder) -> Void) { queue.async { _ = self.context.map(f) } }

    private func query<T>(_ fallback: T, _ f: @escaping (VoiceRecorder) -> T) -> Signal<T, NoError> {
        Signal { subscriber in
            self.queue.async {
                subscriber.putNext(self.context.map(f) ?? fallback)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    fileprivate convenience init(_ voice: Data, context: any AccountContextProtocol, restored: @escaping () -> Void) {
        self.init(context: context, liveUpload: false, autohold: true)
        restoration = { [weak self] in self?.perform { if $0.restore(voice) { restored() } } }
    }

    override func takeDraft(_ reply: @escaping (ChatRecordingState.Draft?) -> Void) {
        perform { [kind = isOneTime ? Self.voiceOnce : Self.voice, range = pendingTrimRange, startsDictation, hasSubmitted] in
            let voice = startsDictation ? nil : $0.finished(range)
            if !hasSubmitted { $0.discard() }
            reply(voice.map { (kind, $0) })
        }
    }

    public override func start() { perform { $0.start() } }
    public override func stop() { perform { $0.stop() } }
    public override func pause() { perform { $0.pause() } }
    public override func resume() { isResting = false; perform { $0.resume() } }
    public override func performTrim(_ range: Range<Double>) -> Signal<Bool, NoError> { query(false) { $0.applyTrim(range) } }
    public func compressedSnapshot() -> Signal<Data?, NoError> { query(nil) { $0.compressedSnapshot() } }
    public func beginPCMTap(id: UUID, _ tap: @escaping (Data) -> Void) -> Signal<Data?, NoError> { query(nil) { $0.beginPCMTap(id: id, tap) } }
    public func finishPCMTap(id: UUID) -> Signal<Data, NoError> { query(Data()) { $0.endPCMTap(id: id) } }
    public func endPCMTap(id: UUID) { perform { _ = $0.endPCMTap(id: id) } }
    public override func dispose() { perform { $0.discard() } }

    deinit {
        let context = Atomic(value: self.context)
        self.context = nil
        queue.async {
            context.swap(nil)?.stop()
        }
    }
}
