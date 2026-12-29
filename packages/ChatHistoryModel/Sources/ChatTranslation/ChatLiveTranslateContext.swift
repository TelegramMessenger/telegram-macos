import Foundation
import FoundationUtils
import InAppSettings
import SwiftSignalKit
import TelegramCore
import TranslationLanguages

public struct ChatTranslationEnvironment {
    let engine: TelegramEngine
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    let language: Signal<String, NoError>
    let currentLanguage: () -> String
    let isAvailable: () -> Bool
    let requestFailed: (_ limited: Bool) -> Void

    public init(engine: TelegramEngine, accountManager: AccountManager<TelegramAccountManagerTypes>, language: Signal<String, NoError>, currentLanguage: @escaping () -> String,
                isAvailable: @escaping () -> Bool, requestFailed: @escaping (_ limited: Bool) -> Void) {
        (self.engine, self.accountManager, self.language, self.currentLanguage) = (engine, accountManager, language, currentLanguage)
        (self.isAvailable, self.requestFailed) = (isAvailable, requestFailed)
    }
}

public struct ChatTranslationState: Codable {
    public enum CodingKeys: String, CodingKey {
        case baseLang, fromLang, toLang, isEnabled, paywall, tone
    }

    public var baseLang: String
    public var fromLang: String
    public var toLang: String?
    public var isEnabled: Bool?
    public var paywall: Bool
    public var tone: TranslationTone?

    public init(baseLang: String, fromLang: String, toLang: String?, isEnabled: Bool?, paywall: Bool, tone: TranslationTone? = nil) {
        self.baseLang = baseLang
        self.fromLang = fromLang
        self.toLang = toLang
        self.isEnabled = isEnabled
        self.paywall = paywall
        self.tone = tone
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        baseLang = try container.decode(String.self, forKey: .baseLang)
        fromLang = try container.decode(String.self, forKey: .fromLang)
        toLang = try container.decodeIfPresent(String.self, forKey: .toLang)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled)
        paywall = try container.decodeIfPresent(Bool.self, forKey: .paywall) ?? false
        tone = (try container.decodeIfPresent(String.self, forKey: .tone)).flatMap(TranslationTone.init)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(baseLang, forKey: .baseLang)
        try container.encode(fromLang, forKey: .fromLang)
        try container.encodeIfPresent(toLang, forKey: .toLang)
        try container.encodeIfPresent(isEnabled, forKey: .isEnabled)
        try container.encode(paywall, forKey: .paywall)
        try container.encodeIfPresent(tone?.rawValue, forKey: .tone)
    }
}

private func chatTranslationCacheKey(_ peerId: EnginePeer.Id) -> EngineRawValueBoxKey {
    let key = EngineRawValueBoxKey(length: 8)
    key.setInt64(0, value: peerId.id._internalGetInt64Value())
    return key
}

private func cachedChatTranslationState(engine: TelegramEngine, peerId: EnginePeer.Id) -> Signal<ChatTranslationState?, NoError> {
    engine.data.subscribe(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.translationState, id: chatTranslationCacheKey(peerId)))
    |> map { $0?.get(ChatTranslationState.self) }
}

private func updateChatTranslationState(engine: TelegramEngine, peerId: EnginePeer.Id, state: ChatTranslationState) -> Signal<Never, NoError> {
    engine.itemCache.put(collectionId: ApplicationSpecificItemCacheCollectionId.translationState, id: chatTranslationCacheKey(peerId), item: state)
}

public func storedChatTranslationState(engine: TelegramEngine, peerId: EnginePeer.Id) -> Signal<ChatTranslationState?, NoError> {
    engine.data.get(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.translationState, id: chatTranslationCacheKey(peerId)))
    |> map { $0?.get(ChatTranslationState.self) }
}

public func updateChatTranslationStateInteractively(engine: TelegramEngine, peerId: EnginePeer.Id, _ f: @escaping (ChatTranslationState) -> ChatTranslationState) -> Signal<Never, NoError> {
    storedChatTranslationState(engine: engine, peerId: peerId)
    |> mapToSignal { current in
        current.map { updateChatTranslationState(engine: engine, peerId: peerId, state: f($0)) } ?? .never()
    }
}

private func chatTranslationLanguageCode(_ code: String) -> String {
    let components = code.replacingOccurrences(of: "_", with: "-").lowercased().components(separatedBy: "-")
    let language = components.first ?? code
    switch language {
    case "zh":
        if components.contains("hans") { return "zh-CN" }
        return components.contains(where: { $0 == "hant" || $0 == "tw" || $0 == "hk" || $0 == "mo" }) ? "zh-TW" : "zh-CN"
    case "iw":
        return "he"
    default:
        return Translate.normalizeLanguageCode(language)
    }
}

private let chatTranslationRecognizableLanguages = Set(TextLanguageDetector.languages.map { chatTranslationLanguageCode($0.rawValue) })

private func chatTranslationNeedsTranslation(_ texts: [String], toLang: String) -> Bool {
    let target = chatTranslationLanguageCode(toLang)
    guard chatTranslationRecognizableLanguages.contains(target) else { return false }
    for text in texts {
        for sentence in TextLanguageDetector.sentences(in: text) {
            var remaining = sentence[...]
            while !remaining.isEmpty {
                let sample = String(remaining.prefix(256))
                remaining = remaining.dropFirst(sample.count)
                if TextLanguageDetector.probabilityOfAnotherLanguage(in: sample, than: { chatTranslationLanguageCode($0.rawValue) == target }) >= 0.9 { return true }
            }
        }
    }
    return false
}

private func appendChatTranslationTexts(_ blocks: [InstantPageBlock], to texts: inout [String]) {
    for block in blocks {
        switch block {
        case let .title(text), let .subtitle(text), let .header(text), let .subheader(text),
             let .paragraph(text), let .footer(text), let .kicker(text), let .thinking(text),
             let .heading(text, _), let .authorDate(text, _), let .preformatted(text, _),
             let .relatedArticles(text, _):
            texts.append(text.plainText)
        case let .list(items, _):
            for item in items {
                switch item {
                case let .text(text, _, _): texts.append(text.plainText)
                case let .blocks(blocks, _, _): appendChatTranslationTexts(blocks, to: &texts)
                case .unknown: break
                }
            }
        case let .blockQuote(blocks, caption, _), let .details(caption, blocks, _):
            texts.append(caption.plainText)
            appendChatTranslationTexts(blocks, to: &texts)
        case let .pullQuote(text, caption):
            texts.append(contentsOf: [text.plainText, caption.plainText])
        case let .cover(block):
            appendChatTranslationTexts([block], to: &texts)
        case let .table(title, rows, _, _, _):
            texts.append(title.plainText)
            for row in rows { texts.append(contentsOf: row.cells.compactMap { $0.text?.plainText }) }
        case let .postEmbed(_, _, _, _, _, blocks, caption), let .collage(blocks, caption), let .slideshow(blocks, caption):
            appendChatTranslationTexts(blocks, to: &texts)
            texts.append(contentsOf: [caption.text.plainText, caption.credit.plainText])
        case let .image(_, caption, _, _, _), let .video(_, caption, _, _, _),
             let .audio(_, caption), let .document(_, caption), let .webEmbed(_, _, _, caption, _, _, _),
             let .map(_, _, _, _, caption):
            texts.append(contentsOf: [caption.text.plainText, caption.credit.plainText])
        case let .buttonRow(_, buttons):
            texts.append(contentsOf: buttons.map(\.text.plainText))
        default:
            break
        }
    }
}

private func richTextBlocksForTranslation(in message: EngineRawMessage) -> [InstantPageBlock]? {
    (message.attributes.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute)
        .map { ($0.fullInstantPage ?? $0.instantPage).blocks }
}

private func appendPollTexts(in message: EngineRawMessage, to texts: inout [String]) {
    guard let poll = message.media.first as? TelegramMediaPoll else { return }
    texts.append(poll.text)
    texts.append(contentsOf: poll.options.map(\.text))
    if let solution = poll.results.solution { texts.append(solution.text) }
}

func canTranslateChatMessage(_ message: EngineRawMessage, accountPeerId: EnginePeer.Id?, toLang: String, transcription: Bool = false) -> Bool {
    guard let accountPeerId, message.author?.id == accountPeerId || !message.effectivelyIncoming(accountPeerId) else { return true }
    if transcription {
        guard let transcription = message.audioTranscription, !transcription.isPending else { return false }
        return chatTranslationNeedsTranslation([transcription.text], toLang: toLang)
    }
    var texts = [message.text]
    if let blocks = richTextBlocksForTranslation(in: message) { appendChatTranslationTexts(blocks, to: &texts) }
    appendPollTexts(in: message, to: &texts)
    return chatTranslationNeedsTranslation(texts, toLang: toLang)
}

public struct ChatTranslationSource: Equatable {
    private let text: String
    private let entities: [MessageTextEntity]
    private let richText: [InstantPageBlock]?
    private let pollTexts: [String]

    public init(_ message: EngineRawMessage) {
        self.text = message.text
        self.entities = message.textEntitiesAttribute?.entities ?? []
        self.richText = richTextBlocksForTranslation(in: message)
        var pollTexts: [String] = []
        appendPollTexts(in: message, to: &pollTexts)
        self.pollTexts = pollTexts
    }
}

struct ChatTranslationMessages {
    let messages: [EngineRawMessage]
    let sources: [ChatLiveTranslateContext.State.Key: ChatTranslationSource]
    let eligibility: [ChatLiveTranslateContext.State.Key: ChatTranslationSource]

    init(_ messages: [EngineRawMessage], replies: [EngineRawMessage], accountPeerId: EnginePeer.Id?, toLang: String) {
        let eligible = messages.filter { canTranslateChatMessage($0, accountPeerId: accountPeerId, toLang: toLang) }
        var ids = Set<EngineMessage.Id>()
        self.messages = (eligible + replies).filter { ids.insert($0.id).inserted }.sorted { $0.id < $1.id }
        var sources: [ChatLiveTranslateContext.State.Key: ChatTranslationSource] = [:]
        for message in messages + replies {
            let key = ChatLiveTranslateContext.State.Key(id: message.id, toLang: toLang)
            if sources[key] == nil { sources[key] = ChatTranslationSource(message) }
        }
        self.sources = sources
        var eligibility: [ChatLiveTranslateContext.State.Key: ChatTranslationSource] = [:]
        for message in eligible {
            let key = ChatLiveTranslateContext.State.Key(id: message.id, toLang: toLang)
            eligibility[key] = sources[key]
        }
        self.eligibility = eligibility
    }
}

public final class ChatLiveTranslateContext {
    public struct State: Equatable {
        public enum Result: Equatable {
            case loading(toLang: String)
            case complete(toLang: String)
            public var toLang: String {
                switch self { case let .loading(toLang), let .complete(toLang): return toLang }
            }
        }

        public enum TranscriptionResult: Equatable {
            case loading(toLang: String)
            case complete(toLang: String, text: String)
            public var toLang: String {
                switch self { case let .loading(toLang), let .complete(toLang, _): return toLang }
            }
            public var text: String? {
                if case let .complete(_, text) = self { return text }
                return nil
            }
        }

        public enum SummarizeResult: Equatable {
            case loading(toLang: String?)
            case complete(toLang: String?)
            public var toLang: String? {
                switch self { case let .loading(toLang), let .complete(toLang): return toLang }
            }
        }

        public struct Key: Hashable {
            public let id: EngineMessage.Id
            public let toLang: String
            public static func Key(id: EngineMessage.Id, toLang: String) -> Key { .init(id: id, toLang: toLang) }
            public init(id: EngineMessage.Id, toLang: String) { self.id = id; self.toLang = toLang }
        }

        public struct TranscriptionKey: Hashable {
            public let id: EngineMessage.Id
            public let toLang: String
            public static func Key(id: EngineMessage.Id, toLang: String) -> TranscriptionKey { .init(id: id, toLang: toLang) }
            public init(id: EngineMessage.Id, toLang: String) { self.id = id; self.toLang = toLang }
        }

        public struct SummarizeKey: Hashable {
            public let id: EngineMessage.Id
            public static func Key(id: EngineMessage.Id) -> SummarizeKey { .init(id: id) }
            public init(id: EngineMessage.Id) { self.id = id }
        }

        public struct Transcription: Equatable {
            public var messageId: EngineMessage.Id
            public var string: String
            public init(messageId: EngineMessage.Id, string: String) { self.messageId = messageId; self.string = string }
        }

        public var canTranslate: Bool
        public var translate: Bool
        public var autotranslate: Bool
        public var from: String
        public var to: String
        public var paywall: Bool
        public var tone: TranslationTone = .neutral
        public var result: [Key: Result]
        public var translationEligibility: [Key: ChatTranslationSource] = [:]
        public var transcriptionResult: [TranscriptionKey: TranscriptionResult]
        public var summarizeResult: [SummarizeKey: SummarizeResult]
        fileprivate var queued: [QueuedMessage] = []
        fileprivate var queuedTranscriptions: [Transcription] = []
        fileprivate var queuedSummarizes: [EngineMessage.Id] = []
        fileprivate var published: State { var state = self; (state.queued, state.queuedTranscriptions, state.queuedSummarizes) = ([], [], []); return state }

        public static let `default` = State(canTranslate: false, translate: false, autotranslate: false, from: "", to: "", paywall: false, result: [:], transcriptionResult: [:], summarizeResult: [:])

        public init(canTranslate: Bool, translate: Bool, autotranslate: Bool, from: String, to: String, paywall: Bool, tone: TranslationTone = .neutral, result: [Key: Result], transcriptionResult: [TranscriptionKey: TranscriptionResult], summarizeResult: [SummarizeKey: SummarizeResult]) {
            self.canTranslate = canTranslate
            self.translate = translate
            self.autotranslate = autotranslate
            self.from = from
            self.to = to
            self.paywall = paywall
            self.tone = tone
            self.result = result
            self.transcriptionResult = transcriptionResult
            self.summarizeResult = summarizeResult
        }

        public func translationResult(for message: EngineRawMessage, accountPeerId: EnginePeer.Id?) -> Result? {
            guard canTranslate, translate else { return nil }
            guard let candidate = replyTranslationResult(for: message) else { return nil }
            return canTranslateChatMessage(message, accountPeerId: accountPeerId, toLang: to) ? candidate : nil
        }

        public func replyTranslationResult(for message: EngineRawMessage) -> Result? {
            if canTranslate, translate, message.attributes.hasTranslationAttribute(toLang: to, poll: message.media.first as? TelegramMediaPoll) {
                return .complete(toLang: to)
            }
            return result[.Key(id: message.id, toLang: to)]
        }

        mutating func updateTranslation(_ batch: ChatTranslationMessages, toLang: String) {
            guard canTranslate, translate, to == toLang else { return }
            for (key, source) in batch.sources where translationEligibility[key].map({ $0 != source }) == true {
                result.removeValue(forKey: key)
                queued.removeAll { $0.id == key.id }
            }
            for message in batch.messages {
                let key = Key(id: message.id, toLang: toLang)
                if message.attributes.hasTranslationAttribute(toLang: toLang, poll: message.media.first as? TelegramMediaPoll) {
                    result[key] = .complete(toLang: toLang)
                } else if result[key] == .complete(toLang: toLang) {
                    result.removeValue(forKey: key)
                    queued.removeAll { $0.id == message.id }
                }
            }
            translationEligibility = batch.eligibility
        }

        public func transcriptionTranslationResult(for message: EngineRawMessage, accountPeerId: EnginePeer.Id?) -> TranscriptionResult? {
            guard canTranslate, translate, !transcriptionResult.isEmpty,
                  let stored = transcriptionResult[.Key(id: message.id, toLang: to)],
                  canTranslateChatMessage(message, accountPeerId: accountPeerId, toLang: to, transcription: true) else {
                return nil
            }
            return stored
        }
    }

    private let peerId: EnginePeer.Id
    private let environment: ChatTranslationEnvironment
    private let visibleChoice: Promise<ChatTranslationState>?
    private let visibleChoiceValue = Atomic(value: ChatTranslationState(baseLang: "", fromLang: "", toLang: nil, isEnabled: nil, paywall: false))
    private let statePromise = ValuePromise<State>(ignoreRepeated: true)
    private let stateValue = Atomic(value: State.default)
    private let shouldDisposable = MetaDisposable()
    private let actionsDisposable = DisposableSet()
    private let holderDisposable = MetaDisposable()
    private let summarizeCompletedPipe = ValuePipe<EngineMessage.Id>()
    private var pendingSummarizeScrollMessageId: EngineMessage.Id?
    private var holder: [EngineMessage.Id: ChatTranslationSource] = [:]
    private var refusalSaid = false

    public var state: Signal<State, NoError> { statePromise.get() |> map(\.published) |> distinctUntilChanged }
    public var summarizeCompleted: Signal<EngineMessage.Id, NoError> { summarizeCompletedPipe.signal() }

    private func updateState(_ update: (inout State) -> Void) {
        statePromise.set(stateValue.modify { state in
            var state = state
            update(&state)
            return state
        })
    }

    deinit {
        shouldDisposable.dispose()
        actionsDisposable.dispose()
        holderDisposable.dispose()
    }

    public init(peerId: EnginePeer.Id, environment: ChatTranslationEnvironment, visit: (from: String, to: String)? = nil, visibleHistory: Signal<[EngineRawMessage], NoError>? = nil) {
        self.peerId = peerId
        self.environment = environment
        let translationState: Signal<ChatTranslationState?, NoError>
        if let visit, visibleHistory == nil {
            let state = ChatTranslationState(baseLang: visit.to, fromLang: visit.from, toLang: visit.to, isEnabled: true, paywall: false)
            _ = visibleChoiceValue.swap(state)
            let choice = Promise(state)
            self.visibleChoice = choice
            translationState = choice.get() |> map { Optional($0) }
        } else if let visibleHistory {
            let visibleChoice = Promise(visibleChoiceValue.with { $0 })
            self.visibleChoice = visibleChoice
            translationState = combineLatest(queue: prepareQueue, visibleChatTranslationState(environment, messages: visibleHistory), visibleChoice.get())
            |> map { detected, choice -> ChatTranslationState? in
                guard var detected else { return nil }
                detected.toLang = choice.toLang
                detected.isEnabled = choice.isEnabled
                detected.tone = choice.tone
                return detected
            }
        } else {
            self.visibleChoice = nil
            translationState = chatTranslationState(environment, peerId: peerId)
        }

        typealias PeerData = TelegramEngine.EngineData.Item.Peer
        let data = environment.engine.data.subscribe(PeerData.CachedData(id: peerId), PeerData.Peer(id: environment.engine.account.peerId), PeerData.AutoTranslateEnabled(id: peerId))
        let should = combineLatest(queue: prepareQueue, data, translationState, baseAppSettings(accountManager: environment.accountManager), environment.language)
        |> map { data, translationState, settings, language -> (ChatTranslationState?, String, Bool, Bool) in
            let (cachedData, accountPeer, autoTranslate) = data
            let isPremium = accountPeer?._asPeer().isPremium
            var isHidden: Bool
            if let data = cachedData as? CachedChannelData { isHidden = data.flags.contains(.translationHidden) }
            else if let data = cachedData as? CachedGroupData { isHidden = data.flags.contains(.translationHidden) }
            else if let data = cachedData as? CachedUserData { isHidden = data.flags.contains(.translationHidden) }
            else { isHidden = true }

            var translationState = translationState
            if let isPremium {
                let showPaywall = !isPremium && (settings.paywall?.show ?? true)
                translationState?.paywall = showPaywall
                isHidden = isHidden || (!isPremium && !showPaywall)
            }
            if !environment.isAvailable() { isHidden = true }

            let active = !isHidden && translationState?.fromLang != translationState?.toLang ? translationState : nil
            return (active, language, isPremium == true, autoTranslate)
        } |> deliverOnPrepareQueue

        shouldDisposable.set(should.start(next: { [weak self] state, language, isPremium, autoTranslate in
            self?.updateState { current in
                let to = Translate.normalizeLanguageCode(state?.toLang ?? language)
                let toUpdated = current.to != to
                current.tone = state?.tone ?? .neutral
                if let state, !Translate.isLanguage(state.fromLang, in: [to]), !state.fromLang.isEmpty {
                    current.from = state.fromLang
                    current.to = to
                    current.canTranslate = true
                } else {
                    current.canTranslate = false
                }
                current.translate = state?.isEnabled.map { $0 && isPremium } ?? autoTranslate
                current.autotranslate = autoTranslate
                current.paywall = isPremium ? false : (state?.paywall ?? false)
                if !current.canTranslate || !current.translate || toUpdated {
                    current.result = [:]
                    current.translationEligibility = [:]
                    current.queued = []
                    current.queuedTranscriptions = []
                    self?.holder.removeAll()
                    self?.refusalSaid = false
                }
            }
        }))

        actionsDisposable.add(statePromise.get().start(next: { [weak self] state in
            prepareQueue.justDispatch {
                if !state.queued.isEmpty {
                    let messageIds = selectTranslationBatch(queued: state.queued, existing: state.result, toLang: state.to)
                    if !messageIds.isEmpty { self?.activateTranslation(for: messageIds, state: state) }
                }
                for transcription in state.queuedTranscriptions where state.transcriptionResult[.Key(id: transcription.messageId, toLang: state.to)] == nil {
                    self?.activateTranscriptionTranslation(for: transcription.messageId, text: transcription.string, state: state)
                }
                for id in state.queuedSummarizes where state.summarizeResult[.Key(id: id)] == nil {
                    self?.activateSummarization(for: id, state: state)
                }
            }
        }))
    }

    private func runRequest<T, E>(_ signal: Signal<T, E>, next: ((T) -> Void)? = nil, error: ((E) -> Void)? = nil, completed: (() -> Void)? = nil) {
        let disposable = MetaDisposable()
        actionsDisposable.add(disposable)
        let cleanup = { [weak self, weak disposable] in
            if let disposable { self?.actionsDisposable.remove(disposable) }
        }
        disposable.set(signal.start(next: next, error: { err in
            error?(err)
            cleanup()
        }, completed: {
            completed?()
            cleanup()
        }))
    }

    private func activateTranslation(for msgIds: [EngineMessage.Id], state: State) {
        let targetLang = state.to
        let sentIds = Set(msgIds)
        updateState { current in
            current.queued.removeAll { sentIds.contains($0.id) }
            for id in msgIds { current.result[.Key(id: id, toLang: targetLang)] = .loading(toLang: targetLang) }
        }
        runRequest(
            environment.engine.messages.translateMessages(messageIds: msgIds, fromLang: nil, toLang: targetLang, enableLocalIfPossible: false, tone: state.tone),
            error: { [weak self] error in
                var nothingTranslated = false
                self?.updateState { current in
                    for id in msgIds { current.result.removeValue(forKey: .Key(id: id, toLang: targetLang)) }
                    nothingTranslated = current.result.isEmpty && !current.autotranslate
                }
                self?.sayRefused(error)
                if nothingTranslated { self?.updateTranslationState { $0.isEnabled = false } }
            }
        )
    }

    private func sayRefused(_ error: TranslationError) {
        prepareQueue.justDispatch { [weak self] in
            guard let self, !self.refusalSaid else { return }
            self.refusalSaid = true
            DispatchQueue.main.async { [environment = self.environment] in environment.requestFailed(error == .limitExceeded) }
        }
    }

    private func activateTranscriptionTranslation(for messageId: EngineMessage.Id, text: String, state: State) {
        let targetLang = state.to
        let key: State.TranscriptionKey = .Key(id: messageId, toLang: targetLang)
        runRequest(
            environment.engine.messages.translate(text: text, toLang: targetLang, entities: [], tone: state.tone) |> deliverOn(prepareQueue),
            next: { [weak self] result in
                self?.updateState { current in
                    current.transcriptionResult[key] = (result?.0).map { .complete(toLang: targetLang, text: $0) }
                }
            },
            error: { [weak self] error in
                self?.updateState { $0.transcriptionResult.removeValue(forKey: key) }
                self?.sayRefused(error)
            }
        )
        updateState { current in
            current.queuedTranscriptions.removeAll { $0.messageId == messageId }
            current.transcriptionResult[key] = .loading(toLang: targetLang)
        }
    }

    private func activateSummarization(for messageId: EngineMessage.Id, state: State) {
        let toLang: String? = state.to
        let environment = self.environment
        let key: State.SummarizeKey = .Key(id: messageId)
        runRequest(
            environment.engine.messages.summarizeMessage(messageId: messageId, translateToLang: toLang) |> deliverOn(prepareQueue),
            error: { [weak self] error in
                self?.updateState { $0.summarizeResult.removeValue(forKey: key) }
                if self?.pendingSummarizeScrollMessageId == messageId { self?.pendingSummarizeScrollMessageId = nil }
                DispatchQueue.main.async { environment.requestFailed(error == .limitExceeded) }
            },
            completed: { [weak self] in
                self?.updateState { $0.summarizeResult[key] = .complete(toLang: toLang) }
                if self?.pendingSummarizeScrollMessageId == messageId {
                    self?.pendingSummarizeScrollMessageId = nil
                    self?.summarizeCompletedPipe.putNext(messageId)
                }
            }
        )
        updateState { current in
            current.queuedSummarizes.removeAll { $0 == messageId }
            current.summarizeResult[key] = .loading(toLang: toLang)
        }
    }

    public func summarize(_ message: EngineRawMessage) {
        prepareQueue.justDispatch { [weak self] in
            guard let self else { return }
            let (existing, toLang) = self.stateValue.with { ($0.summarizeResult[.Key(id: message.id)], $0.to as String?) }
            guard existing == nil else { return }
            if let summarizeAttribute = message.attributes.summarizeAttribute, summarizeAttribute.summaryForLang(toLang) != nil {
                self.updateState { $0.summarizeResult[.Key(id: message.id)] = .complete(toLang: toLang) }
                self.summarizeCompletedPipe.putNext(message.id)
                return
            }
            self.pendingSummarizeScrollMessageId = message.id
            self.updateState { current in
                if !current.queuedSummarizes.contains(message.id) {
                    current.queuedSummarizes.append(message.id)
                }
            }
        }
    }

    public func clearSummarize(_ messageId: EngineMessage.Id) {
        prepareQueue.justDispatch { [weak self] in
            self?.updateState { current in
                current.summarizeResult.removeValue(forKey: .Key(id: messageId))
                current.queuedSummarizes.removeAll { $0 == messageId }
            }
            self?.summarizeCompletedPipe.putNext(messageId)
        }
    }

    public func toggleTranslate() {
        let autotranslate = stateValue.with(\.autotranslate)
        updateTranslationState { current in
            current.isEnabled = current.isEnabled.map { !$0 } ?? !autotranslate
        }
    }

    private func updateTranslationState(_ update: @escaping (inout ChatTranslationState) -> Void) {
        let transform: (ChatTranslationState) -> ChatTranslationState = { state in
            var state = state
            update(&state)
            return state
        }
        if let visibleChoice {
            visibleChoice.set(.single(visibleChoiceValue.modify(transform)))
        } else {
            _ = updateChatTranslationStateInteractively(engine: environment.engine, peerId: peerId, transform).start()
        }
    }

    public func translate(_ message: [EngineRawMessage], replies: [EngineRawMessage] = []) {
        prepareQueue.justDispatch { [weak self] in
            guard let self else { return }
            let (isEnabled, toLang) = self.stateValue.with { ($0.canTranslate && $0.translate, $0.to) }
            guard isEnabled else { return }
            let batch = ChatTranslationMessages(message, replies: replies, accountPeerId: self.environment.engine.account.peerId, toLang: toLang)
            let msgs = batch.messages.filter { !$0.attributes.hasTranslationAttribute(toLang: toLang, poll: $0.media.first as? TelegramMediaPoll) && $0.id.namespace == Namespaces.Message.Cloud }
            self.updateState { $0.updateTranslation(batch, toLang: toLang) }
            let sources = Dictionary(uniqueKeysWithValues: msgs.map { ($0.id, ChatTranslationSource($0)) })
            guard self.holder != sources else { return }
            self.holder = sources
            let signal = Signal<Void, NoError>.complete() |> delay(0.01, queue: prepareQueue)
            self.holderDisposable.set(signal.start(completed: { [weak self] in
                self?.updateState { current in
                    guard current.canTranslate, current.translate, current.to == toLang else { return }
                    for msg in msgs where current.result[.Key(id: msg.id, toLang: current.to)] == nil {
                        current.queued.append(QueuedMessage(msg))
                    }
                }
            }))
        }
    }

    public func translate(toLang: String) {
        updateTranslationState { current in
            current.toLang = toLang
            current.isEnabled = true
        }
    }

    public func setTone(_ tone: TranslationTone) {
        updateTranslationState { $0.tone = tone }
    }

    public func translateTranscription(_ messages: [EngineRawMessage]) {
        prepareQueue.justDispatch { [weak self] in
            guard let self else { return }
            let (isEnabled, toLang, existing) = self.stateValue.with { ($0.canTranslate && $0.translate, $0.to, $0.transcriptionResult) }
            guard isEnabled else { return }
            let messagesToQueue = messages.compactMap { message -> State.Transcription? in
                guard canTranslateChatMessage(message, accountPeerId: self.environment.engine.account.peerId, toLang: toLang, transcription: true),
                      let transcription = message.audioTranscription, !transcription.text.isEmpty,
                      existing[.Key(id: message.id, toLang: toLang)] == nil else {
                    return nil
                }
                return State.Transcription(messageId: message.id, string: transcription.text)
            }
            guard !messagesToQueue.isEmpty else { return }
            self.updateState { current in
                guard current.translate else { return }
                for transcription in messagesToQueue where !current.queuedTranscriptions.contains(where: { $0.messageId == transcription.messageId }) {
                    current.queuedTranscriptions.append(transcription)
                }
            }
        }
    }

    public func enablePaywall() {
        _ = updateBaseAppSettingsInteractively(accountManager: environment.accountManager) {
            $0.with(\.paywall, $0.paywall?.increase() ?? .initialize())
        }.start()
    }
}

extension MessageTextEntityType {
    public var isCode: Bool {
        switch self {
        case .Code, .Pre: return true
        default: return false
        }
    }
}

private func withTranslationPolicy(_ environment: ChatTranslationEnvironment, _ body: @escaping (String, [String]) -> Signal<ChatTranslationState?, NoError>) -> Signal<ChatTranslationState?, NoError> {
    let baseLang = environment.currentLanguage()
    return baseAppSettings(accountManager: environment.accountManager) |> mapToSignal { settings in
        guard settings.translateChats else { return .single(nil) }
        let dontTranslate = settings.doNotTranslate.isEmpty ? [baseLang] : Array(settings.doNotTranslate)
        return body(baseLang, dontTranslate)
    }
}

func chatTranslationState(_ environment: ChatTranslationEnvironment, peerId: EnginePeer.Id) -> Signal<ChatTranslationState?, NoError> {
    withTranslationPolicy(environment) { baseLang, dontTranslate in
        cachedChatTranslationState(engine: environment.engine, peerId: peerId) |> mapToSignal { cached in
            if let cached, cached.baseLang == baseLang {
                return .single(Translate.isLanguage(cached.fromLang, in: dontTranslate) ? nil : cached)
            }
            return .single(nil) |> then(
                environment.engine.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 32, fixedCombinedReadStates: nil)
                |> filter { $0.0.entries.count > 10 }
                |> take(1)
                |> map { messageHistoryView, _, _ -> ChatTranslationState? in
                    guard let fromLang = mostFrequentLanguage(in: messageHistoryView.entries.map(\.message), minimumCount: 5) else { return nil }
                    let state = ChatTranslationState(baseLang: baseLang, fromLang: fromLang, toLang: nil, isEnabled: nil, paywall: false)
                    _ = updateChatTranslationState(engine: environment.engine, peerId: peerId, state: state).start()
                    return Translate.isLanguage(fromLang, in: dontTranslate) ? nil : state
                }
            )
        }
    }
}

private func visibleChatTranslationState(_ environment: ChatTranslationEnvironment, messages: Signal<[EngineRawMessage], NoError>) -> Signal<ChatTranslationState?, NoError> {
    withTranslationPolicy(environment) { baseLang, dontTranslate in
        .single(nil) |> then(
            messages
            |> filter { $0.count > 10 }
            |> take(1)
            |> deliverOn(prepareQueue)
            |> map { messages -> ChatTranslationState? in
                let latest = Array(messages.sorted { $0.index < $1.index }.suffix(32))
                guard let fromLang = mostFrequentLanguage(in: latest, minimumCount: 5), !Translate.isLanguage(fromLang, in: dontTranslate) else { return nil }
                return ChatTranslationState(baseLang: baseLang, fromLang: fromLang, toLang: nil, isEnabled: nil, paywall: false)
            }
        )
    }
}

public func chatDictationLanguage(visibleHistory: Signal<[EngineRawMessage], NoError>) -> Signal<String?, NoError> {
    visibleHistory
    |> take(1)
    |> deliverOn(prepareQueue)
    |> map { mostFrequentLanguage(in: Array($0.sorted { $0.index < $1.index }.suffix(32)), minimumCount: 2) }
    |> timeout(0.5, queue: prepareQueue, alternate: .single(nil))
}

public func chatDictationLanguage(engine: TelegramEngine, peerId: EnginePeer.Id) -> Signal<String?, NoError> {
    cachedChatTranslationState(engine: engine, peerId: peerId)
    |> take(1)
    |> mapToSignal { cached -> Signal<String?, NoError> in
        if let fromLang = cached?.fromLang, !fromLang.isEmpty { return .single(fromLang) }
        return engine.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 32, fixedCombinedReadStates: nil)
        |> filter { !$0.0.isLoading }
        |> take(1)
        |> deliverOn(prepareQueue)
        |> map { mostFrequentLanguage(in: $0.0.entries.map(\.message), minimumCount: 2) }
    }
    |> timeout(0.5, queue: prepareQueue, alternate: .single(nil))
}

struct QueuedMessage: Equatable {
    let id: EngineMessage.Id
    let length: Int
    init(_ message: EngineRawMessage) { (id, length) = (message.id, message.text.count) }
}

func selectTranslationBatch(queued: [QueuedMessage], existing: [ChatLiveTranslateContext.State.Key: ChatLiveTranslateContext.State.Result], toLang: String) -> [EngineMessage.Id] {
    var textCount = 0
    var seen = Set<EngineMessage.Id>()
    var batch: [EngineMessage.Id] = []
    for msg in queued.reversed() {
        guard existing[.Key(id: msg.id, toLang: toLang)] == nil, seen.insert(msg.id).inserted else { continue }
        let nextCount = textCount + msg.length
        if !batch.isEmpty, nextCount >= 25000 || batch.count >= 20 { break }
        textCount = nextCount
        batch.append(msg.id)
    }
    return batch.sorted(by: >)
}

func stripCodeEntitiesForLanguageDetection(_ source: String, entities: [MessageTextEntity]?) -> String {
    guard let entities, !entities.isEmpty else { return source }
    let utf16 = Array(source.utf16)
    let limit = utf16.count
    var ranges: [(lower: Int, upper: Int)] = entities.compactMap { entity in
        guard entity.type.isCode else { return nil }
        let lower = max(0, min(entity.range.lowerBound, limit))
        let upper = max(lower, min(entity.range.upperBound, limit))
        return upper > lower ? (lower, upper) : nil
    }
    guard !ranges.isEmpty else { return source }
    if ranges.count > 1 { ranges.sort { $0.lower < $1.lower } }
    var units: [UInt16] = []
    units.reserveCapacity(limit)
    var cursor = 0
    for range in ranges {
        if range.lower > cursor { units.append(contentsOf: utf16[cursor ..< range.lower]) }
        if range.upper > cursor { cursor = range.upper }
    }
    if cursor < limit { units.append(contentsOf: utf16[cursor ..< limit]) }
    return String(decoding: units, as: UTF16.self)
}

private func mostFrequentLanguage(in messages: [EngineRawMessage], minimumCount: Int) -> String? {
    var fromLangs: [String: Int] = [:]
    var count = 0
    for message in messages where message.text.count > 10 {
        let text = stripCodeEntitiesForLanguageDetection(String(message.text.prefix(256)), entities: message.textEntitiesAttribute?.entities)
        guard text.count >= 10, let fromLang = Translate.detectLanguage(for: text) else { continue }
        fromLangs[fromLang, default: 0] += 1
        count += 1
        if count >= 16 { break }
    }
    return count >= minimumCount ? fromLangs.max(by: { $0.value < $1.value })?.key : nil
}
