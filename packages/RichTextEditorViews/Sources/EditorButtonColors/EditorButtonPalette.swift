package enum EditorButtonPalette<Ink> {
    case neutral(fill: Ink, label: Ink?, blockFill: Ink?, blockLabel: Ink?)
    case primary(fill: Ink?, label: Ink?)
    case tinted(Ink)

    package func colors(isDisabled: Bool, isLink: Bool, isBlockPill: Bool,
                        link: Ink, foreground: Ink, clear: Ink, white: Ink,
                        withAlpha: (Ink, Double) -> Ink) -> (fill: Ink, label: Ink) {
        let fill: Ink
        let label: Ink
        switch self {
        case _ where isLink:
            (fill, label) = (clear, link)
        case let .neutral(base, _, blockFill, blockLabel) where isBlockPill:
            (fill, label) = (blockFill ?? base, blockLabel ?? foreground)
        case let .neutral(base, text, _, _):
            (fill, label) = (base, text ?? link)
        case let .primary(base, text):
            (fill, label) = (base ?? link, text ?? white)
        case let .tinted(tint):
            (fill, label) = (withAlpha(tint, 0.15), tint)
        }
        return (fill, isDisabled ? withAlpha(label, 0.4) : label)
    }
}
