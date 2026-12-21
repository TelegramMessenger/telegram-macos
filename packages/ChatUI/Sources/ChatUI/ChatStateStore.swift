import Postbox
import TelegramCore
import SwiftSignalKit
import OnDeviceSpeech
import ChatHistoryModel
import InAppSettings
import TelegramMedia
import TelegramTheme
import TelegramUtils
import ThemeSettings

struct ChatControllerState : Equatable {
    var transribe: [MessageId: TranscribeAudioState] = [:]
    var useLocalVoiceTranscription = false
    var prefersLocalVoiceTranscription = false
    var localVoiceTranscriptions: [MessageId: LocalVoiceTranscriptionState] = [:]
    var topicCreatorId: PeerId?
    var threadLoading: MessageId?
    var pollAnswers: [MessageId : ChatPollStateData] = [:]
    var mediaRevealed: Set<MessageId> = Set()
    var translate: ChatLiveTranslateContext.State?
    var storyState: PeerExpiringStoryListContext.State?
    var presentation:TelegramPresentationTheme = theme
    var bespoke_wallpaper: ThemeWallpaper?
    var presentation_emoticon: ChatTheme? = nil
    var factCheck: Set<MessageId> = Set()
    var solutionRevealed: Set<MessageId> = Set()
    
    var quoteRevealed: Set<QuoteMessageIndex> = Set()
    var detailsExpanded: Set<DetailsMessageIndex> = Set()

    var codeSyntaxes = ChatVersionedCodeSyntaxes()
    
    var peerStatus: PeerStatusSettings? = nil
    
    var commonGroups: GroupsInCommonState?
    
    var monoforumState: MonoforumUIState?

    var walletFiatRate: WalletFiatRateProjection?

    var lockdownGeneration: Int = 0

    var presentationResolved: Bool = false

    mutating func setLocalVoiceTranscription(preferred: Bool, enabled: Bool) {
        guard prefersLocalVoiceTranscription != preferred || useLocalVoiceTranscription != enabled else { return }
        prefersLocalVoiceTranscription = preferred
        useLocalVoiceTranscription = enabled
        transribe.removeAll()
        localVoiceTranscriptions.removeAll()
    }
}

struct ChatHistoryOverlay : Equatable {
    var mediaRevealed: Set<MessageId>
    var factCheck: Set<MessageId>
    var solutionRevealed: Set<MessageId>
    var pollAnswers: [MessageId : ChatPollStateData]
    var threadLoading: MessageId?
    var transribe: [MessageId: TranscribeAudioState]

    init(_ state: ChatControllerState) {
        self.mediaRevealed = state.mediaRevealed
        self.factCheck = state.factCheck
        self.solutionRevealed = state.solutionRevealed
        self.pollAnswers = state.pollAnswers
        self.threadLoading = state.threadLoading
        self.transribe = state.transribe
    }

    func changedIds(from previous: ChatHistoryOverlay) -> Set<MessageId> {
        var ids = mediaRevealed.symmetricDifference(previous.mediaRevealed)
        ids.formUnion(factCheck.symmetricDifference(previous.factCheck))
        ids.formUnion(solutionRevealed.symmetricDifference(previous.solutionRevealed))
        for id in Set(pollAnswers.keys).union(previous.pollAnswers.keys) where pollAnswers[id] != previous.pollAnswers[id] {
            ids.insert(id)
        }
        for id in Set(transribe.keys).union(previous.transribe.keys) where transribe[id] != previous.transribe[id] {
            ids.insert(id)
        }
        if threadLoading != previous.threadLoading {
            if let id = threadLoading { ids.insert(id) }
            if let id = previous.threadLoading { ids.insert(id) }
        }
        return ids
    }

    func data(for id: MessageId, _ data: MessageEntryAdditionalData) -> MessageEntryAdditionalData {
        data.withOverlay(isRevealed: mediaRevealed.contains(id), factCheckRevealed: factCheck.contains(id), solutionRevealed: solutionRevealed.contains(id), pollStateData: pollAnswers[id] ?? ChatPollStateData(), isThreadLoading: threadLoading == id, transribeState: transribe[id])
    }
}

struct ChatVersionedCodeSyntaxes : Equatable {
    private(set) var cache = CodeSyntaxCache()
    private(set) var generation: Int = 0

    var values: [CodeSyntaxKey: CodeSyntaxResult] { cache.values }

    mutating func touch(_ key: CodeSyntaxKey) -> Bool {
        cache.touch(key)
    }

    mutating func insert(_ result: CodeSyntaxResult, for key: CodeSyntaxKey) {
        cache.insert(result, for: key)
        generation &+= 1
    }

    static func == (lhs: ChatVersionedCodeSyntaxes, rhs: ChatVersionedCodeSyntaxes) -> Bool {
        lhs.generation == rhs.generation
    }
}

final class ChatStateStore {
    let current: Atomic<ChatControllerState> = Atomic(value: ChatControllerState())
    let value: ValuePromise<ChatControllerState> = ValuePromise(ignoreRepeated: true)
    let header: ValuePromise<ChatControllerHeaderState> = ValuePromise(ignoreRepeated: true)
    private var headerCounters: ChatTitleCounters = .init()

    func update(_ f: (ChatControllerState) -> ChatControllerState) {
        let state = current.modify(f)
        value.set(state)
        publishHeader(state)
    }

    func publishHeader(_ state: ChatControllerState) {
        guard state.presentationResolved else {
            return
        }
        header.set(ChatControllerHeaderState(storyState: state.storyState, answersAndOnline: headerCounters, monoforumState: state.monoforumState))
    }

    func updateHeaderCounters(_ counters: ChatTitleCounters) {
        headerCounters = counters
        publishHeader(current.with { $0 })
    }
}
