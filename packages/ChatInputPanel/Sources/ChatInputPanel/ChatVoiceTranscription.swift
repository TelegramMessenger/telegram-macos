import Foundation
import InputDataUI
import InAppSettings
import AppAnalytics
import ChatCore
import ChatHistoryModel
import SwiftSignalKit
import InputView
import InputTextView
import OnDeviceSpeech
import MediaRecorder
import TelegramCore
import TelegramContext
import LoomCore; import PlatformServices
import Localization

private func logComposer(_ text: @autoclosure () -> String) {
    Logger.shared.log("AudioFileTranscription", text())
}

private func requestSpeechRecognitionPermission() -> Signal<Bool, NoError> {
    Signal { subscriber in
        Platform.current.speech.requestAuthorization { granted in
            subscriber.putNext(granted)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    } |> deliverOnMainQueue
}

public protocol ChatVoiceTranscriptionPanelHost: AnyObject {
    var transcriptionEditor: InputEditingSession? { get }
    func updateTranscriptionLevel(_ level: CGFloat)
    func animateTranscriptionButton(from origin: ChatDictationButtonOrigin)
    func hideTranscriptionView(animated: Bool)
    func showDictationEnhanceLoom(_ loom: ChatDictationEnhanceLoom) -> Bool
    func hideDictationEnhanceLoom(_ loom: ChatDictationEnhanceLoom, animated: Bool)
    func showTranscriptionAura(context: any AccountContextProtocol) -> ChatVoiceTranscriptionLoom?
}

public final class ChatVoiceTranscription: ChatVoiceDictation {
    public enum Audio {
        case recording(ChatRecordingAudioState)
        case clip(Data, trimRange: Range<Double>?)
    }

    public enum Action {
        case edit
        case cancel
    }

    public enum Phase: Equatable { case idle, preparing, listening, finishing, finished }

    private weak var chatInteraction: ChatInteraction?
    private weak var host: (any ChatVoiceTranscriptionPanelHost)?
    private var aura: ChatVoiceTranscriptionLoom?
    private var showsTranscription = false
    private var engine: ChatDictationEngine?
    private let permissionDisposable = MetaDisposable(), clipDisposable = MetaDisposable()
    private var token: Int = 0
    private var text: String = ""
    private var chatLanguage: String?
    private var suggestedLanguages: [String] = []
    private var closeClipRecorder: (() -> Bool)?
    private var pendingAction: Action?
    private var analyticsContext: AnalyticsContext?
    private var recordingJourney: AnalyticsRecordingJourney?
    private var analyticsPresentation: AnalyticsPresentation?
    private var audio: Audio?
    private var onEnd: (() -> Void)?
    private var composerBase: ChatTextInputState?
    private var insertion: ChatInputDictationInsertion?
    private var sessionStart: Int?
    private var updatingComposer = false
    private var textEffect: ChatDictationTextEffect?
    private var enhancer: ChatDictationEnhancer?
    private var didPlayStartFeedback = false

    private(set) var phase: Phase = .idle

    public init(chatInteraction: ChatInteraction, panelHost: any ChatVoiceTranscriptionPanelHost) {
        self.chatInteraction = chatInteraction
        self.host = panelHost
    }

    deinit {
        permissionDisposable.dispose()
        clipDisposable.dispose()
        engine?.cancel()
    }

    private static var hasSystemSpeech: Bool { Platform.current.speech.isSupported }

    public static var isLiveDictationSupported: Bool { hasSystemSpeech || SpeechModels.shared.isAvailable }

    public static var isLiveDictationEnabled: Bool { isLiveDictationSupported && SpeechModels.shared.transcribesWhileRecording }

    public static func showsRecorderButton(isPaused: Bool, isSecretChat: Bool) -> Bool {
        let nativeAvailable = isPaused ? isLiveDictationSupported : isLiveDictationEnabled
        return ChatRecordedAudioTranscriptionPolicy.showsRecorderButton(nativeAvailable: nativeAvailable, isPaused: isPaused, isSecretChat: isSecretChat)
    }

    static func canTranscribeClip(isSecretChat: Bool) -> Bool {
        return ChatRecordedAudioTranscriptionPolicy.canTranscribe(nativeAvailable: isLiveDictationSupported, isSecretChat: isSecretChat)
    }

    public var isActive: Bool { phase != .idle }

    func animateButton(from origin: ChatDictationButtonOrigin) {
        guard phase == .preparing || phase == .listening else { return }
        host?.animateTranscriptionButton(from: origin)
    }

    private var window: HandlerWindow? { chatInteraction?.context.window }

    private static func dictationChatLanguageSignal(for chatInteraction: ChatInteraction) -> Signal<String?, NoError> {
        if let floor = chatInteraction.hiddenChatsFloor {
            return chatDictationLanguage(visibleHistory: hiddenChatsVisibleHistory(context: chatInteraction.context, peerId: chatInteraction.peerId, threadId: chatInteraction.chatLocation.threadId, floor: floor))
        }
        return chatDictationLanguage(engine: chatInteraction.context.engine, peerId: chatInteraction.peerId)
    }

    func transcribeToComposer(recorder: ChatRecordingAudioState, analyticsContext: AnalyticsContext, journey: AnalyticsRecordingJourney?, closeRecorder: @escaping () -> Bool) {
        let isSecretChat = chatInteraction?.isSecretChat ?? true
        guard !isActive, !recorder.isCancelled, Self.canTranscribeClip(isSecretChat: isSecretChat) else { return }
        let trimRange = recorder.pendingTrimRange
        clipDisposable.set((recorder.compressedSnapshot() |> take(1) |> deliverOnMainQueue).start(next: { [weak self] clip in
            guard let self, let clip, !clip.isEmpty, !recorder.isCancelled else { return }
            self.start(analyticsContext: analyticsContext, journey: journey, audio: .clip(clip, trimRange: trimRange), closeRecorder: closeRecorder)
        }))
    }

    public func start(analyticsContext: AnalyticsContext, journey: AnalyticsRecordingJourney?, audio: Audio, onEnd: (() -> Void)? = nil, closeRecorder: (() -> Bool)? = nil) {
        switch audio {
        case .recording: guard Self.isLiveDictationEnabled else { return }
        case .clip: guard Self.canTranscribeClip(isSecretChat: chatInteraction?.isSecretChat ?? true) else { return }
        }
        cancelEnhance()
        if phase != .idle { dismiss(animated: false) }
        self.audio = audio
        self.closeClipRecorder = closeRecorder
        self.onEnd = onEnd
        self.analyticsContext = analyticsContext
        self.recordingJourney = journey
        journey?.beginTranscription()
        self.analyticsPresentation = analyticsContext.beginPresentation()
        token += 1
        let token = self.token
        text = ""
        chatLanguage = nil
        suggestedLanguages = []
        phase = .preparing
        didPlayStartFeedback = false
        prepareComposer()
        if case .clip = audio { pendingAction = .edit } else { pendingAction = nil }
        showView()

        if case let .clip(clip, trimRange) = audio { return startRecordedTranscription(clip, trimRange: trimRange, token: token) }
        guard #available(macOS 10.15, *) else { return }

        if SpeechModels.shared.isAvailable, let chatInteraction {
            let source = ChatDictationRecordingSource(audio: audio)
            let engine = ChatOnDeviceDictation(source: source, account: chatInteraction.context.account, peerId: chatInteraction.peerId)
            begin(with: engine, token: token)
            return
        }

        let detectedLanguage = chatInteraction.map(Self.dictationChatLanguageSignal) ?? .single(nil)
        let suggestions = chatInteraction.map { $0.context.engine.messages.getTranscriptionLanguages(peerId: $0.peerId) } ?? .single([])
        permissionDisposable.set(combineLatest(queue: .mainQueue(), analyticsContext.preservingPresentation(requestSpeechRecognitionPermission()), detectedLanguage, suggestions).start(next: { [weak self] granted, chatLanguage, suggestions in
            guard let self, self.token == token, self.phase == .preparing else { return }
            self.recordingJourney?.permissionResolved(granted: granted)
            if granted {
                self.chatLanguage = chatLanguage
                self.suggestedLanguages = suggestions
                self.createEngine(token: token)
            } else {
                self.fail(.speechDenied)
            }
        }))
    }

    private func startRecordedTranscription(_ clip: Data, trimRange: Range<Double>?, token: Int) {
        guard let chatInteraction else { return dismiss(animated: false) }
        phase = .finishing
        let isSecretChat = chatInteraction.isSecretChat
        logComposer("recorded session started token=\(token) nativeAvailable=\(Self.isLiveDictationSupported)")
        aura?.setListening(false, animated: true)
        let native: (() -> Signal<String, ChatDictationError>)?
        if Self.hasSystemSpeech {
            native = { [weak self] in
                let language = Self.dictationChatLanguageSignal(for: chatInteraction)
                let suggestions = chatInteraction.context.engine.messages.getTranscriptionLanguages(peerId: chatInteraction.peerId)
                return combineLatest(queue: .mainQueue(), requestSpeechRecognitionPermission(), language, suggestions)
                |> castError(ChatDictationError.self)
                |> mapToSignal { [weak self] granted, language, suggestions -> Signal<String, ChatDictationError> in
                    guard let self, self.token == token, self.phase == .finishing else { return .never() }
                    self.recordingJourney?.permissionResolved(granted: granted)
                    guard granted else { return .fail(.speechDenied) }
                    self.chatLanguage = language
                    self.suggestedLanguages = suggestions
                    let source = ChatDictationRecordingSource(audio: .clip(clip, trimRange: trimRange), sampleRate: 48_000)
                    return nativeRecordedAudioTranscription { completion in
                        ChatDictationEngineFactory.make(selection: ChatInputDictationLanguage.selected, chatLanguage: language, suggestedLanguages: suggestions, requiresOnDevice: isSecretChat, source: source, completion: completion)
                    }
                }
            }
        } else if #available(macOS 10.15, *), SpeechModels.shared.isAvailable {
            native = {
                let source = ChatDictationRecordingSource(audio: .clip(clip, trimRange: trimRange))
                let engine = ChatOnDeviceDictation(source: source, account: chatInteraction.context.account, peerId: chatInteraction.peerId)
                return nativeRecordedAudioTranscription { $0(.success(engine)) }
            }
        } else {
            native = nil
        }
        let signal = transcribeRecordedAudio(native: native, server: {
            logComposer("server fallback selected")
            let request = prepareAudioFileTranscription(clip, trimRange: trimRange)
            |> mapToSignal { data, duration in
                return chatInteraction.context.engine.messages.transcribeAudioFile(data: data, duration: duration)
            }
            return finalRecordedAudioTranscript(request)
        }, isSecretChat: isSecretChat)
        let cancellable = deliverRecordedAudioTranscription(signal, cancelled: { [weak self] in
            guard let self, self.token == token, self.phase == .finishing else { return }
            self.dismiss(animated: true, keepsRecording: true)
        })
        let progress = window.map { pendingToast(cancellable, for: $0) } ?? cancellable
        permissionDisposable.set((progress |> deliverOnMainQueue).start(next: { [weak self] text in
            guard let self, self.token == token, self.phase == .finishing else { return }
            logComposer("recorded response characters=\(text.utf16.count)")
            if let closeRecorder = self.closeClipRecorder {
                let closed = closeRecorder()
                logComposer("recorder close accepted=\(closed)")
                if !closed { return self.dismiss(animated: false) }
            }
            self.closeClipRecorder = nil
            self.text = text
            self.engineFinished(nil)
            logComposer("completion finished composerCharacters=\(chatInteraction.presentation.effectiveInput.inputText.utf16.count)")
        }, error: { [weak self] error in
            guard let self, self.token == token else { return }
            self.recordedTranscriptionFailed(error)
        }))
    }

    private func recordedTranscriptionFailed(_ error: ChatRecordedAudioTranscriptionError) {
        logComposer("session failed reason=\(error)")
        let window = self.window
        let analyticsContext = self.analyticsContext ?? Analytics.shared.unresolvedContext()
        dismiss(animated: true, keepsRecording: true)
        if let window { ChatTranscriptionNotice(error).show(for: window, analyticsContext: analyticsContext) }
    }

    @available(macOS 10.15, *)
    private func createEngine(token: Int) {
        guard let audio else { return fail(.unavailable) }
        let requiresOnDevice = chatInteraction?.isSecretChat == true
        let source = ChatDictationRecordingSource(audio: audio)
        ChatDictationEngineFactory.make(selection: ChatInputDictationLanguage.selected, chatLanguage: chatLanguage, suggestedLanguages: suggestedLanguages, requiresOnDevice: requiresOnDevice, source: source, completion: { [weak self] result in
            guard let self, self.token == token, self.phase == .preparing else {
                if case let .success(engine) = result { engine.cancel() }
                return
            }
            switch result {
            case let .success(engine): self.begin(with: engine, token: token)
            case let .failure(error): self.fail(error)
            }
        })
    }

    func begin(with engine: ChatDictationEngine, token: Int) {
        engine.onTranscript = { [weak self] text in
            guard let self, self.token == token else { return }
            self.text = text
            self.refresh()
        }
        engine.onLevel = { [weak self] level in
            guard let self, self.token == token, self.phase == .listening else { return }
            self.aura?.updateLevel(level)
            self.host?.updateTranscriptionLevel(level)
        }
        engine.onFinish = { [weak self] error in
            guard let self, self.token == token else { return }
            self.engineFinished(error)
        }
        self.engine = engine
        engine.start()
        phase = .listening
        if !didPlayStartFeedback, case let .recording(recorder)? = audio, recorder.startsDictation {
            didPlayStartFeedback = true
            ChatDictationFeedback.started()
        }
        refresh()
    }

    private func engineFinished(_ error: ChatDictationError?) {
        engine = nil
        if let error, text.isEmpty { return fail(error) }
        phase = .finished
        refresh()
        if let action = pendingAction {
            pendingAction = nil
            complete(action)
        } else if text.isEmpty {
            dismiss(animated: true, keepsRecording: true)
        }
    }

    func recordingStopped() {
        guard isActive else { return }
        if case .cancel? = pendingAction { return }
        switch phase {
        case .preparing:
            token += 1
            permissionDisposable.set(nil)
            phase = .finished
            aura?.setListening(false, animated: true)
            fallthrough
        case .finished:
            let action = pendingAction ?? .edit
            pendingAction = nil
            complete(action)
        case .listening:
            if pendingAction == nil { pendingAction = .edit }
            phase = .finishing
            refresh()
            engine?.stop()
        case .idle, .finishing: break
        }
    }

    public func perform(_ action: Action) {
        pendingAction = action
        switch action {
        case .cancel:
            recordingJourney?.cancel()
            if closeClipRecorder == nil {
                restoreComposer()
                discardRecording()
            }
            dismiss(animated: true)
        case .edit:
            if closeClipRecorder != nil { return }
            discardRecording()
            recordingStopped()
        }
    }

    private func complete(_ action: Action) {
        let text = self.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let chatInteraction else { return dismiss(animated: false) }
        switch action {
        case .edit:
            updateComposer()
            let effect = textEffect
            let inserted = insertion.map { ChatInputDictationText.sessionRange($0.insertedRange(self.text), from: sessionStart) }
            if !text.isEmpty { recordingJourney?.draftInserted() }
            chatInteraction.focusInputField()
            dismiss(animated: true)
            if !text.isEmpty {
                if let inserted { effect?.finish(range: inserted) }
                ChatDictationFeedback.finished()
                if let inserted { offerEnhance(effect: effect, range: inserted) }
            }
        case .cancel: dismiss(animated: true)
        }
    }

    private func discardRecording() {
        if let chatInteraction, let recorder = chatInteraction.presentation.recordingState, !recorder.isCancelled {
            recorder.discard(from: chatInteraction)
        }
    }

    public func stopForNavigation() {
        cancelEnhance()
        guard isActive else { return }
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { recordingJourney?.draftInserted() }
        token += 1
        phase = .idle
        discardRecording()
        dismiss(animated: false)
    }

    public func dismiss(animated: Bool, keepsRecording: Bool = false) {
        cancelEnhance()
        token += 1
        permissionDisposable.set(nil)
        clipDisposable.set(nil)
        closeClipRecorder = nil
        engine?.cancel()
        engine = nil
        pendingAction = nil
        phase = .idle
        text = ""
        if showsTranscription {
            showsTranscription = false
            aura = nil
            host?.hideTranscriptionView(animated: animated)
        }
        if !keepsRecording { recordingJourney?.discard() }
        recordingJourney = nil
        analyticsPresentation?.end()
        analyticsPresentation = nil
        analyticsContext = nil
        audio = nil
        composerBase = nil
        insertion = nil
        sessionStart = nil
        textEffect = nil
        let onEnd = self.onEnd
        self.onEnd = nil
        onEnd?()
    }

    private func fail(_ error: ChatDictationError) {
        let analyticsContext = self.analyticsContext ?? Analytics.shared.unresolvedContext()
        let presentation = analyticsContext.beginPresentation()
        switch error {
        case .microphoneDenied, .speechDenied: recordingJourney?.blocked(.permission)
        default: recordingJourney?.blocked(.preparation)
        }
        restoreComposer()
        dismiss(animated: true, keepsRecording: true)
        if let window { ChatTranscriptionNotice(.native(error)).show(for: window, analyticsContext: analyticsContext) }
        presentation.end()
    }

    private func showView() {
        guard let host, let chatInteraction else { return }
        let aura = host.showTranscriptionAura(context: chatInteraction.context)
        self.aura = aura
        showsTranscription = true
        if let editor = host.transcriptionEditor {
            textEffect = ChatDictationTextEffect(editor: editor, animationsEnabled: !chatInteraction.context.isLite(.animations))
        } else {
            textEffect = nil
        }
        chatInteraction.focusInputField()
        aura?.setListening(true, animated: true)
    }

    public func composerDidUpdate(_ input: ChatTextInputState) {
        enhancer?.inputDidChange(input)
        guard isActive, !updatingComposer, let chatInteraction else { return }
        textEffect?.cancelReveal()
        let current = chatInteraction.presentation.effectiveInput
        let isEdited = input.inputText != current.inputText || input.attributes != current.attributes
        guard isEdited || input.selectionRange != current.selectionRange else { return }
        if isEdited { composerBase = input }
        insertion = makeInsertion(input, consumedTranscript: text)
        sessionStart = nil
    }

    private func offerEnhance(effect: ChatDictationTextEffect?, range: NSRange) {
        guard let chatInteraction, let host, ChatDictationEnhancer.canOffer(chatInteraction: chatInteraction, range: range),
              let enhancer = ChatDictationEnhancer(chatInteraction: chatInteraction, host: host, effect: effect, range: range) else { return }
        enhancer.onEnd = { [weak self, weak enhancer] in
            if let self, let enhancer, self.enhancer === enhancer { self.enhancer = nil }
        }
        self.enhancer = enhancer
        enhancer.show(after: 0.35)
    }

    private func cancelEnhance() {
        let enhancer = self.enhancer
        self.enhancer = nil
        enhancer?.cancel()
    }

    func prepareComposer() {
        composerBase = chatInteraction?.presentation.effectiveInput
        insertion = composerBase.map { makeInsertion($0) }
        sessionStart = insertion?.start
    }

    private func makeInsertion(_ input: ChatTextInputState, consumedTranscript: String = "") -> ChatInputDictationInsertion {
        return ChatInputDictationInsertion(text: input.textInputState(), selection: input.selectionRange, consumedTranscript: consumedTranscript, excludingAttribute: { attribute in
            switch attribute {
            case .animated, .uid, .url: return true
            default: return false
            }
        })
    }

    private func updateComposer() {
        guard let insertion, let chatInteraction else { return }
        let state = insertion.compose(text).text.textInputState()
        guard state != chatInteraction.presentation.effectiveInput else { return }
        let previousText = chatInteraction.presentation.effectiveInput.inputText
        updatingComposer = true
        chatInteraction.updateEffectiveInputState(state)
        updatingComposer = false
        textEffect?.revealChange(from: previousText, to: state.inputText)
    }

    private func restoreComposer() {
        guard let base = composerBase, let chatInteraction else { return }
        updatingComposer = true
        chatInteraction.updateEffectiveInputState(base)
        updatingComposer = false
    }

    private func refresh() {
        updateComposer()
        aura?.setListening(phase == .listening || phase == .preparing, animated: true)
    }

    func languageMenuData(recordedAudio: Bool) -> [String: Value] {
        guard recordedAudio else {
            return ["live": .bool(Self.isLiveDictationEnabled), "active": .bool(isActive),
                    "recording": .bool(chatInteraction?.presentation.recordingState != nil),
                    "shortcut": .string(ChatDictationShortcut.current.rawValue), "shortcutKey": .string(Shortcuts.shared.shortcuts(for: "edit_media").first?.text ?? "")]
        }
        guard Self.hasSystemSpeech else { return ["recorded": true] }
        typealias Factory = ChatDictationEngineFactory
        let supported = Factory.supportedIdentifiers
        let preferences = Factory.automaticPreferences(chatLanguage: chatLanguage, suggestedLanguages: suggestedLanguages)
        let preferred = ChatInputDictationText.automaticLocales(preferred: preferences, supported: supported, limit: .max)
        let automatic = Factory.automaticIdentifiers(candidates: Array(preferred.prefix(4)), requiresOnDevice: chatInteraction?.isSecretChat == true)
        let selection = ChatInputDictationLanguage.selected
        let system = Factory.systemPreferences
        var known = Set<String>()
        var options: [(title: String, record: Value)] = []
        for language in Translate.codes {
            guard let code = language.code.first,
                  let id = ChatInputDictationText.resolveLanguage(language.code, preferred: system, supported: supported),
                  known.insert(id).inserted else { continue }
            let localized = _NSLocalizedString(language.localizationKey)
            let title = localized == language.localizationKey ? language.language : localized
            options.append((title, ["id": .string(id), "code": .string(code), "title": .string(title),
                                    "flag": ChatInputDictationText.flag(for: id).map(Value.string) ?? .null, "rank": .int(options.count)]))
        }
        options.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        return ["recorded": true, "punctuation": Platform.current.speech.punctuates ? .bool(ChatDictationPunctuation.automatic) : .null, "manual": .bool(selection != nil),
                "selected": selection.flatMap(Factory.resolveSelection).map(Value.string) ?? .null, "options": .list(options.map(\.record)),
                "preferred": .list(preferred.map(Value.string)), "automatic": .list(automatic.map(Value.string))]
    }

    static func pickMenu(_ id: String, in transcription: ChatVoiceTranscription?) {
        switch id {
        case "dictate": transcription?.chatInteraction?.startRecording(locked: true, dictate: true)
        case "punctuation": ChatDictationPunctuation.automatic.toggle()
        case "auto": ChatInputDictationLanguage.selected = nil
        case _ where id.hasPrefix("lang:"): ChatInputDictationLanguage.selected = String(id.dropFirst(5))
        default: _ = ChatDictationShortcut.pick(id)
        }
    }
}

public enum ChatDictationShortcut: String, CaseIterable {
    case automatic, record, dictate

    private static let key = "kChatDictationShortcut"

    public static var current: ChatDictationShortcut {
        get { UserDefaults.settings.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .automatic }
        set { UserDefaults.settings.set(newValue == .automatic ? nil : newValue.rawValue, forKey: key) }
    }

    public static func pick(_ id: String) -> Bool {
        guard id.hasPrefix("shortcut."), let option = ChatDictationShortcut(rawValue: String(id.dropFirst(9))) else { return false }
        current = option
        return true
    }
}

enum ChatInputDictationLanguage {
    private static let key = "kChatInputDictationLanguage"

    static var selected: String? {
        get { UserDefaults.settings.string(forKey: key) }
        set { if selected != newValue { UserDefaults.settings.set(newValue, forKey: key) } }
    }
}
