import Foundation
import TelegramCore
import LocalAgent
import PlatformServices

public final class AIAssistantLiveTranscript {
    private static var sessions: [String: AIAssistantLiveTranscript] = [:]

    public static func isLive(key: String) -> Bool {
        return sessions[key] != nil
    }

    static var isAnyLive: Bool {
        return !sessions.isEmpty
    }

    static func writes(to contents: AIAssistantChatContents) -> Bool {
        return sessions.values.contains { $0.contents === contents }
    }

    public static func start(key: String, title: String, isGroup: Bool, contents: AIAssistantChatContents) {
        assert(Thread.isMainThread)
        if let existing = sessions[key] {
            existing.contents = contents
            existing.widget = nil
            existing.live.startNewLine()
            existing.attach()
            existing.refreshWidget()
            return
        }
        guard AIAssistantCallRecorder.isSupported else {
            contents.receive(L.aiAssistant.liveTranscriptUnsupportedMacOS)
            return
        }
        guard let session = AIAssistantLiveTranscript(key: key, title: title, isGroup: isGroup, contents: contents) else {
            return
        }
        guard session.start() else {
            AIAssistantCallAudio.release(session.directory)
            return
        }
        sessions[key] = session
        AIFloatingAssistant.liveChanged()
    }

    public static func stop(key: String) {
        assert(Thread.isMainThread)
        sessions.removeValue(forKey: key)?.finish(note: L.aiAssistant.liveTranscriptStoppedTheLiveTranscript)
        AIFloatingAssistant.liveChanged()
    }

    static func setMicEnabled(_ enabled: Bool, key: String) {
        sessions[key]?.recorder.micEnabled = enabled
    }

    static func setSpeakers(_ names: [String], key: String) {
        sessions[key]?.speakingChanged(names)
    }

    static func setSpeakerPeers(_ peers: [String: EngineRawPeer], key: String) {
        sessions[key]?.contents?.speakerPeers.merge(peers) { _, new in new }
    }

    static func callEnded(key: String) {
        sessions.removeValue(forKey: key)?.finish(note: L.aiAssistant.liveTranscriptCallEnded)
        AIFloatingAssistant.liveChanged()
    }

    private let key: String
    private let title: String
    private let isGroup: Bool
    private weak var contents: AIAssistantChatContents?
    private let recorder: AIAssistantCallRecorder
    private let directory: URL
    private let queue = DispatchQueue(label: "org.telegram.ai-assistant.live-transcript")
    private var widget: Int32?
    private lazy var live = AssistantLiveTranscript(.init(key: key, title: heading, started: Date()))
    private var shownWidget = ""
    private static let languageKey = "ai_assistant_live_language"
    private var language = AIAssistantCallLanguage(initial: UserDefaults.settings.string(forKey: AIAssistantLiveTranscript.languageKey))
    private let candidateLanguages: [String]
    private let chunks = AssistantLiveTranscript.Chunks<AIAssistantCallChunk>()
    private var unlockObserver: NSObjectProtocol?

    private init?(key: String, title: String, isGroup: Bool, contents: AIAssistantChatContents) {
        guard let directory = try? AIAssistantCallAudio.makeDirectory() else {
            return nil
        }
        self.key = key
        self.title = title
        self.isGroup = isGroup
        self.contents = contents
        self.directory = directory
        self.recorder = AIAssistantCallRecorder(directory: directory, chunkSeconds: 7)
        self.candidateLanguages = LocalAgentLanguages.candidates()
        self.unlockObserver = NotificationCenter.default.addObserver(forName: LocalAgentPasscodeGate.didChange, object: LocalAgentPasscodeGate.shared, queue: nil) { [weak self] _ in
            guard let self, !LocalAgentPasscodeGate.shared.isLocked else {
                return
            }
            self.queue.async {
                self.chunks.resume(process: self.process)
            }
        }
    }

    deinit {
        if let unlockObserver {
            NotificationCenter.default.removeObserver(unlockObserver)
        }
    }

    private var heading: String {
        return isGroup ? title : L.aiAssistant.liveTranscriptCallWith(title)
    }

    private func start() -> Bool {
        recorder.usesExternalSpeakers = isGroup
        recorder.micEnabled = AIAssistantCallListener.calls[key]?.micEnabled ?? false
        recorder.onChunk = { [weak self] chunk in
            self?.transcribe(chunk)
        }
        speakingChanged(AIAssistantCallListener.calls[key]?.speakers ?? [])
        contents?.speakerPeers.merge(AIAssistantCallListener.speakerPeerStates[key] ?? [:]) { _, new in new }
        do {
            try recorder.start()
        } catch {
            contents?.receive(L.aiAssistant.liveTranscriptListeningFailed(heading, String(describing: error)))
            return false
        }
        attach()
        refreshWidget()
        return true
    }

    private func attach() {
        let key = self.key
        let heading = self.heading
        contents?.attachment = AIAssistantAttachment(key: key, title: heading, context: { [weak self] in
            guard let self else {
                return nil
            }
            let transcript = self.live.context
            return L.aiAssistant.liveTranscriptLiveCallContext(heading, transcript.isEmpty ? L.aiAssistant.liveTranscriptNothingSaidYet : transcript)
        }, commands: [
            AIAssistantAttachment.Command(text: "stop", description: L.aiAssistant.liveTranscriptStopTheLiveTranscript, run: {
                AIAssistantLiveTranscript.stop(key: key)
            })
        ] + candidateLanguages.map { code in
            let name = SystemLanguage.formats.localizedString(forLanguageCode: code) ?? code
            return AIAssistantAttachment.Command(text: "language_" + code, description: L.aiAssistant.liveTranscriptTranscribeIn(name), run: { [weak self] in
                self?.setLanguage(code, name: name)
            })
        })
    }

    private func setLanguage(_ code: String, name: String) {
        queue.async { [weak self] in
            self?.language.set(code)
        }
        UserDefaults.settings.set(code, forKey: AIAssistantLiveTranscript.languageKey)
        contents?.receive(L.aiAssistant.liveTranscriptTranscribingInFromNowOn(name))
    }

    private func speakingChanged(_ names: [String]) {
        let label = names.isEmpty ? nil : names.sorted().joined(separator: " & ")
        recorder.externalSpeaker = label
        if live.card.speaking != label {
            live.card.speaking = label
            refreshWidget()
        }
    }

    private func speakerName(_ label: String?) -> String {
        guard let label else {
            return isGroup ? L.aiAssistant.liveTranscriptSomeone : title
        }
        return assistantCallSpeakerName(label, isGroup: isGroup, title: title, you: L.aiAssistant.liveTranscriptYou)
    }

    private func transcribe(_ chunk: AIAssistantCallChunk) {
        queue.async {
            self.chunks.add(chunk, process: self.process)
        }
    }

    private func process(_ chunk: AIAssistantCallChunk) -> Bool {
        guard !LocalAgentPasscodeGate.shared.isLocked else {
            return false
        }
        guard let audio = try? Data(contentsOf: chunk.url) else {
            return true
        }
        let speaker = speakerName(chunk.speaker)
        var kept = false
        defer {
            if !kept {
                try? FileManager.default.removeItem(at: chunk.url)
            }
        }
        do {
            let probe = self.language.shouldProbe()
            if !probe, let language = self.language.current, let text = AIAssistantNativeTranscriber.transcribe(url: chunk.url, language: language), !text.isEmpty {
                DispatchQueue.main.async {
                    self.heard(text, speaker: speaker, start: chunk.start, end: chunk.start + chunk.seconds)
                }
                return true
            }
            let forced = probe ? nil : self.language.current
            var result = LocalAgentClient().transcribe(audio: audio, languages: forced.map { [$0] } ?? self.candidateLanguages, gate: .shared)
            if probe, case let .success((text, detected)) = result {
                let previous = self.language.current
                let accepted = self.language.observe(detected, textLength: text.trimmingCharacters(in: .whitespacesAndNewlines).count)
                if let current = self.language.current, current != previous {
                    UserDefaults.settings.set(current, forKey: AIAssistantLiveTranscript.languageKey)
                }
                if !accepted, let current = self.language.current {
                    result = LocalAgentClient().transcribe(audio: audio, languages: [current], gate: .shared)
                }
            }
            switch result {
            case let .success((text, _)):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    return true
                }
                DispatchQueue.main.async {
                    self.heard(trimmed, speaker: speaker, start: chunk.start, end: chunk.start + chunk.seconds)
                }
            case let .failure(error):
                if error.isAccessRevoked {
                    kept = true
                    return false
                }
                let message = AIAssistantChatContents.describe(error)
                DispatchQueue.main.async {
                    self.live.card.error = message
                    self.refreshWidget()
                }
            }
            return true
        }
    }

    private func heard(_ text: String, speaker: String, start: Double, end: Double) {
        live.card.error = nil
        guard !AIAssistantDominantSpeaker.isHallucination(text) else {
            return
        }
        live.keep(text, speaker: speaker, start: start)
        guard let contents else {
            return
        }
        let line = live.next(text, speaker: speaker, start: start, end: end)
        live.shown(line, id: contents.speakerLine(line.id, speaker: speaker, text: line.text))
        if live.card.ended != nil {
            contents.endSpeakerLines()
        }
        refreshWidget()
    }

    private func refreshWidget() {
        guard let contents else {
            return
        }
        let data = live.card.data
        guard data != shownWidget || widget == nil else {
            return
        }
        shownWidget = data
        widget = contents.liveWidget(widget, html: AIAssistantLiveWidget.html, data: data)
    }

    private func finish(note: String) {
        recorder.stop()
        contents?.endSpeakerLines()
        let directory = self.directory
        queue.async {
            self.chunks.finish(process: self.process) {
                AIAssistantCallAudio.release(directory)
            }
        }
        live.card.ended = Date()
        guard let contents else {
            return
        }
        refreshWidget()
        let heading = self.heading
        let key = self.key
        if contents.attachment?.key == key {
            contents.attachment = AIAssistantAttachment(key: key, title: heading, context: {
                let transcript = self.live.endedContext
                return L.aiAssistant.liveTranscriptEndedCallContext(heading, transcript.isEmpty ? L.aiAssistant.liveTranscriptNothingWasSaid : transcript)
            }, commands: [
                AIAssistantAttachment.Command(text: "detach", description: L.aiAssistant.liveTranscriptDetachTranscript, run: { [weak contents] in
                    contents?.detach(key: key, note: L.aiAssistant.liveTranscriptTranscriptDetached)
                })
            ])
        }
        contents.receive(note)
    }
}
