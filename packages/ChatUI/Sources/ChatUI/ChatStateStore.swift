import TelegramCore
import SwiftSignalKit
import OnDeviceSpeech
import ChatHeaderPanels
import ChatHistoryModel
import InAppSettings
import TelegramMedia
import TelegramTheme
import TelegramUtils
import ThemeSettings

struct ChatHistoryStyle: Equatable {
    var appearance = appAppearance
    var presentation: TelegramPresentationTheme = theme
    var useLocalVoiceTranscription = false
    var prefersLocalVoiceTranscription = false
    var localVoiceTranscriptions: [EngineMessage.Id: LocalVoiceTranscriptionState] = [:]
    var topicCreatorId: EnginePeer.Id?
    var translate: ChatLiveTranslateContext.State?
    var storyReadId: Int32?
    var quoteRevealed: Set<QuoteMessageIndex> = []
    var detailsExpanded: Set<DetailsMessageIndex> = []
    var codeSyntaxes = ChatVersionedCodeSyntaxes()
    var peerStatus: PeerStatusSettings?
    var commonGroups: GroupsInCommonState?
    var monoforumState: MonoforumUIState?
    var walletFiatRate: WalletFiatRateProjection?
    var lockdownGeneration = 0
}

struct ChatHistoryOverlay: Equatable {
    var mediaRevealed: Set<EngineMessage.Id> = []
    var factCheck: Set<EngineMessage.Id> = []
    var solutionRevealed: Set<EngineMessage.Id> = []
    var spoilersRevealed: Set<EngineMessage.Id> = []
    var pollAnswers: [EngineMessage.Id: ChatPollStateData] = [:]
    var threadLoading: EngineMessage.Id?
    var transribe: [EngineMessage.Id: TranscribeAudioState] = [:]

    func changedIds(from previous: ChatHistoryOverlay) -> Set<EngineMessage.Id> {
        var ids = mediaRevealed.symmetricDifference(previous.mediaRevealed)
        ids.formUnion(factCheck.symmetricDifference(previous.factCheck))
        ids.formUnion(solutionRevealed.symmetricDifference(previous.solutionRevealed))
        ids.formUnion(spoilersRevealed.symmetricDifference(previous.spoilersRevealed))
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

    func data(for id: EngineMessage.Id, _ data: MessageEntryAdditionalData) -> MessageEntryAdditionalData {
        data.withOverlay(isRevealed: mediaRevealed.contains(id), factCheckRevealed: factCheck.contains(id), solutionRevealed: solutionRevealed.contains(id), pollStateData: pollAnswers[id] ?? ChatPollStateData(), isThreadLoading: threadLoading == id, transribeState: transribe[id], spoilerRevealed: spoilersRevealed.contains(id))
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

@dynamicMemberLookup
struct ChatControllerState {
    var history = ChatHistoryStyle()
    var overlay = ChatHistoryOverlay()
    var header = ChatHeaderInputs() {
        didSet {
            headerVersion &+= 1
            if header.peer !== oldValue.peer { historyPeer = header.peer.map(ChatHistoryPeer.init) }
            history.storyReadId = header.stories?.maxReadId
            history.topicCreatorId = header.topic?.author
            history.monoforumState = header.topicLayout
            history.translate = header.translate
        }
    }
    private(set) var headerVersion = 0
    private(set) var historyPeer: ChatHistoryPeer?
    var ads = ChatAds() {
        didSet { if ads.feed.fixed?._asMessage() !== oldValue.feed.fixed?._asMessage() { header.ad = ads.feed.fixed?._asMessage() } }
    }
    var emoticon: ChatTheme?
    var awaited: Set<AnyKeyPath> = [], followsEverySource = false

    var isResolved: Bool { followsEverySource && awaited.isEmpty }

    subscript<Value>(dynamicMember path: WritableKeyPath<ChatHistoryStyle, Value>) -> Value {
        get { history[keyPath: path] }
        _modify { yield &history[keyPath: path] }
    }

    subscript<Value>(dynamicMember path: WritableKeyPath<ChatHistoryOverlay, Value>) -> Value {
        get { overlay[keyPath: path] }
        _modify { yield &overlay[keyPath: path] }
    }

    mutating func setLocalVoiceTranscription(preferred: Bool, enabled: Bool) {
        guard history.prefersLocalVoiceTranscription != preferred || history.useLocalVoiceTranscription != enabled else { return }
        history.prefersLocalVoiceTranscription = preferred
        history.useLocalVoiceTranscription = enabled
        history.localVoiceTranscriptions.removeAll()
        overlay.transribe.removeAll()
    }
}
