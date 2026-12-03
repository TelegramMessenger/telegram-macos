import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public struct ChatAIEditorSettings: Codable, Equatable {
    public enum Kind: Int32 {
        case translate = 0
        case style = 1
        case fix = 2
    }

    private let kindValue: Int32
    public let language: String?
    public let emojify: Bool
    private let standardStyle: String?
    private let customStyleId: Int64?
    private let customStyleAccessHash: Int64?
    private let styleSlug: String?

    public init(kind: Kind, language: String? = nil, emojify: Bool = false, style: TelegramComposeAIMessageMode.CloudStyle.Reference? = nil) {
        self.kindValue = kind.rawValue
        self.language = language
        self.emojify = emojify
        if case let .slug(slug) = style {
            styleSlug = slug
        } else {
            styleSlug = nil
        }
        switch style {
        case let .standard(name):
            standardStyle = name
            customStyleId = nil
            customStyleAccessHash = nil
        case let .custom(id, accessHash):
            standardStyle = nil
            customStyleId = id
            customStyleAccessHash = accessHash
        case .slug, nil:
            standardStyle = nil
            customStyleId = nil
            customStyleAccessHash = nil
        }
    }

    public var kind: Kind {
        Kind(rawValue: kindValue) ?? .style
    }

    public var style: TelegramComposeAIMessageMode.CloudStyle.Reference? {
        if let styleSlug {
            return .slug(styleSlug)
        }
        if let standardStyle {
            return .standard(standardStyle)
        }
        if let customStyleId, let customStyleAccessHash {
            return .custom(id: customStyleId, accessHash: customStyleAccessHash)
        }
        return nil
    }

    var mode: TelegramComposeAIMessageMode? {
        let style = style.map(TelegramComposeAIMessageMode.StyleReference.style) ?? .neutral
        switch kind {
        case .translate:
            guard let language, !language.isEmpty else { return nil }
            return .translate(toLanguage: language, emojify: emojify, style: style)
        case .style:
            guard style != .neutral || emojify else { return nil }
            return .stylize(emojify: emojify, style: style)
        case .fix:
            return .proofread
        }
    }

    public var cloudStyle: AiComposeChatStyle? {
        guard mode != nil else { return nil }
        let tone: AiComposeChatStyle.Tone?
        switch style {
        case let .standard(name): tone = .standard(name)
        case let .custom(id, accessHash): tone = .custom(id: id, accessHash: accessHash)
        case let .slug(slug): tone = .slug(slug)
        case nil: tone = nil
        }
        return AiComposeChatStyle(tone: tone, toLanguage: language, emojify: emojify, proofread: kind == .fix)
    }

    private static let preferenceKeyPrefix = applicationSpecificPreferencesKey(56).getInt32(0)

    private static func key(_ peerId: PeerId) -> ValueBoxKey {
        let key = ValueBoxKey(length: 12)
        key.setInt32(0, value: preferenceKeyPrefix)
        key.setInt64(4, value: peerId.toInt64())
        return key
    }

    public static func observe(engine: TelegramEngine, peerId: PeerId) -> Signal<ChatAIEditorSettings?, NoError> {
        return engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.AiComposeStyle(id: peerId))
        |> map { cloud -> ChatAIEditorSettings? in
            guard let cloud else { return nil }
            if cloud.proofread {
                return ChatAIEditorSettings(kind: .fix)
            }
            let tone: TelegramComposeAIMessageMode.CloudStyle.Reference?
            switch cloud.tone {
            case let .standard(name): tone = .standard(name)
            case let .custom(id, accessHash): tone = .custom(id: id, accessHash: accessHash)
            case let .slug(slug): tone = .slug(slug)
            case nil: tone = nil
            }
            return ChatAIEditorSettings(kind: cloud.toLanguage == nil ? .style : .translate, language: cloud.toLanguage, emojify: cloud.emojify, style: tone)
        }
        |> distinctUntilChanged
    }

    public static func save(_ settings: ChatAIEditorSettings?, postbox: Postbox, peerId: PeerId) {
        let key = key(peerId)
        _ = postbox.transaction { transaction in
            transaction.updatePreferencesEntry(key: key, { _ in settings.flatMap { PreferencesEntry($0) } })
        }.startStandalone()
    }
}
