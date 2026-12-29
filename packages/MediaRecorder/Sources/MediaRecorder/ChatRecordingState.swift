import AppAnalytics; import Foundation; import LoomCore; import Strings; import FoundationUtils
import SwiftSignalKit; import PlatformServices
import TelegramTheme
import TelegramCore
import TelegramContext
import TelegramUtils
import OnDeviceSpeech
import ChatModeTypes
import InputDataUI
import VideoMessageRules
import VoiceRecording
public typealias ChatRecordingProblem = VoiceRecordingProblem

public enum ChatRecordingStatus : Equatable {
    case paused(duration: Double)
    case recording(duration: Double)
    case interrupted(ChatRecordingProblem, duration: Double)

    static let shortestVoice = 0.5

    init(_ voice: AudioRecordingState) {
        switch voice {
        case let .paused(duration): self = .paused(duration: duration)
        case let .recording(duration, _): self = .recording(duration: duration)
        case let .interrupted(problem, duration): self = .interrupted(problem, duration: duration > Self.shortestVoice ? duration : 0)
        }
    }
}

private func trimmedVideoFile(_ path: String, trimRange: Range<Double>) -> Signal<VideoMessageMachine.Take?, NoError> {
    joinedVideo([path], range: trimRange, to: temporaryMediaPath("video_message_part", "mp4")) |> deliverOnMainQueue |> map { output in
        if output != nil { removeFile(at: path) }
        return output
    }
}

public enum ChatRecordingSubmissionState {
    case idle
    case preparing
    case failed
}

public struct ChatRecordingPreviewData : ValueEquatable {
    public let path: String
    public let duration: Double
    public let waveform: AudioWaveform?
    public let thumb: LoomPixelImage?
    
    public func isValueEqual(to rhs: ChatRecordingPreviewData) -> Bool {
        let lhs = self
        return lhs.path == rhs.path && lhs.duration == rhs.duration && lhs.waveform == rhs.waveform && lhs.thumb === rhs.thumb
    }
    public init(path: String, duration: Double, waveform: AudioWaveform?, thumb: LoomPixelImage?) {
        self.path = path
        self.duration = duration
        self.waveform = waveform
        self.thumb = thumb
    }
}


open class ChatRecordingState : ValueEquatable {
    public func isValueEqual(to rhs: ChatRecordingState) -> Bool {
        return self === rhs
    }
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
    public private(set) var isPreparingSubmission = false
    public let submissionState = ValuePromise<ChatRecordingSubmissionState>(.idle)
    private var hasSubmitted = false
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
        self.trimRange = range
        if let duration {
            self.trimSourceDuration = duration
        }
    }
    
    public var isTrimmed: Bool {
        guard let trimRange, let duration = trimSourceDuration else {
            return false
        }
        return trimRange.lowerBound > 0.01 || trimRange.upperBound < duration - 0.01
    }
    
    public var pendingTrimRange: Range<Double>? {
        return isTrimmed ? trimRange : nil
    }
    
    public func start() {}
    public func stop() {}
    public func pause() {}
    public func resume() {}
    public func performTrim(_ range: Range<Double>) -> Signal<Bool, NoError> {
        return .single(false)
    }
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
    private func trim(_ range: Range<Double>) -> Signal<Bool, NoError> { performTrim(range) |> then(.single(false)) |> take(1) }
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
        guard let chat = chatInteraction as? ChatInteractionProtocol else { return }
        LoomModals.closeAll(in: chat.interactionContext.hostWindow)
    }
    
    deinit {
        submissionDisposable.dispose()
    }
}

public final class ChatRecordingVideoState : ChatRecordingState {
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

    public var shape: TelegramMediaVideoDisplayMetadata.Shape = .circle {
        didSet { UserDefaults.settings.set(Int(shape.rawValue), forKey: "DVMLastShape") }
    }
    public override var isRoundVideo: Bool { true }
    
    public override var micLevel: Signal<Float, NoError> { pipeline.powerAndDuration.get() |> map { $0.0 } }
    
    public override var status: Signal<ChatRecordingStatus, NoError> {
        let pipeline = self.pipeline
        return pipeline.pausedInfo |> mapToSignal { paused -> Signal<ChatRecordingStatus, NoError> in
            if let paused {
                return .single(.paused(duration: paused.duration))
            }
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
            switch state {
            case .finishRecording, .failed, .stopped:
                return true
            default:
                return false
            }
        } |> take(1) |> mapToSignal { state -> Signal<[MediaSenderContainer], NoError> in
            guard case let .finishRecording(path, duration, id, _) = state else {
                return .complete()
            }
            guard let trimRange else {
                return .single([container(path: path, duration: duration, id: id)])
            }
            return trimmedVideoFile(path, trimRange: trimRange) |> map { output in
                output.map { [container(path: $0.path, duration: Int($0.seconds.rounded(.up)), id: nil)] } ?? []
            }
        }
    }
    
    public override func start() { pipeline.start() }
    public override func stop() {
        didRequestStop = true
        if isCancelled { dispose() } else { pipeline.stop() }
    }
    public override func pause() { pipeline.pause() }
    public override func resume() { pipeline.resume() }
    public override func performTrim(_ range: Range<Double>) -> Signal<Bool, NoError> {
        return pipeline.applyTrim(range)
    }
    public override func updatePreviewTrim(_ range: Range<Double>, updatedEnd: Bool, applied: Bool) {
        let seekTo = updatedEnd && !applied ? range.upperBound : range.lowerBound
        previewCommands.set(.single(VideoRecorderPreviewCommand(trimRange: applied ? range : nil, seekTo: seekTo, play: applied)))
    }
    public override func dispose() {
        if !claimedDurationLimitData {
            pipeline.dispose()
        }
    }
    public override func closeRecorderModal() {
        VideoRecorderModal.close()
    }
}

public final class ChatRecordingAudioState : ChatRecordingState {
    private let recorder:ManagedAudioRecorder
    private let path: String
    private let upload: PreUploadManager?
    private let context: any AccountContextProtocol
    public var startsDictation: Bool = false
    public private(set) var isResting = false

    public override var micLevel: Signal<Float, NoError> { recorder.micLevel }
    
    public override var status: Signal<ChatRecordingStatus, NoError> { recorder.recordingState |> map { ChatRecordingStatus($0) } }
    
    public override var canPause: Bool { true }
    
    public override var previewData: Signal<ChatRecordingPreviewData?, NoError> {
        return recorder.previewData() |> map { value in
            guard let value, value.duration > 0 else {
                return nil
            }
            let waveform = value.displayWaveform ?? value.waveform.map { AudioWaveform(bitstream: $0, bitsPerSample: 5) }
            return ChatRecordingPreviewData(path: value.path, duration: value.duration, waveform: waveform, thumb: nil)
        }
    }
    
    public override var data: Signal<[MediaSenderContainer], NoError> {
        let isOneTime = self.isOneTime
        let recorder = self.recorder
        let path = self.path, upload = self.upload, context = self.context, shortest = ChatRecordingStatus.shortestVoice
        let takeMedia: () -> Signal<[MediaSenderContainer], NoError> = {
            return recorder.takenRecordedData(notStored: { if $0 > shortest { MediaRecorderHooks.recordingNotStored(context, $1 > shortest ? $1 : nil) } }) |> map { value in
                guard let value, value.duration > shortest else {
                    removeFile(at: path)
                    return []
                }
                return [VoiceSenderContainer(data: value, id: value.id, isOneTime: isOneTime, fileOwner: upload)]
            }
        }
        guard let trimRange = pendingTrimRange else {
            return takeMedia()
        }
        return performTrim(trimRange) |> then(.single(false)) |> take(1) |> mapToSignal { success in
            guard success else { return .single([]) }
            return takeMedia()
        }
    }
    
    public init(context: (any AccountContextProtocol), liveUpload: Bool, autohold: Bool) {
        let id = arc4random64()
        let path = temporaryMediaPath("voice_message", "ogg")
        self.path = path
        self.context = context
        upload = liveUpload ? PreUploadManager(path, engine: context.engine, id: id) : nil
        recorder = ManagedAudioRecorder(liveUploading: upload, path: path)
        super.init(autohold: autohold)
    }

    private static func draft(_ chat: ChatLocation, once: Bool) -> EngineMediaResource.Id {
        EngineMediaResource.Id("voice-draft_\(chat.peerId.toInt64())_\(chat.threadId ?? 0)\(once ? "_once" : "")")
    }

    public static func kept(in chat: ChatLocation, context: any AccountContextProtocol) -> ChatRecordingAudioState? {
        guard chat.peerId.namespace != Namespaces.Peer.SecretChat else { return nil }
        for once in [false, true] {
            let id = draft(chat, once: once), resources = context.engine.resources
            guard let path = resources.completedResourceStoragePath(id: id),
                  let voice = EngineMediaResource.ResourceData(path: path, availableSize: 0, isComplete: true).read() else { continue }
            let state = ChatRecordingAudioState(context: context, liveUpload: false, autohold: true)
            (state.isOneTime, state.isResting) = (once, true)
            state.recorder.perform { if $0.restore(voice) { _ = resources.removeCachedResources(ids: [id], force: true).start() } }
            return state
        }
        return nil
    }

    public func keep(in chat: ChatLocation, until deadline: DispatchTime) {
        let id = Self.draft(chat, once: isOneTime), resources = context.engine.resources, stored = DispatchSemaphore(value: 0)
        recorder.perform { [range = pendingTrimRange] in
            if chat.peerId.namespace != Namespaces.Peer.SecretChat, let voice = $0.finished(range) { resources.storeResourceData(id: id, data: voice, synchronous: true) }
            $0.discard()
            stored.signal()
        }
        _ = stored.wait(timeout: deadline)
    }

    public override func start() { recorder.perform { $0.start() } }
    public override func stop() { recorder.perform { $0.stop() } }
    public override func pause() { recorder.perform { $0.pause() } }
    public override func resume() {
        isResting = false
        recorder.perform { $0.resume() }
    }
    
    public override func performTrim(_ range: Range<Double>) -> Signal<Bool, NoError> {
        return recorder.query(false) { $0.applyTrim(range) }
    }

    public func compressedSnapshot() -> Signal<Data?, NoError> {
        return recorder.query(nil) { $0.compressedSnapshot() }
    }

    public func beginPCMTap(id: UUID, _ tap: @escaping (Data) -> Void) -> Signal<Data?, NoError> {
        return recorder.query(nil) { $0.beginPCMTap(id: id, tap) }
    }

    public func finishPCMTap(id: UUID) -> Signal<Data, NoError> {
        return recorder.query(Data()) { $0.endPCMTap(id: id) }
    }

    public func endPCMTap(id: UUID) {
        recorder.perform { _ = $0.endPCMTap(id: id) }
    }
    
    public override func dispose() { recorder.perform { $0.discard() } }
    deinit {
        recorder.perform { $0.stop() }
    }
}
