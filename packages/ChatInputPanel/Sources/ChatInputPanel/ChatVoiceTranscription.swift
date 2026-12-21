import InputDataUI
import os.log
import AppAnalytics
import LoomAppKit
import SwiftSignalKit
import InputView
import InputTextView
import TelegramCallsCore
import OnDeviceSpeech
import MediaRecorder
import TelegramCore
import TelegramContext
import LoomCore
import Localization

private let audioFileComposerLog = OSLog(subsystem: "org.telegram.AudioFileTranscription", category: "Composer")

public protocol ChatVoiceTranscriptionPanelHost: AnyObject {
    var transcriptionEditor: InputEditingSession? { get }
    func updateTranscriptionLevel(_ level: CGFloat)
    func animateTranscriptionButton(from origin: ChatDictationButtonOrigin)
    func hideTranscriptionView(animated: Bool)
    func showDictationEnhanceLoom(_ loom: ChatDictationEnhanceLoom) -> Bool
    func hideDictationEnhanceLoom(_ loom: ChatDictationEnhanceLoom, animated: Bool)
    func showTranscriptionAura(context: any AccountContextProtocol) -> ChatVoiceTranscriptionLoom?
}

public final class ChatVoiceTranscription {
    public enum Audio {
        case recording(ChatRecordingAudioState)
        case clip(Data, trimRange: Range<Double>?)
    }

    public enum Action {
        case edit
        case cancel
    }

    public enum Phase: Equatable { case idle, preparing, listening, finishing, finished }

    private weak var chatInteraction: (any ChatVoiceTranscriptionInteraction)?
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

    public init(chatInteraction: any ChatVoiceTranscriptionInteraction, panelHost: any ChatVoiceTranscriptionPanelHost) {
        self.chatInteraction = chatInteraction
        self.host = panelHost
    }

    deinit {
        permissionDisposable.dispose()
        clipDisposable.dispose()
        engine?.cancel()
    }

    static var composerTransition: ContainedViewLayoutTransition {
        Platform.current.accessibility.reduceMotion
            ? .immediate
            : .animated(duration: 0.22, curve: .easeOut)
    }

    public static var isLiveDictationSupported: Bool {
        if #available(macOS 10.15, *) { return true }
        return false
    }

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

    private var window: Window? { chatInteraction?.context.window }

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

        let detectedLanguage = chatInteraction?.dictationChatLanguageSignal() ?? .single(nil)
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
        os_log("recorded session started token=%{public}ld nativeAvailable=%{public}d", log: audioFileComposerLog, type: .default, token, Self.isLiveDictationSupported ? 1 : 0)
        aura?.setListening(false, animated: true)
        let native: (() -> Signal<String, ChatDictationError>)?
        if #available(macOS 10.15, *) {
            native = { [weak self] in
                let language = chatInteraction.dictationChatLanguageSignal()
                let suggestions = chatInteraction.context.engine.messages.getTranscriptionLanguages(peerId: chatInteraction.peerId)
                return combineLatest(queue: .mainQueue(), requestSpeechRecognitionPermission(), language, suggestions)
                |> castError(ChatDictationError.self)
                |> mapToSignal { [weak self] granted, language, suggestions -> Signal<String, ChatDictationError> in
                    guard let self, self.token == token, self.phase == .finishing else { return .never() }
                    self.recordingJourney?.permissionResolved(granted: granted)
                    guard granted else { return .fail(.speechDenied) }
                    self.chatLanguage = language
                    self.suggestedLanguages = suggestions
                    let source = ChatDictationRecordingSource(audio: .clip(clip, trimRange: trimRange))
                    return nativeRecordedAudioTranscription { completion in
                        ChatDictationEngineFactory.make(selection: ChatInputDictationLanguage.selected, chatLanguage: language, suggestedLanguages: suggestions, requiresOnDevice: isSecretChat, source: source, completion: completion)
                    }
                }
            }
        } else {
            native = nil
        }
        let signal = transcribeRecordedAudio(native: native, server: {
            os_log("server fallback selected", log: audioFileComposerLog, type: .default)
            let request = chatInteraction.prepareAudioFileTranscriptionClip(clip, trimRange: trimRange)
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
            os_log("recorded response characters=%{public}ld", log: audioFileComposerLog, type: .default, text.utf16.count)
            if let closeRecorder = self.closeClipRecorder {
                let closed = closeRecorder()
                os_log("recorder close accepted=%{public}d", log: audioFileComposerLog, type: .default, closed ? 1 : 0)
                if !closed { return self.dismiss(animated: false) }
            }
            self.closeClipRecorder = nil
            self.text = text
            self.engineFinished(nil)
            os_log("completion finished composerCharacters=%{public}ld", log: audioFileComposerLog, type: .default, chatInteraction.presentation.effectiveInput.inputText.utf16.count)
        }, error: { [weak self] error in
            guard let self, self.token == token else { return }
            self.recordedTranscriptionFailed(error)
        }))
    }

    private func recordedTranscriptionFailed(_ error: ChatRecordedAudioTranscriptionError) {
        os_log("session failed reason=%{public}@", log: audioFileComposerLog, type: .error, String(describing: error))
        let window = self.window
        let analyticsContext = self.analyticsContext ?? Analytics.shared.unresolvedContext()
        dismiss(animated: true, keepsRecording: true)
        switch error {
        case let .native(error): showError(error, analyticsContext: analyticsContext)
        case let .server(error):
            if let window, let text = chatInteraction?.audioFileTranscriptionErrorDescription(error) {
                LoomAppUI.info(text, for: window)
            }
        }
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

    private func begin(with engine: ChatDictationEngine, token: Int) {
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
        showError(error, analyticsContext: analyticsContext)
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
        updateComposer()
        chatInteraction.focusInputField()
        aura?.setListening(true, animated: true)
    }

    public func composerDidUpdate(_ input: ChatTextInputState) {
        enhancer?.inputDidChange(input)
        guard isActive, !updatingComposer, let chatInteraction else { return }
        textEffect?.cancelReveal()
        let current = chatInteraction.presentation.effectiveInput
        guard input.inputText != current.inputText || input.attributes != current.attributes || input.selectionRange != current.selectionRange else { return }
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

    private func prepareComposer() {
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
        let result = insertion.compose(text)
        let state = result.text.textInputState()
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

    private func showError(_ error: ChatDictationError, analyticsContext: AnalyticsContext) {
        guard let window = self.window else { return }
        let presentation = analyticsContext.beginPresentation()
        switch error {
        case .microphoneDenied, .speechDenied:
            let information = error == .microphoneDenied ? L.chat.inputDictationErrorMicrophone : L.chat.inputDictationErrorSpeech
            LoomAppUI.ask(information, ok: L.modal.ok, third: L.requestAcces.errorConirmSettings, for: window) { answer in
                defer { presentation.end() }
                if answer.third { openSystemSettings(error == .microphoneDenied ? .microphone : .speechRecognition) }
            }
        case .unsupportedLanguage: LoomAppUI.info(L.chat.inputDictationErrorLanguage, for: window) { _ in presentation.end() }
        case .unavailable, .failed: LoomAppUI.info(L.chat.inputDictationErrorUnavailable, for: window) { _ in presentation.end() }

        }
    }

    func languageMenuData(recordedAudio: Bool) -> [String: Value] {
        guard recordedAudio else {
            return ["live": .bool(Self.isLiveDictationEnabled), "active": .bool(isActive),
                    "recording": .bool(chatInteraction?.presentation.recordingState != nil),
                    "shortcut": .string(ChatDictationShortcut.current.rawValue)]
        }
        guard #available(macOS 10.15, *) else { return ["recorded": true] }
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
        return ["recorded": true, "punctuation": .bool(ChatDictationPunctuation.automatic), "manual": .bool(selection != nil),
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

enum ChatDictationPunctuation {
    private static let key = "kChatDictationAutomaticPunctuation"

    static var automatic: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

public enum ChatDictationShortcut: String, CaseIterable {
    case automatic, record, dictate

    private static let key = "kChatDictationShortcut"

    public static var current: ChatDictationShortcut {
        get { UserDefaults.standard.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .automatic }
        set { UserDefaults.standard.set(newValue == .automatic ? nil : newValue.rawValue, forKey: key) }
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
        get { UserDefaults.standard.string(forKey: key) }
        set { if selected != newValue { UserDefaults.standard.set(newValue, forKey: key) } }
    }
}
