import Localization
import Foundation
import Postbox
import LocalAgent

public final class AIAssistantLiveTranscript {
    private static var sessions: [String: AIAssistantLiveTranscript] = [:]
    private static let contextLimit = 12000
    private static let mergeGap: Double = 20
    private static let lineLimit = 1200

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
            existing.line = nil
            existing.attach()
            existing.refreshWidget()
            return
        }
        guard AIAssistantCallRecorder.isSupported else {
            contents.receive(strings().aiAssistantLiveTranscriptUnsupportedMacOS)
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
        sessions.removeValue(forKey: key)?.finish(note: strings().aiAssistantLiveTranscriptStoppedTheLiveTranscript)
        AIFloatingAssistant.liveChanged()
    }

    static func setMicEnabled(_ enabled: Bool, key: String) {
        sessions[key]?.recorder.micEnabled = enabled
    }

    static func setSpeakers(_ names: [String], key: String) {
        sessions[key]?.speakingChanged(names)
    }

    static func setSpeakerPeers(_ peers: [String: Peer], key: String) {
        sessions[key]?.contents?.speakerPeers.merge(peers) { _, new in new }
    }

    static func callEnded(key: String) {
        sessions.removeValue(forKey: key)?.finish(note: strings().aiAssistantLiveTranscriptCallEnded)
        AIFloatingAssistant.liveChanged()
    }

    private let key: String
    private let title: String
    private let isGroup: Bool
    private weak var contents: AIAssistantChatContents?
    private let recorder: AIAssistantCallRecorder
    private let directory: URL
    private let queue = DispatchQueue(label: "org.telegram.ai-assistant.live-transcript")
    private let started = Date()
    private var parts: [(start: Double, speaker: String?, text: String)] = []
    private var widget: Int32?
    private var line: (id: Int32, speaker: String, text: String, end: Double)?
    private var lines = 0
    private var speakers = Set<String>()
    private var speaking: String?
    private var shownWidget = ""
    private static let languageKey = "ai_assistant_live_language"
    private var language = AIAssistantCallLanguage(initial: UserDefaults.standard.string(forKey: AIAssistantLiveTranscript.languageKey))
    private let candidateLanguages: [String]
    private var failure: String?
    private var deferred: [(chunk: AIAssistantCallChunk, speaker: String)] = []
    private var stopped = false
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
                self.resumeDeferred()
            }
        }
    }

    deinit {
        if let unlockObserver {
            NotificationCenter.default.removeObserver(unlockObserver)
        }
    }

    private func resumeDeferred() {
        let items = deferred
        deferred = []
        for (index, item) in items.enumerated() where !process(item.chunk, speaker: item.speaker) {
            deferred = Array(items[index...]) + deferred
            return
        }
    }

    private var heading: String {
        return isGroup ? title : strings().aiAssistantLiveTranscriptCallWith(title)
    }

    private func start() -> Bool {
        recorder.usesExternalSpeakers = isGroup
        recorder.micEnabled = AIAssistantCallListener.micStates[key] ?? false
        recorder.onChunk = { [weak self] chunk in
            self?.transcribe(chunk)
        }
        speakingChanged(AIAssistantCallListener.speakerStates[key] ?? [])
        contents?.speakerPeers.merge(AIAssistantCallListener.speakerPeerStates[key] ?? [:]) { _, new in new }
        do {
            try recorder.start()
        } catch {
            contents?.receive(strings().aiAssistantLiveTranscriptListeningFailed(heading, String(describing: error)))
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
            let transcript = AIAssistantCallListener.transcript(self.parts)
            let clipped = transcript.count > AIAssistantLiveTranscript.contextLimit ? "…\n" + String(transcript.suffix(AIAssistantLiveTranscript.contextLimit)) : transcript
            return strings().aiAssistantLiveTranscriptLiveCallContext(heading, clipped.isEmpty ? strings().aiAssistantLiveTranscriptNothingSaidYet : clipped)
        }, commands: [
            AIAssistantAttachment.Command(text: "stop", description: strings().aiAssistantLiveTranscriptStopTheLiveTranscript, run: {
                AIAssistantLiveTranscript.stop(key: key)
            })
        ] + candidateLanguages.map { code in
            let name = Locale.current.localizedString(forLanguageCode: code) ?? code
            return AIAssistantAttachment.Command(text: "language_" + code, description: strings().aiAssistantLiveTranscriptTranscribeIn(name), run: { [weak self] in
                self?.setLanguage(code, name: name)
            })
        })
    }

    private func setLanguage(_ code: String, name: String) {
        queue.async { [weak self] in
            self?.language.set(code)
        }
        UserDefaults.standard.set(code, forKey: AIAssistantLiveTranscript.languageKey)
        contents?.receive(strings().aiAssistantLiveTranscriptTranscribingInFromNowOn(name))
    }

    private func speakingChanged(_ names: [String]) {
        let label = names.isEmpty ? nil : names.sorted().joined(separator: " & ")
        recorder.externalSpeaker = label
        if speaking != label {
            speaking = label
            refreshWidget()
        }
    }

    private func speakerName(_ label: String?) -> String {
        guard let label else {
            return isGroup ? strings().aiAssistantLiveTranscriptSomeone : title
        }
        if isGroup {
            return label
        }
        switch label {
        case AIAssistantSpeakerSegmenter.me:
            return strings().aiAssistantLiveTranscriptYou
        case AIAssistantSpeakerSegmenter.remote:
            return title
        default:
            return label
        }
    }

    private func transcribe(_ chunk: AIAssistantCallChunk) {
        let speaker = speakerName(chunk.speaker)
        queue.async { [weak self] in
            guard let self, !self.stopped else {
                return
            }
            guard self.deferred.isEmpty, self.process(chunk, speaker: speaker) else {
                self.deferred.append((chunk, speaker))
                return
            }
        }
    }

    private func process(_ chunk: AIAssistantCallChunk, speaker: String) -> Bool {
        guard !LocalAgentPasscodeGate.shared.isLocked else {
            return false
        }
        guard let audio = try? Data(contentsOf: chunk.url) else {
            return true
        }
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
                    UserDefaults.standard.set(current, forKey: AIAssistantLiveTranscript.languageKey)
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
                if error.isPasscodeLocked {
                    kept = true
                    return false
                }
                let message = AIAssistantChatContents.describe(error)
                DispatchQueue.main.async {
                    self.failure = message
                    self.refreshWidget()
                }
            }
            return true
        }
    }

    private func heard(_ text: String, speaker: String, start: Double, end: Double) {
        failure = nil
        guard !AIAssistantDominantSpeaker.isHallucination(text) else {
            return
        }
        parts.append((start, speaker, text))
        speakers.insert(speaker)
        guard let contents else {
            return
        }
        if let current = line, current.speaker == speaker, start - current.end < AIAssistantLiveTranscript.mergeGap, current.text.count + text.count < AIAssistantLiveTranscript.lineLimit {
            let merged = current.text + " " + text
            line = (contents.speakerLine(current.id, speaker: speaker, text: merged), speaker, merged, end)
        } else {
            line = (contents.speakerLine(nil, speaker: speaker, text: text), speaker, text, end)
            lines += 1
        }
        refreshWidget()
    }

    private func widgetData(live: Bool) -> String {
        return AIAssistantLiveWidget.data(key: key, live: live, title: heading, started: started, speaking: live ? speaking : nil, speakers: speakers.count, lines: lines, error: live ? failure : nil)
    }

    private func refreshWidget() {
        guard let contents else {
            return
        }
        let data = widgetData(live: true)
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
        queue.async { [weak contents] in
            self.stopped = true
            let skipped = Int(self.deferred.reduce(0) { $0 + $1.chunk.seconds }.rounded())
            self.deferred = []
            AIAssistantCallAudio.release(directory)
            if skipped > 0 {
                DispatchQueue.main.async {
                    contents?.receive(strings().aiAssistantLiveTranscriptSkippedSecondsOther(skipped))
                }
            }
        }
        guard let contents else {
            return
        }
        if let widget {
            _ = contents.liveWidget(widget, html: AIAssistantLiveWidget.html, data: widgetData(live: false))
        }
        let transcript = AIAssistantCallListener.transcript(parts)
        let heading = self.heading
        let key = self.key
        if contents.attachment?.key == key {
            contents.attachment = AIAssistantAttachment(key: key, title: heading, context: {
                return strings().aiAssistantLiveTranscriptEndedCallContext(heading, transcript.isEmpty ? strings().aiAssistantLiveTranscriptNothingWasSaid : String(transcript.suffix(AIAssistantLiveTranscript.contextLimit)))
            }, commands: [
                AIAssistantAttachment.Command(text: "detach", description: strings().aiAssistantLiveTranscriptDetachTranscript, run: { [weak contents] in
                    contents?.detach(key: key, note: strings().aiAssistantLiveTranscriptTranscriptDetached)
                })
            ])
        }
        contents.receive(note)
    }
}
