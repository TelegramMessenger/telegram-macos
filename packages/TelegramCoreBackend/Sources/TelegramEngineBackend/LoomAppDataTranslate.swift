import ChatPermissions
import Foundation
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

final class LoomTranslateSession {
    private typealias Style = TelegramComposeAIMessageMode.CloudStyle
    private struct Output { let text: String, entities: [MessageTextEntity]; var page: InstantPage?, detected: String? }
    private struct RequestKey: Hashable { let mode: String; var source: String?; let language: String, style: Style.Reference?, prompt: String?, emoji: Bool }
    private enum ErrorKind { case generic, limitExceeded }

    private let makeEngine: () -> TelegramEngine
    private lazy var engine: TelegramEngine = makeEngine()
    private weak var host: (any LoomTranslateHost)?
    private let tasks = DisposableSet(), request = MetaDisposable(), reload = MetaDisposable()
    private var styles: [String: Style] = [:], restoredRef: Style.Reference?, cache: [RequestKey: Output] = [:], output: Output?
    private var currentRevision = 0, saveRevision = 0, canCopy: Bool

    init(engine: @escaping () -> TelegramEngine, host: any LoomTranslateHost) {
        (makeEngine, self.host, self.canCopy) = (engine, host, host.translateMessageId == nil)
        tasks.add(request); tasks.add(reload)
    }
    deinit { tasks.dispose() }
    private func reference(_ key: String) -> Style.Reference? { key == "restored" ? restoredRef : (key.isEmpty ? nil : styles[key]?.reference ?? .standard(key)) }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall, _ analytics: @escaping (LoomCall) -> () -> AnyObject?) {
        guard let host else { return }
        switch requestAction.fields {
        case .translateBegin(let inputWidth, let inputCollapsed, let inputMinimum):
            let height = host.translatePrepare(width: inputWidth, collapsed: inputCollapsed, minimum: inputMinimum)
            call.send("prepared", [height.map(Value.double) ?? .null])
            if let mid = host.translateMessageId { readProtection(MessageId(peerId: PeerId(mid.peerId), namespace: mid.namespace, id: mid.id), call) }
            loadStyles(call, analytics)
            if host.translateAlwaysUsePeerId != nil {
                tasks.add(ActionDisposable(action: host.translateObserveSettings { [weak self] kind, lang, emoji, ref, record in
                    self?.restoredRef = ref as? Style.Reference
                    call.send("restore", [.string(kind), lang.map(Value.string) ?? .null, .bool(emoji), record])
                }))
            }
        case .translateRemember(let inputLanguage): if host.translateInputMode { UserDefaults.settings.set(inputLanguage, forKey: "translate_input_last_to_lang") }
        case .translateTone(let inputId): host.translateTone(inputId)
        case .translateSave(let inputMode, let inputLanguage, let inputStyle, let inputEmoji):
            guard let peerId = host.translateAlwaysUsePeerId.map(PeerId.init) else { return }
            saveRevision += 1; let rev = saveRevision, held = analytics(call)()
            let cloud = host.translateCloudStyle(mode: inputMode, language: inputLanguage, emojify: inputEmoji, ref: reference(inputStyle)) as? AiComposeChatStyle
            _ = (engine.messages.setAiComposeChatStyle(peerId: peerId, style: cloud) |> deliverOnMainQueue |> afterDisposed { withExtendedLifetime(held) {} }).startStandalone(error: { [weak self] _ in
                if self?.saveRevision == rev { call.send("alwaysUseFailed", []) }
            }, completed: { [weak host] in host?.translateClearSettings() })
        case .translateRequest: runRequest(requestAction, call, analytics)
        case .translateCopy: if canCopy, let output { host.translateCopy(text: output.text, entities: output.entities) }
        case .translateEntireChat: host.translateEntireChat()
        case .translateApply(let inputSend): if let output { host.translateApply(send: inputSend, text: output.text, entities: output.entities, page: output.page) }
        case .translateOpenCocoon: host.translateOpenCocoon()
        case .translateEditStyle(let inputId):
            let key = inputId, existing = styles[key]
            if !key.isEmpty { guard case let .custom(c)? = existing?.content, c.isCreator else { return } }
            host.translateEditStyle(existing) { [weak self] newId, deleted in
                if deleted {
                    self?.styles[key] = nil
                    return call.send("styleDeleted", [.string(key)])
                }
                if existing == nil, let newId { call.send("created", [.string(String(newId))]) }
                self?.loadStyles(call, analytics)
            }
        case .translateDeleteStyle(let inputId, let inputForAll):
            guard case let .custom(style)? = styles[inputId]?.content else { return }
            let held = analytics(call)()
            let deletion = inputForAll && style.isCreator ? engine.messages.deleteAITextStyle(id: style.id, accessHash: style.accessHash) : engine.messages.unsaveAITextStyle(id: style.id, accessHash: style.accessHash)
            _ = (deletion |> afterDisposed { withExtendedLifetime(held) {} }).startStandalone()
            styles[inputId] = nil
        default: break
        }
    }

    static func canCopyMessage(_ message: Message?, cachedData: CachedPeerData?, peer: Peer?) -> Bool {
        message.map { !$0.containsSecretMedia && !$0.isCopyProtected(cachedData: cachedData, peer: peer) } == true
    }

    private func readProtection(_ id: MessageId, _ call: LoomCall) {
        let info = engine.data.get(EngineItem.Messages.Message(id: id), EngineItem.Peer.CachedData(id: id.peerId), EngineItem.Peer.Peer(id: id.peerId))
        tasks.add((info |> deliverOnMainQueue).start(next: { [weak self] message, cached, peer in
            guard let self else { return }
            let chat = peer?._asPeer()
            canCopy = Self.canCopyMessage(message?._asMessage(), cachedData: cached, peer: chat)
            let isGroup = (chat as? TelegramGroup) != nil || { if case .group? = (chat as? TelegramChannel)?.info { return true }; return false }()
            call.send("protection", [.bool(canCopy), .string(canCopy ? "" : (chat == nil || chat is TelegramUser ? "chat" : isGroup ? "group" : "channel"))])
        }))
    }

    private func loadStyles(_ call: LoomCall, _ analytics: @escaping (LoomCall) -> () -> AnyObject?) {
        let held = analytics(call)()
        reload.set((engine.messages.composeAIMessageStyles() |> deliverOnMainQueue |> afterDisposed { withExtendedLifetime(held) {} }).start(next: { [weak self] items in
            guard let self else { return }
            var map: [String: Style] = [:], records: [Value] = [], authorIds = Set<PeerId>()
            for style in items {
                let id, title, fileId, slug, authorId: String, isCustom, isAuthor: Bool
                switch style.content {
                case let .standard(s):
                    (id, title, fileId, isCustom, isAuthor, slug, authorId) = (s.type, s.title, (s.emojiFileId ?? 0) == 0 ? "" : String(s.emojiFileId ?? 0), false, false, "", "")
                case let .custom(s):
                    (id, title, fileId, isCustom, isAuthor, slug, authorId) = ("custom_\(s.id)", s.title, (s.emojiFileId ?? 0) == 0 ? "" : String(s.emojiFileId ?? 0), true, s.isCreator, s.slug, s.authorId.map { String($0.toInt64()) } ?? "")
                    if let aid = s.authorId { authorIds.insert(aid) }
                }
                if map[id] == nil { map[id] = style }
                records.append(.record(["id": .string(id), "title": .string(title), "fileId": .string(fileId), "isCustom": .bool(isCustom), "isAuthor": .bool(isAuthor), "slug": .string(slug), "authorId": .string(authorId)]))
            }
            styles = map; call.send("stylesLoaded", [.list(records)])
            guard !authorIds.isEmpty else { return }
            let heldAuthors = analytics(call)()
            tasks.add((engine.data.get(EngineDataMap(authorIds.map { EngineItem.Peer.Peer(id: $0) })) |> deliverOnMainQueue |> afterDisposed { withExtendedLifetime(heldAuthors) {} }).start(next: { peers in
                for (id, peer) in peers { if let name = peer?.addressName, !name.isEmpty { call.send("author", [.peerKey(id), .string(name)]) } }
            }))
        }))
    }

    private func runRequest(_ requestAction: LoomActionRequest, _ call: LoomCall, _ analytics: @escaping (LoomCall) -> () -> AnyObject?) {
        guard case let .translateRequest(revision, mode, source, language, styleKey, prompt, emoji) = requestAction.fields, let host else { return }
        let held = analytics(call)()
        currentRevision = revision; request.set(nil)
        let ref = reference(styleKey), inputMode = host.translateInputMode
        let cloudId = host.translateMessageId.flatMap { $0.namespace == Namespaces.Message.Cloud ? MessageId(peerId: PeerId($0.peerId), namespace: $0.namespace, id: $0.id) : nil }
        let key = RequestKey(mode: mode, source: inputMode || cloudId != nil ? nil : source, language: language, style: ref, prompt: prompt, emoji: emoji)
        let original = Output(text: host.translateText, entities: host.translateEntities.compactMap { $0 as? MessageTextEntity })
        func deliver(_ result: Output) {
            output = result; host.translateSetPage(result.page)
            call.send("translated", [.int(revision), .string(result.text), host.translateDisplayEntities(result.entities), .bool(result.page != nil), result.detected.map(Value.string) ?? .null])
        }
        if mode == "original" { withExtendedLifetime(held) {}; return deliver(original) }
        if let cached = cache[key] { withExtendedLifetime(held) {}; return deliver(cached) }
        let tone = TranslationTone(rawValue: styleKey) ?? .neutral, target = mode == "translate" ? language : nil, isRichMessage = host.translateIsRichMessage
        func failure(_ error: TranslationError) -> ErrorKind { if case .limitExceeded = error { return .limitExceeded }; return .generic }
        func rich(_ page: InstantPage) -> Output { let (plain, marks) = host.translatePlainPreview(page); return Output(text: inputMode && plain.isEmpty ? original.text : plain, entities: marks.compactMap { $0 as? MessageTextEntity }, page: page) }
        let signal: Signal<Output, ErrorKind>
        if inputMode, let page = host.translateRichPage as? InstantPage {
            signal = engine.messages.composeRichMessageWithAI(instantPage: page, proofread: mode == "fix", translateToLang: target, changeStyle: ref, customPrompt: prompt, emojify: emoji) |> mapError(failure) |> map(rich)
        } else if inputMode {
            signal = engine.messages.composeMessageWithAI(text: original.text, entities: original.entities, proofread: mode == "fix", translateToLang: target, changeStyle: ref, emojify: emoji) |> mapError(failure) |> map { $0.0.isEmpty ? original : Output(text: $0.0, entities: $0.1) }
        } else if let id = cloudId {
            signal = isRichMessage
                ? (engine.messages.translateRichMessage(messageId: id, toLang: language, tone: tone) |> mapError(failure) |> map { $0.map(rich) ?? original })
                : (engine.messages.translate(text: original.text, toLang: language, tone: tone, messageId: id) |> mapError { _ in ErrorKind.generic } |> map { p in guard let p, !p.0.isEmpty else { return original }; return Output(text: p.0, entities: p.1) })
        } else {
            signal = translateBlocks(host: host, from: source, to: language, tone: tone, original: original)
        }
        request.set((signal |> deliverOnMainQueue |> afterDisposed { withExtendedLifetime(held) {} }).start(next: { [weak self] result in
            guard let self, revision == currentRevision else { return }
            if !isRichMessage || inputMode || result.page != nil {
                cache[key] = result
                if key.source == nil, let detected = result.detected { var sourced = key; sourced.source = detected; cache[sourced] = result }
            }
            deliver(result)
        }, error: { [weak self] error in
            guard let self, revision == currentRevision else { return }
            let limited = error == .limitExceeded
            output = limited ? original : nil; self.host?.translateSetPage(nil)
            call.send("translationFailed", [.int(revision), .bool(limited)])
        }))
    }

    private func translateBlocks(host: any LoomTranslateHost, from: String?, to: String, tone: TranslationTone, original: Output) -> Signal<Output, ErrorKind> {
        let mode = host.translateConfigMode
        var signals: [Signal<(String?, String, [MessageTextEntity]), ErrorKind>] = []
        for (blockText, rawEntities) in host.translateBlocks {
            let entities = rawEntities.compactMap { $0 as? MessageTextEntity }
            func alternative() -> Signal<(String?, String, [MessageTextEntity]), ErrorKind> {
                Signal { sub in ActionDisposable(action: host.translateAlternative(text: blockText, from: from, to: to) { d, r in if let r { sub.putNext((d, r, [])); sub.putCompletion() } else { sub.putError(.generic) } }) }
            }
            if mode == "enabled" {
                signals.append(engine.messages.translate(text: blockText, toLang: to, entities: entities, tone: tone) |> `catch` { error -> Signal<(String, [MessageTextEntity])?, ErrorKind> in
                    #if !DEBUG
                    guard case .tryAlternative = error else { return .fail(.generic) }
                    #endif
                    return .single(nil)
                } |> mapToSignal { $0.map { .single((nil, $0.0, $0.1)) } ?? alternative() })
            } else if mode == "alternative" { signals.append(alternative()) }
        }
        var combined: Signal<(String?, String, [MessageTextEntity]), ErrorKind> = .single((nil, "", []))
        for (index, block) in signals.enumerated() {
            let next = index == 0 ? block : (block |> delay(2.0, queue: .mainQueue()))
            combined = combined |> mapToSignal { acc in next |> map { value in
                let shift = (acc.1 as NSString).length
                return (value.0, acc.1 + value.1, acc.2 + value.2.map { var e = $0; e.range = e.range.lowerBound + shift ..< e.range.upperBound + shift; return e })
            } }
        }
        return combined |> map { detect, text, entities in var r = text.isEmpty ? original : Output(text: text, entities: entities); r.detected = detect; return r }
    }
}

extension LoomAppDataAccountBackend {
    func performTranslate(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let host = hooks.hostObject("translate.host", call) as? any LoomTranslateHost else { return }
        let engine = self.engine
        let session = translateSessions.object(forKey: host) ?? { let s = LoomTranslateSession(engine: { engine }, host: host); translateSessions.setObject(s, forKey: host); return s }()
        session.perform(requestAction, call, hooks.analytics)
    }
}
