package enum StoryReactionDecision<Payload> {
    case apply(Payload), offerPremium, ignore
}

package enum StoryReactionPick<File> {
    case builtin(String), custom(Int64, File?), stars

    package func like(subscribed: @autoclosure () -> Bool, premiumEmoji: (File) -> Bool) -> StoryReactionDecision<Void> {
        switch self {
        case .stars: return .ignore
        case let .custom(_, file?) where premiumEmoji(file) && !subscribed(): return .offerPremium
        default: return .apply(())
        }
    }

    package func reply(subscribed: @autoclosure () -> Bool, premiumEmoji: (File) -> Bool, text: (File) -> String?) -> StoryReactionDecision<(text: String, custom: (id: Int64, file: File)?)> {
        switch self {
        case let .builtin(text): return .apply((text, nil))
        case let .custom(id, file?):
            guard let text = text(file) else { return .ignore }
            return premiumEmoji(file) && !subscribed() ? .offerPremium : .apply((text, (id, file)))
        case .custom, .stars: return .ignore
        }
    }
}

package func storyLikeSelection<Reaction: Equatable>(current: Reaction?, picked: Reaction, resetIfNeeded: Bool) -> Reaction? {
    current == picked || (resetIfNeeded && current != nil) ? nil : picked
}
