import AppAnalytics
import ChatInputPanel
import ChatPermissions
import Foundation
import InAppSettings
import InputDataUI
import InputView
import InstantPageRendering
import LoomCore
import LoomTelegramAPI
import LoomUI
import OnDeviceSpeech
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

extension TranslateHost {
    typealias CloudStyle = TelegramComposeAIMessageMode.CloudStyle
    typealias Translated = Signal<(String?, String, [MessageTextEntity]), RequestError>
    typealias TranslateBlock = (String, [MessageTextEntity], String?, String, TranslationTone) -> Translated
    private typealias Item = TelegramEngine.EngineData.Item
    struct Output { let text: String, entities: [MessageTextEntity]; var page: InstantPage?, detected: String? }
    struct RequestKey: Hashable { let mode: String; var source: String?; let language: String, style: CloudStyle.Reference?, prompt: String?, emoji: Bool }
    enum RequestError { case generic, limitExceeded }

    func reference(_ key: String) -> CloudStyle.Reference? { key == "restored" ? restoredStyle : (key.isEmpty ? nil : styles[key]?.reference ?? .standard(key)) }

    func begin(_ call: LoomCall) {
        if let messageId { readProtection(messageId, call) }
        loadStyles(call)
        guard let settingsPeerId else { return }
        tasks.add((ChatAIEditorSettings.observe(engine: context.engine, peerId: settingsPeerId) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] settings in
            let kind = switch settings?.kind { case .style: "style"; case .translate: "translate"; case .fix: "fix"; case nil: "" }
            let record: Value = switch settings?.style {
            case let .standard(name): ["kind": "standard", "id": .string(name)]
            case let .custom(id, _): ["kind": "custom", "id": .string("custom_\(id)")]
            case let .slug(slug): ["kind": "slug", "slug": .string(slug)]
            case nil: .null
            }
            self?.restoredStyle = settings?.style
            call.send("restore", [.string(kind), .optionalString(settings?.language), .bool(settings?.emojify == true), record])
        }))
    }

    func save(_ mode: String, _ language: String, _ style: CloudStyle.Reference?, _ emojify: Bool, _ call: LoomCall) {
        guard let settingsPeerId else { return }
        let settings: ChatAIEditorSettings? = switch mode {
        case "translate": .init(kind: .translate, language: language, emojify: emojify, style: style)
        case "style": .init(kind: .style, emojify: emojify, style: style)
        case "fix": .init(kind: .fix)
        default: nil
        }
        saveRevision += 1
        let revision = saveRevision
        let saving = context.engine.messages.setAiComposeChatStyle(peerId: settingsPeerId, style: settings?.cloudStyle) |> deliverOnMainQueue
        _ = origin.preservingPresentation(saving).startStandalone(error: { [weak self] _ in
            if self?.saveRevision == revision { call.send("alwaysUseFailed", []) }
        }, completed: { [weak self] in
            if let self { ChatAIEditorSettings.save(nil, postbox: context.account.postbox, peerId: settingsPeerId) }
        })
    }

    func editStyle(_ key: String, _ call: LoomCall) {
        let existing = styles[key]
        var state: [String: Value] = ["isEditing": .bool(existing != nil)]
        if case let .custom(style)? = existing?.content {
            state.merge(["styleId": .string(String(style.id)), "accessHash": .string(String(style.accessHash)), "name": .string(style.title), "instructions": .string(style.prompt ?? ""),
                         "displayAuthor": .bool(style.authorId != nil), "fileId": .string(style.emojiFileId.map(String.init) ?? "")]) { $1 }
        }
        if !key.isEmpty { guard case let .custom(style)? = existing?.content, style.isCreator else { return } }
        origin.withPresentation { [context, origin] in
            LoomScreens.present("ai.style.edit", context: context, state: state, native: ["analyticsContext": TranslateAnalytics.capture(context, inherited: origin)], onResult: { [weak self] result in
                guard case let .record(fields) = result, fields["saved"] == .bool(true) else { return }
                TranslateAnalytics.withPresentation(context, inherited: origin) { _ in
                    if fields["deleted"] == .bool(true) {
                        self?.styles[key] = nil
                        return call.send("styleDeleted", [.string(key)])
                    }
                    if existing == nil, let id = fields["id"].flatMap({ Int64($0.text) }) { call.send("created", [.string(String(id))]) }
                    self?.loadStyles(call)
                }
            })
        }
    }

    static func canCopyMessage(_ message: Message?, cachedData: CachedPeerData?, peer: Peer?) -> Bool {
        message.map { !$0.containsSecretMedia && !$0.isCopyProtected(cachedData: cachedData, peer: peer) } == true
    }

    private func readProtection(_ id: MessageId, _ call: LoomCall) {
        let info = context.engine.data.get(Item.Messages.Message(id: id), Item.Peer.CachedData(id: id.peerId), Item.Peer.Peer(id: id.peerId))
        tasks.add((info |> deliverOnMainQueue).start(next: { [weak self] message, cached, peer in
            guard let self else { return }
            let chat = peer?._asPeer()
            canCopy = Self.canCopyMessage(message?._asMessage(), cachedData: cached, peer: chat)
            let isGroup = chat?.isGroup == true || chat?.isSupergroup == true
            call.send("protection", [.bool(canCopy), .string(canCopy ? "" : (chat == nil || chat is TelegramUser ? "chat" : isGroup ? "group" : "channel"))])
        }))
    }

    private func loadStyles(_ call: LoomCall) {
        reload.set(origin.preservingPresentation(context.engine.messages.composeAIMessageStyles() |> deliverOnMainQueue).start(next: { [weak self] items in
            guard let self else { return }
            var map: [String: CloudStyle] = [:], records: [Value] = [], authorIds = Set<PeerId>()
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
            styles = map
            call.send("stylesLoaded", [.list(records)])
            guard !authorIds.isEmpty else { return }
            tasks.add(origin.preservingPresentation(context.engine.data.get(EngineDataMap(authorIds.map { Item.Peer.Peer(id: $0) })) |> deliverOnMainQueue).start(next: { peers in
                for (id, peer) in peers { if let name = peer?.addressName, !name.isEmpty { call.send("author", [.peerKey(id), .string(name)]) } }
            }))
        }))
    }

    func run(_ revision: Int, _ request: RequestKey, _ tone: TranslationTone, _ call: LoomCall) {
        currentRevision = revision
        self.request.set(nil)
        let cloudId = messageId.flatMap { $0.namespace == Namespaces.Message.Cloud ? $0 : nil }, original = Output(text: text, entities: entities)
        var key = request
        if inputMode || cloudId != nil { key.source = nil }
        func deliver(_ result: Output) {
            output = result
            translatedPage = result.page
            call.send("translated", [.int(revision), .string(result.text), LoomInputRichText.displayRecords(result.entities), .bool(result.page != nil), .optionalString(result.detected)])
        }
        if key.mode == "original" { return deliver(original) }
        if let cached = cache[key] { return deliver(cached) }
        self.request.set(origin.preservingPresentation(translation(request, cloudId, original, tone) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, revision == currentRevision else { return }
            if !isRichMessage || inputMode || result.page != nil {
                cache[key] = result
                if key.source == nil, let detected = result.detected {
                    var sourced = key
                    sourced.source = detected
                    cache[sourced] = result
                }
            }
            deliver(result)
        }, error: { [weak self] error in
            guard let self, revision == currentRevision else { return }
            output = error == .limitExceeded ? original : nil
            translatedPage = nil
            call.send("translationFailed", [.int(revision), .bool(error == .limitExceeded)])
        }))
    }

    private func translation(_ key: RequestKey, _ cloudId: MessageId?, _ original: Output, _ tone: TranslationTone) -> Signal<Output, RequestError> {
        let proofread = key.mode == "fix", target = key.mode == "translate" ? key.language : nil, inputMode = inputMode
        func failure(_ error: TranslationError) -> RequestError { if case .limitExceeded = error { return .limitExceeded }; return .generic }
        func rich(_ page: InstantPage) -> Output {
            let (plain, marks) = richTextPlainPreview(from: page)
            return Output(text: inputMode && plain.isEmpty ? original.text : plain, entities: marks, page: page)
        }
        if inputMode, let richPage {
            return context.engine.messages.composeRichMessageWithAI(instantPage: richPage, proofread: proofread, translateToLang: target, changeStyle: key.style, customPrompt: key.prompt, emojify: key.emoji) |> mapError(failure) |> map(rich)
        }
        if inputMode {
            return context.engine.messages.composeMessageWithAI(text: text, entities: entities, proofread: proofread, translateToLang: target, changeStyle: key.style, emojify: key.emoji) |> mapError(failure) |> map { $0.0.isEmpty ? original : Output(text: $0.0, entities: $0.1) }
        }
        if let cloudId, isRichMessage {
            return context.engine.messages.translateRichMessage(messageId: cloudId, toLang: key.language, tone: tone) |> mapError(failure) |> map { $0.map(rich) ?? original }
        }
        if let cloudId {
            return context.engine.messages.translate(text: text, toLang: key.language, tone: tone, messageId: cloudId) |> mapError { _ in .generic } |> map { result in
                guard let result, !result.0.isEmpty else { return original }
                return Output(text: result.0, entities: result.1)
            }
        }
        var combined: Translated = .single((nil, "", []))
        for (index, block) in blocks.enumerated() {
            let next = translateBlock(block.0, block.1, key.source, key.language, tone), queued = index == 0 ? next : (next |> delay(2.0, queue: .mainQueue()))
            combined = combined |> mapToSignal { text in queued |> map { value in
                let shift = (text.1 as NSString).length
                return (value.0, text.1 + value.1, text.2 + value.2.map { var entity = $0; entity.range = entity.range.lowerBound + shift ..< entity.range.upperBound + shift; return entity })
            } }
        }
        return combined |> map { detected, text, entities in
            var result = text.isEmpty ? original : Output(text: text, entities: entities)
            result.detected = detected
            return result
        }
    }

    static func translate(_ engine: TelegramEngine, _ text: String, _ entities: [MessageTextEntity], from: String?, to: String, tone: TranslationTone) -> Translated {
        engine.messages.translate(text: text, toLang: to, entities: entities, tone: tone) |> `catch` { error -> Signal<(String, [MessageTextEntity])?, RequestError> in
            #if !DEBUG
            guard case .tryAlternative = error else { return .fail(.generic) }
            #endif
            return .single(nil)
        } |> mapToSignal { translated in
            if let translated { return .single((nil, translated.0, translated.1)) }
            return Translate.translateText(text: text, from: from, to: to) |> mapError { _ in .generic } |> map { ($0.detect, $0.result, []) }
        }
    }
}

final class AIStylePage: LoomBoundLibrary, LoomPageBackend {
    init?(_ arguments: LoomScreenArguments) { guard arguments.context != nil else { return nil } }
    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("page") { self } }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .deleteStyle(inputId, inputAccessHash, forAll) = action.fields else { return false }
        guard let id = Int64(inputId), let accessHash = Int64(inputAccessHash) else { return true }
        let messages = backend.engine.messages, held = backend.hooks.analytics(call)()
        let signal = forAll ? messages.deleteAITextStyle(id: id, accessHash: accessHash) : messages.unsaveAITextStyle(id: id, accessHash: accessHash)
        _ = (signal |> afterDisposed { withExtendedLifetime(held) {} }).startStandalone()
        return true
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch write.operation {
        case .customStyleSlugs, .styleExample, .createStyle, .editStyle: break
        default: return false
        }
        let messages = backend.engine.messages, held = backend.hooks.analytics(call)()
        func complete<T, E>(_ signal: Signal<T, E>, value: @escaping (T) -> Value = { _ in .null }, error: @escaping (E) -> String = { _ in "failed" }) {
            backend.complete(call, signal |> afterDisposed { withExtendedLifetime(held) {} }, value: value, error: error)
        }
        switch write.fields {
        case let .createStyle(name, prompt, displayAuthor, fileId, savedLimit):
            guard let fileId = Int64(fileId) else { complete(Signal<Never, String>.fail("generic"), error: { $0 }); break }
            let created = messages.composeAIMessageStyles() |> take(1) |> castError(String.self) |> mapToSignal { cloudStyles -> Signal<Int64?, String> in
                if cloudStyles.filter({ if case .custom = $0.content { return true } else { return false } }).count >= savedLimit { return .fail("savedLimit") }
                return messages.createAITextStyle(displayAuthor: displayAuthor, emojiFileId: fileId, title: name, prompt: prompt)
                |> map { if case let .custom(custom) = $0.content { custom.id } else { nil } }
                |> mapError { if case .premiumRequired = $0 { "savedLimit" } else { "generic" } }
            }
            complete(created, value: { $0.map { .string(String($0)) } ?? .null }, error: { $0 })
        case let .editStyle(key, hash, title, prompt, display, file):
            guard let id = Int64(key), let accessHash = Int64(hash), let fileId = Int64(file) else { break }
            complete(messages.editAITextStyle(id: id, accessHash: accessHash, displayAuthor: display, emojiFileId: fileId, title: title, prompt: prompt), error: { _ in "generic" })
        case .customStyleSlugs:
            complete(messages.composeAIMessageStyles() |> take(1), value: { styles in
                .list(styles.compactMap { if case let .custom(custom) = $0.content { Value.string(custom.slug) } else { nil } })
            })
        case let .styleExample(slug, index):
            complete(messages.getAIComposeToneExample(slug: slug, num: Int32(clamping: index)) |> take(1), value: { example in
                example.map { .record(["before": .string($0.from.text), "after": .string($0.to.text)]) } ?? .null
            })
        default: break
        }
        return true
    }
}
