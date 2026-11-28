import Localization
import Foundation
import TGUIKit
import TelegramContext
import LocalAgent
import Postbox
import TelegramCore
import SwiftSignalKit

public final class AIAssistantCallListener {
    private static let agentKey = "ai_assistant_call_agent"
    private static let agentNameKey = "ai_assistant_call_agent_name"
    private static var active: [String: AIAssistantCallListener] = [:]

    public static var agentId: Int? {
        let value = UserDefaults.standard.integer(forKey: agentKey)
        return value > 0 ? value : nil
    }

    public static var isEnabled: Bool {
        return agentId != nil
    }

    public static func setAgent(_ agent: LocalAgentCustomAgent?) {
        if let agent {
            UserDefaults.standard.set(agent.id, forKey: agentKey)
            UserDefaults.standard.set(agent.name, forKey: agentNameKey)
        } else {
            UserDefaults.standard.removeObject(forKey: agentKey)
            UserDefaults.standard.removeObject(forKey: agentNameKey)
        }
    }

    public static func agentRemoved(_ id: Int) {
        if agentId == id {
            setAgent(nil)
        }
    }

    public static func callBecameActive(context: any AccountContextProtocol, key: String, title: String, isGroup: Bool) {
        assert(Thread.isMainThread)
        guard let agent = agentId, AIAssistantCallRecorder.isSupported, active[key] == nil else {
            return
        }
        let name = UserDefaults.standard.string(forKey: agentNameKey) ?? strings().aiAssistantCallListenerCallNotes
        guard let listener = AIAssistantCallListener(context: context, title: title, isGroup: isGroup, agent: agent, agentName: name) else {
            return
        }
        guard listener.start() else {
            AIAssistantCallAudio.release(listener.directory)
            return
        }
        active[key] = listener
    }

    static var micStates: [String: Bool] = [:]
    static var speakerStates: [String: [String]] = [:]
    static var speakerPeerStates: [String: [String: Peer]] = [:]

    public static func setSpeakerPeers(_ peers: [String: Peer], key: String) {
        speakerPeerStates[key] = peers
        AIAssistantLiveTranscript.setSpeakerPeers(peers, key: key)
    }

    public static func setMicEnabled(_ enabled: Bool, key: String) {
        micStates[key] = enabled
        active[key]?.recorder.micEnabled = enabled
        AIAssistantLiveTranscript.setMicEnabled(enabled, key: key)
    }

    public static func setSpeakers(_ names: [String], key: String) {
        speakerStates[key] = names
        active[key]?.recorder.externalSpeaker = names.isEmpty ? nil : names.sorted().joined(separator: " & ")
        AIAssistantLiveTranscript.setSpeakers(names, key: key)
    }

    public static func callEnded(key: String) {
        assert(Thread.isMainThread)
        active.removeValue(forKey: key)?.finish()
        micStates.removeValue(forKey: key)
        speakerStates.removeValue(forKey: key)
        speakerPeerStates.removeValue(forKey: key)
        AIAssistantLiveTranscript.callEnded(key: key)
    }

    private weak var context: (any AccountContextProtocol)?
    private let accountId: AccountRecordId
    private let accountPeer: Int64
    private let detachedFlag = Atomic<Bool>(value: false)
    private var detached: Bool {
        return detachedFlag.with { $0 }
    }
    private let accountsDisposable = MetaDisposable()
    private var removalObserver: NSObjectProtocol?
    private static var liveJournals = Set<String>()
    private let title: String
    private let isGroup: Bool
    private let recorder: AIAssistantCallRecorder
    private let directory: URL
    private let transcribeQueue = DispatchQueue(label: "org.telegram.ai-assistant.call-transcribe")
    private let agent: Int
    private let agentName: String
    private var parts: [(start: Double, speaker: String?, text: String)] = []
    private var started = Date()
    private var transcription: AIAssistantCallTranscription!
    private var minutes = 1
    private static var finishing: [ObjectIdentifier: AIAssistantCallListener] = [:]

    private init?(context: any AccountContextProtocol, title: String, isGroup: Bool, agent: Int, agentName: String) {
        guard let directory = try? AIAssistantCallAudio.makeDirectory() else {
            return nil
        }
        self.context = context
        self.title = title
        self.isGroup = isGroup
        self.agent = agent
        self.agentName = agentName
        self.directory = directory
        self.recorder = AIAssistantCallRecorder(directory: directory, chunkSeconds: 60)
        self.candidateLanguages = LocalAgentLanguages.candidates()
        self.journalURL = AIAssistantCallListener.journalDirectory(context).appendingPathComponent("call-in-progress-\(UUID().uuidString.lowercased()).json")
        self.accountId = context.account.id
        self.accountPeer = context.peerId.toInt64()
        AIAssistantCallListener.liveJournals.insert(journalURL.lastPathComponent)
        let accountId = self.accountId
        accountsDisposable.set((context.sharedContext.activeAccounts |> deliverOnMainQueue).start(next: { [weak self] accounts in
            if !accounts.accounts.contains(where: { $0.0 == accountId }) {
                self?.detach()
            }
        }))
        let accountPeer = self.accountPeer
        removalObserver = NotificationCenter.default.addObserver(forName: LocalAgentAccountLifecycle.didRemoveAccounts, object: nil, queue: .main) { [weak self] notification in
            if LocalAgentAccountLifecycle.includes(notification, account: accountPeer) {
                self?.detach()
            }
        }
        self.transcription = AIAssistantCallTranscription(queue: transcribeQueue, attempt: { [weak self] item in
            return self?.attempt(item.chunk, speaker: item.speaker) ?? .done
        }, finished: { [weak self] failure in
            guard let self else {
                return
            }
            let transcript = AIAssistantCallListener.transcript(self.parts)
            DispatchQueue.main.async {
                self.deliver(transcript: transcript, minutes: self.minutes, failure: failure)
            }
        })
    }

    private let journalURL: URL

    static func journalDirectory(_ context: any AccountContextProtocol) -> URL {
        return AIAssistantChats.directory(context.account.basePath)
    }

    static func journals(_ context: any AccountContextProtocol) -> [URL] {
        let directory = journalDirectory(context)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { name in
            (name == "call-in-progress.json" || (name.hasPrefix("call-in-progress-") && name.hasSuffix(".json"))) && !liveJournals.contains(name)
        }.sorted().map { directory.appendingPathComponent($0) }
    }

    private func saveJournal() {
        guard !detached else {
            return
        }
        let object: [String: Any] = [
            "heading": heading,
            "started": started.timeIntervalSince1970,
            "agent": agent,
            "agentName": agentName,
            "parts": parts.map { part -> [String: Any] in
                var json: [String: Any] = ["start": part.start, "text": part.text]
                json["speaker"] = part.speaker
                return json
            },
        ]
        if let data = try? JSONSerialization.data(withJSONObject: object) {
            try? FileManager.default.createDirectory(at: journalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? AIAssistantEncryptedStorage.write(data, to: journalURL)
        }
    }

    public static func recoverInterrupted(context: any AccountContextProtocol) {
        for url in journals(context) {
            recoverInterrupted(context: context, url: url)
        }
    }

    private static func recoverInterrupted(context: any AccountContextProtocol, url: URL) {
        guard let data = try? AIAssistantEncryptedStorage.read(from: url) else {
            return
        }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let agent = object["agent"] as? Int, let heading = object["heading"] as? String else {
            return
        }
        let started = Date(timeIntervalSince1970: object["started"] as? Double ?? Date().timeIntervalSince1970)
        let parts = (object["parts"] as? [[String: Any]] ?? []).compactMap { part -> (start: Double, speaker: String?, text: String)? in
            guard let text = part["text"] as? String else {
                return nil
            }
            return (part["start"] as? Double ?? 0, part["speaker"] as? String, text)
        }
        let minutes = max(1, Int(((parts.last?.start ?? 0) / 60).rounded(.up)))
        guard let contents = AIAssistantChats.shared(context: context).agentContents(id: agent, name: object["agentName"] as? String ?? strings().aiAssistantCallListenerCallNotes) else {
            return
        }
        let transcript = transcript(parts)
        guard !transcript.isEmpty else {
            AIAssistantEncryptedStorage.removeItem(at: url)
            contents.receive(strings().aiAssistantCallListenerInterruptedWithoutTranscript(heading))
            return
        }
        contents.receive(strings().aiAssistantCallListenerInterruptedWithTranscript(heading))
        if contents.runPrompt(prompt(heading: heading, started: started, minutes: minutes, transcript: transcript, partial: true)) {
            AIAssistantEncryptedStorage.removeItem(at: url)
        }
    }

    static func prompt(heading: String, started: Date, minutes: Int, transcript: String, partial: Bool) -> String {
        let date = DateFormatter.localizedString(from: started, dateStyle: .medium, timeStyle: .short)
        let partialNote = partial ? " Telegram quit before the call ended, so the transcript stops early; say so in the notes." : ""
        return """
        [Call transcript · \(heading) · \(date) · \(minutes) min]
        \(transcript)
        [End of transcript]

        This is a Whisper transcript of the user's Telegram call, recorded on their Mac. Lines are labelled with who was speaking: in group calls from Telegram's speaking indicator, in one-to-one calls from the user's microphone versus the call audio ("You" is the user). Labels can be wrong when people talk over each other. Write the notes in the language people spoke on the call; if parts of the transcript look like a mistranscription in the wrong language, say what the call was likely about instead of translating the garble.\(partialNote) Write the call notes now, following your instructions, and show them as a widget without asking: summary, key points, decisions, action items as checkboxes, and the speaker-labelled transcript in a collapsible section (keep the start and the end if all of it doesn't fit). Keep the transcript for follow-up questions.
        """
    }

    private var heading: String {
        return isGroup ? title : strings().aiAssistantCallListenerCallWith(title)
    }

    private func start() -> Bool {
        recorder.usesExternalSpeakers = isGroup
        recorder.onChunk = { [weak self] chunk in
            self?.transcribe(chunk)
        }
        do {
            try recorder.start()
        } catch {
            post(strings().aiAssistantCallListenerCouldNotListen(heading, String(describing: error)))
            return false
        }
        started = Date()
        saveJournal()
        post(strings().aiAssistantCallListenerTakingNotes(heading))
        return true
    }

    private func speakerName(_ label: String?) -> String? {
        guard let label else {
            return nil
        }
        if isGroup {
            return label
        }
        switch label {
        case AIAssistantSpeakerSegmenter.me:
            return strings().aiAssistantCallListenerYou
        case AIAssistantSpeakerSegmenter.remote:
            return title
        default:
            return label
        }
    }

    static func transcript(_ parts: [(start: Double, speaker: String?, text: String)]) -> String {
        var lines: [(start: Double, speaker: String?, text: String)] = []
        for part in parts.sorted(by: { $0.start < $1.start }) {
            if let last = lines.last, last.speaker == part.speaker {
                lines[lines.count - 1].text += " " + part.text
            } else {
                lines.append(part)
            }
        }
        return lines.map { line in
            let seconds = Int(line.start)
            let time = String(format: "[%02d:%02d]", seconds / 60, seconds % 60)
            if let speaker = line.speaker {
                return "\(time) \(speaker): \(line.text)"
            }
            return "\(time) \(line.text)"
        }.joined(separator: "\n")
    }

    private var callLanguage: String?
    private var languageVotes: [String: Int] = [:]
    private let candidateLanguages: [String]

    private func attempt(_ chunk: AIAssistantCallChunk, speaker: String?) -> AIAssistantCallTranscription.Outcome {
        guard !detached else {
            return .done
        }
        guard let audio = try? Data(contentsOf: chunk.url) else {
            return .done
        }
        let languages = callLanguage.map { [$0] } ?? candidateLanguages
        switch LocalAgentClient().transcribe(audio: audio, languages: languages, gate: .shared) {
        case let .success((text, language)):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if callLanguage == nil, trimmed.count >= 20, let language {
                languageVotes[language, default: 0] += 1
                if languageVotes[language] == 3 {
                    callLanguage = language
                }
            }
            guard !detached else {
                return .done
            }
            if !trimmed.isEmpty, !AIAssistantDominantSpeaker.isHallucination(trimmed) {
                parts.append((chunk.start, speaker, trimmed))
                saveJournal()
            }
            try? FileManager.default.removeItem(at: chunk.url)
            return .done
        case let .failure(error):
            if error.isPasscodeLocked {
                return .deferred
            }
            return .failed(AIAssistantChatContents.describe(error))
        }
    }

    private func transcribe(_ chunk: AIAssistantCallChunk) {
        transcription.add(chunk, speaker: speakerName(chunk.speaker))
    }

    private func detach() {
        guard !detachedFlag.swap(true) else {
            return
        }
        accountsDisposable.dispose()
        if let removalObserver {
            NotificationCenter.default.removeObserver(removalObserver)
        }
        AIAssistantCallListener.liveJournals.remove(journalURL.lastPathComponent)
        recorder.stop()
        transcription.cancel()
        AIAssistantCallAudio.release(directory)
        AIAssistantCallListener.finishing.removeValue(forKey: ObjectIdentifier(self))
    }

    private func finish() {
        guard !detached else {
            return
        }
        recorder.stop()
        minutes = max(1, Int((Date().timeIntervalSince(started) / 60).rounded()))
        AIAssistantCallListener.finishing[ObjectIdentifier(self)] = self
        transcription.finish()
    }

    private func deliver(transcript: String, minutes: Int, failure: String?) {
        guard !detached else {
            return
        }
        guard !LocalAgentPasscodeGate.shared.isLocked, !AIAssistantEncryptedStorage.isLocked else {
            transcription.retryDelivery()
            return
        }
        let heading = self.heading
        defer {
            AIAssistantCallAudio.release(directory)
            AIAssistantCallListener.finishing.removeValue(forKey: ObjectIdentifier(self))
            AIAssistantCallListener.liveJournals.remove(journalURL.lastPathComponent)
            accountsDisposable.dispose()
            if let removalObserver {
                NotificationCenter.default.removeObserver(removalObserver)
            }
        }
        guard !transcript.isEmpty else {
            if let failure {
                post(strings().aiAssistantCallListenerEndedWithFailureOther(heading, minutes, failure))
            } else {
                post(strings().aiAssistantCallListenerEndedWithoutSpeechOther(heading, minutes))
            }
            AIAssistantEncryptedStorage.removeItem(at: journalURL)
            return
        }
        let prompt = AIAssistantCallListener.prompt(heading: heading, started: started, minutes: minutes, transcript: transcript, partial: false)
        guard let contents else {
            AIAssistantEncryptedStorage.removeItem(at: journalURL)
            return
        }
        contents.receive(strings().aiAssistantCallListenerWritingNotesOther(heading, minutes))
        if contents.runPrompt(prompt) {
            AIAssistantEncryptedStorage.removeItem(at: journalURL)
        }
    }

    private var contents: AIAssistantChatContents? {
        guard !detached else {
            return nil
        }
        let chats = AIAssistantChats.existing(accountId) ?? context.map { AIAssistantChats.shared(context: $0) }
        return chats?.agentContents(id: agent, name: agentName)
    }

    private func post(_ text: String) {
        contents?.receive(text)
    }
}
