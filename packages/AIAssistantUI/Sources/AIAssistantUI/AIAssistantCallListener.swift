import Foundation; import PlatformServices
import TelegramContext
import LocalAgent
import TelegramCore
import SwiftSignalKit
import AssistantRules

public final class AIAssistantCallListener {
    private static let agentKey = "ai_assistant_call_agent"
    private static let agentNameKey = "ai_assistant_call_agent_name"
    private static var active: [String: AIAssistantCallListener] = [:]
    private static var finishing: [ObjectIdentifier: AIAssistantCallListener] = [:]
    private static var takenJournals: Set<String> = []
    static var calls: [String: AssistantCallState] = [:]
    static var speakerPeerStates: [String: [String: EngineRawPeer]] = [:]

    public static var agentId: Int? {
        let value = UserDefaults.settings.integer(forKey: agentKey)
        return value > 0 ? value : nil
    }

    public static func setAgent(_ agent: LocalAgentCustomAgent?) {
        if let agent {
            UserDefaults.settings.set(agent.id, forKey: agentKey)
            UserDefaults.settings.set(agent.name, forKey: agentNameKey)
        } else {
            UserDefaults.settings.removeObject(forKey: agentKey)
            UserDefaults.settings.removeObject(forKey: agentNameKey)
        }
    }

    public static func agentRemoved(_ id: Int) {
        if agentId == id {
            setAgent(nil)
        }
        for listener in Array(active.values) + Array(finishing.values) {
            listener.change { $0.agentRemoved(id) }
        }
    }

    public static func callBecameActive(context: any AccountContextProtocol, key: String, title: String, isGroup: Bool) {
        assert(Thread.isMainThread)
        guard let agent = agentId, AIAssistantCallRecorder.isSupported, active[key] == nil, let directory = try? AIAssistantCallAudio.makeDirectory() else {
            return
        }
        let heading = isGroup ? title : L.aiAssistant.callListenerCallWith(title)
        let name = UserDefaults.settings.string(forKey: agentNameKey) ?? L.aiAssistant.callListenerCallNotes
        let journal = AssistantCallJournal(heading: heading, started: Date(), agent: agent, agentName: name, parts: [])
        let listener = AIAssistantCallListener(context: context, title: title, isGroup: isGroup, journal: journal, directory: directory)
        if listener.start(key, in: context) {
            active[key] = listener
        }
    }

    public static func setSpeakerPeers(_ peers: [String: EngineRawPeer], key: String) {
        speakerPeerStates[key] = peers
        AIAssistantLiveTranscript.setSpeakerPeers(peers, key: key)
    }

    public static func setMicEnabled(_ enabled: Bool, key: String) {
        calls[key, default: AssistantCallState()].micEnabled = enabled
        active[key]?.recorder.micEnabled = enabled
        AIAssistantLiveTranscript.setMicEnabled(enabled, key: key)
    }

    public static func setSpeakers(_ names: [String], key: String) {
        calls[key, default: AssistantCallState()].speakers = names
        active[key]?.recorder.externalSpeaker = calls[key]?.speaker
        AIAssistantLiveTranscript.setSpeakers(names, key: key)
    }

    public static func callEnded(key: String) {
        assert(Thread.isMainThread)
        active.removeValue(forKey: key)?.finish()
        calls.removeValue(forKey: key)
        speakerPeerStates.removeValue(forKey: key)
        AIAssistantLiveTranscript.callEnded(key: key)
    }

    private weak var context: (any AccountContextProtocol)?
    private let account: AccountRecordId
    private let accountPeer: Int64
    private let title: String
    private let isGroup: Bool
    private let notes: Atomic<AssistantCallNotes>
    private let directory: URL
    private let journalURL: URL
    private let recorder: AIAssistantCallRecorder
    private let candidateLanguages = LocalAgentLanguages.candidates()
    private let transcribeQueue = DispatchQueue(label: "org.telegram.ai-assistant.call-transcribe")
    private var transcription: AIAssistantCallTranscription!
    private let detachedFlag = Atomic<Bool>(value: false)
    private var detached: Bool { detachedFlag.with { $0 } }
    private let accountsDisposable = MetaDisposable()
    private var removalObserver: NSObjectProtocol?
    private var seconds: Double = 0

    private init(context: any AccountContextProtocol, title: String, isGroup: Bool, journal: AssistantCallJournal, directory: URL) {
        self.context = context
        self.account = context.account.id
        self.accountPeer = context.peerId.toInt64()
        self.title = title
        self.isGroup = isGroup
        self.notes = Atomic(value: AssistantCallNotes(journal))
        self.directory = directory
        self.journalURL = AIAssistantCallListener.journalDirectory(context).appendingPathComponent(AssistantCallJournal.fileName(UUID()))
        self.recorder = AIAssistantCallRecorder(directory: directory, chunkSeconds: 60)
        self.transcription = AIAssistantCallTranscription(queue: transcribeQueue, attempt: { [weak self] item in
            return self?.attempt(item.chunk, speaker: item.speaker) ?? .done
        }, finished: { [weak self] failure in
            DispatchQueue.main.async {
                self?.deliver(failure: failure)
            }
        })
    }

    private static func journalDirectory(_ context: any AccountContextProtocol) -> URL {
        return AIAssistantChats.directory(context.account.basePath)
    }

    private func change(_ event: (inout AssistantCallNotes) -> Bool) {
        var isChanged = false
        let changed = notes.modify { notes in
            var changed = notes
            isChanged = event(&changed)
            return changed
        }
        guard isChanged, !detached, let data = changed.journal.data else {
            return
        }
        try? FileManager.default.createDirectory(at: journalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? AIAssistantEncryptedStorage.write(data, to: journalURL)
    }

    public static func recoverInterrupted(context: any AccountContextProtocol) {
        let directory = journalDirectory(context)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in AssistantCallJournal.interrupted(names, live: takenJournals) {
            let url = directory.appendingPathComponent(name)
            guard let data = try? AIAssistantEncryptedStorage.read(from: url) else {
                continue
            }
            takenJournals.insert(name)
            guard let journal = AssistantCallJournal(data: data) else {
                AIAssistantEncryptedStorage.removeItem(at: url)
                continue
            }
            carryOut(journal.cutOff(date: date(journal)), of: journal, at: url, in: AIAssistantChats.shared(context: context))
        }
    }

    private static func date(_ journal: AssistantCallJournal) -> String {
        return DateFormatter.localizedString(from: journal.started, dateStyle: .medium, timeStyle: .short)
    }

    private static func carryOut(_ ending: AssistantCallEnding, of journal: AssistantCallJournal, at url: URL, in chats: AIAssistantChats?) {
        let chat = chats.map { self.chat(for: journal, in: $0) }
        switch ending {
        case .wait:
            return
        case let .say(news):
            chat?.receive(text(news, heading: journal.heading))
        case let .ask(prompt, news):
            guard chat?.runPrompt(prompt, after: text(news, heading: journal.heading)) == true else {
                return
            }
        }
        AIAssistantEncryptedStorage.removeItem(at: url)
    }

    private static func chat(for journal: AssistantCallJournal, in chats: AIAssistantChats) -> AIAssistantChatContents {
        let agentChat = journal.agent.flatMap { chats.agentContents(id: $0, name: journal.agentName ?? L.aiAssistant.callListenerCallNotes) }
        return agentChat ?? chats.contents(AIAssistantConversation.mainId)
    }

    private static func text(_ news: AssistantCallNews, heading: String) -> String {
        switch news {
        case let .nothingHeard(minutes): return L.aiAssistant.callListenerEndedWithoutSpeech(heading, minutes)
        case let .notTranscribed(failure, minutes): return L.aiAssistant.callListenerEndedWithFailure(heading, minutes, failure)
        case let .writing(minutes): return L.aiAssistant.callListenerWritingNotes(heading, minutes)
        case .cutOff: return L.aiAssistant.callListenerInterruptedWithTranscript(heading)
        case .cutOffUnheard: return L.aiAssistant.callListenerInterruptedWithoutTranscript(heading)
        }
    }

    private func start(_ key: String, in context: any AccountContextProtocol) -> Bool {
        let call = AIAssistantCallListener.calls[key] ?? AssistantCallState()
        let heading = notes.with { $0.journal.heading }
        recorder.usesExternalSpeakers = isGroup
        recorder.micEnabled = call.micEnabled
        recorder.externalSpeaker = call.speaker
        recorder.onChunk = { [weak self] chunk in
            self?.transcribe(chunk)
        }
        watchAccount(in: context)
        guard !detached else {
            return false
        }
        do {
            try recorder.start()
        } catch {
            if AIAssistantCallListener.calls[key, default: AssistantCallState()].failsForTheFirstTime() {
                post(L.aiAssistant.callListenerCouldNotListen(heading, String(describing: error)))
            }
            close()
            return false
        }
        AIAssistantCallListener.takenJournals.insert(journalURL.lastPathComponent)
        change { notes in
            notes.begin(at: Date())
            return true
        }
        post(L.aiAssistant.callListenerTakingNotes(heading))
        return true
    }

    private func watchAccount(in context: any AccountContextProtocol) {
        let accountPeer = self.accountPeer
        removalObserver = NotificationCenter.default.addObserver(forName: LocalAgentAccountLifecycle.didRemoveAccounts, object: nil, queue: .main) { [weak self] notification in
            if LocalAgentAccountLifecycle.includes(notification, account: accountPeer) {
                self?.detach()
            }
        }
        let account = self.account
        accountsDisposable.set((context.sharedContext.activeAccounts |> deliverOnMainQueue).start(next: { [weak self] accounts in
            if !accounts.accounts.contains(where: { $0.0 == account }) {
                self?.detach()
            }
        }))
    }

    private func attempt(_ chunk: AIAssistantCallChunk, speaker: String?) -> AIAssistantCallTranscription.Outcome {
        guard !detached, let audio = try? Data(contentsOf: chunk.url) else {
            return .done
        }
        let languages = notes.with { $0.language }.map { [$0] } ?? candidateLanguages
        switch LocalAgentClient().transcribe(audio: audio, languages: languages, gate: .shared) {
        case let .success((text, language)):
            change { $0.hear(text, in: language, from: speaker, at: chunk.start, isInvented: AIAssistantDominantSpeaker.isHallucination) }
            try? FileManager.default.removeItem(at: chunk.url)
            return .done
        case let .failure(error):
            if error.isAccessRevoked {
                return .deferred
            }
            return .failed(AIAssistantChatContents.describe(error))
        }
    }

    private func transcribe(_ chunk: AIAssistantCallChunk) {
        let speaker = chunk.speaker.map { assistantCallSpeakerName($0, isGroup: isGroup, title: title, you: L.aiAssistant.callListenerYou) }
        transcription.add(chunk, speaker: speaker)
    }

    private func detach() {
        guard !detachedFlag.swap(true) else {
            return
        }
        recorder.stop()
        transcription.cancel()
        close()
    }

    private func finish() {
        guard !detached else {
            return
        }
        recorder.stop()
        seconds = Date().timeIntervalSince(notes.with { $0.journal.started })
        AIAssistantCallListener.finishing[ObjectIdentifier(self)] = self
        transcription.finish()
    }

    private func deliver(failure: String?) {
        guard !detached else {
            return
        }
        let notes = self.notes.with { $0 }
        let isLocked = LocalAgentPasscodeGate.shared.isLocked || AIAssistantEncryptedStorage.isLocked
        let ending = notes.end(after: seconds, failure: failure, date: AIAssistantCallListener.date(notes.journal), isLocked: isLocked)
        guard ending != .wait else {
            transcription.retryDelivery()
            return
        }
        AIAssistantCallListener.carryOut(ending, of: notes.journal, at: journalURL, in: chats)
        close()
    }

    private func close() {
        accountsDisposable.dispose()
        if let removalObserver {
            NotificationCenter.default.removeObserver(removalObserver)
        }
        AIAssistantCallAudio.release(directory)
        AIAssistantCallListener.finishing.removeValue(forKey: ObjectIdentifier(self))
    }

    private var chats: AIAssistantChats? {
        return AIAssistantChats.existing(account) ?? context.map { AIAssistantChats.shared(context: $0) }
    }

    private func post(_ text: String) {
        let journal = notes.with { $0.journal }
        chats.map { AIAssistantCallListener.chat(for: journal, in: $0) }?.receive(text)
    }
}

func assistantCallSpeakerName(_ label: String, isGroup: Bool, title: String, you: @autoclosure () -> String) -> String {
    guard !isGroup else { return label }
    switch label {
    case AIAssistantSpeakerSegmenter.me: return you()
    case AIAssistantSpeakerSegmenter.remote: return title
    default: return label
    }
}
