package enum NewsForYouOpening {
    case keep, offer, replace

    package static func action(lastShown: Double?, now: Double, returning: Bool) -> Self {
        if let lastShown, now >= lastShown {
            if now - lastShown < 600 { return .keep }
            if now - lastShown < 3600 { return .offer }
        }
        return returning ? .offer : .replace
    }
}
