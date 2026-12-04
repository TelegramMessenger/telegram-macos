import LoomCore
import LoomTelegram

public enum TranslateExample: String, CaseIterable {
    case autoLanguages, defaultStyles, defaultTone, unmatchedTone, emptyTones
    case configuredStyles, configuredTone, cloudStyles, restoredId, restoredSlug, absentId, absentSlug
    case missingPeer, user, group, supergroup, channel, loading, limit, unknownError
    case standaloneAuto, standaloneNamed

    public func library() -> LoomLibraries {
        let session = TranslateLoomLibrary.Session()
        var state = session.state
        state.from = "zh-CN"
        state.translated = "Hi"
        state.toneId = "posh"
        switch self {
        case .autoLanguages:
            state.from = nil
            state.to = "unrecognized"
            state.toneId = "neutral"
        case .defaultStyles, .configuredStyles, .cloudStyles:
            session.isInputMode = true
            session.richPage = true
            state.mode = .style
            state.styleId = "prompt"
        case .standaloneAuto, .standaloneNamed:
            if self == .standaloneAuto { state.from = nil }
            session.standaloneOriginal = TranslateStandaloneOriginalText(text: String(repeating: "Original text. ", count: 24))
        case .unmatchedTone:
            state.toneId = "absent"
        case .loading:
            state.isTranslating = true
        case .limit:
            state.limitExceeded = true
        case .unknownError:
            state.translated = L.unscoped.unknownError
        default:
            break
        }
        if self == .configuredStyles || self == .configuredTone {
            session.context.appConfiguration.data = ["ai_compose_styles": [["posh", "123", ""], ["short", "0", "Server short"]]]
        }
        state.tones = self == .emptyTones ? [] : translateConfigStyles(from: session.context)
        if [.cloudStyles, .restoredId, .restoredSlug].contains(self) {
            state.styles = [
                TranslationStyleItem(id: "formal", title: "Cloud formal", fileId: 12),
                TranslationStyleItem(id: "custom_1", title: "Pirate", fileId: 34, reference: .custom(1, 2), isAuthor: true, slug: "pirate", authorId: 3)
            ]
            state.authorNames[3] = "captain"
        }
        switch self {
        case .restoredId, .absentId: state.restoredTranslationTone = .custom(1, 2)
        case .restoredSlug, .absentSlug: state.restoredTranslationTone = .slug("pirate")
        default: break
        }
        let peer = self == .user ? TelegramUser() : Peer()
        peer.isGroup = self == .group
        peer.isSupergroup = self == .supergroup
        let protected = [Self.missingPeer, .user, .group, .supergroup, .channel].contains(self)
        state.copyRestriction = TranslateLoomLibrary.Session.restriction(self == .missingPeer ? nil : peer, isProtected: protected)
        state.canCopy = state.copyRestriction == nil
        session.state = state
        let libraries = LoomLibraries([LoomTelegramLibraries.translate])
        libraries.implementSource("translate.state") { _, _, update in
            update(session.currentRecord())
            return {}
        }
        libraries.implement("translate.languageMenu") { args in
            TranslateLoomLibrary.languageMenu(selected: args.first?.text)
        }
        return libraries
    }
}
