import Testing
import EditorButtonColors

struct EditorButtonPaletteTests {
    private enum Ink: Equatable {
        case clear, white, link, foreground, fill, label, blockFill, blockLabel, danger, success
        indirect case alpha(Ink, Double)
    }

    @Test(arguments: [false, true], [false, true])
    func colors(link: Bool, disabled: Bool) {
        let rows: [(EditorButtonPalette<Ink>, Bool, Ink, Ink)] = [
            (.neutral(fill: .fill, label: nil, blockFill: nil, blockLabel: nil), false, .fill, .link),
            (.neutral(fill: .fill, label: .label, blockFill: .blockFill, blockLabel: .blockLabel), false, .fill, .label),
            (.neutral(fill: .fill, label: .label, blockFill: nil, blockLabel: nil), true, .fill, .foreground),
            (.neutral(fill: .fill, label: nil, blockFill: .blockFill, blockLabel: nil), true, .blockFill, .foreground),
            (.neutral(fill: .fill, label: nil, blockFill: nil, blockLabel: .blockLabel), true, .fill, .blockLabel),
            (.neutral(fill: .fill, label: nil, blockFill: .blockFill, blockLabel: .blockLabel), true, .blockFill, .blockLabel),
            (.primary(fill: nil, label: nil), false, .link, .white),
            (.primary(fill: .fill, label: nil), true, .fill, .white),
            (.primary(fill: nil, label: .label), false, .link, .label),
            (.primary(fill: .fill, label: .label), true, .fill, .label),
            (.tinted(.danger), false, .alpha(.danger, 0.15), .danger),
            (.tinted(.success), true, .alpha(.success, 0.15), .success)
        ]
        for (palette, block, fill, label) in rows {
            let result = palette.colors(isDisabled: disabled, isLink: link, isBlockPill: block,
                                        link: .link, foreground: .foreground, clear: .clear, white: .white,
                                        withAlpha: Ink.alpha)
            let text: Ink = link ? .link : label
            #expect(result.fill == (link ? .clear : fill))
            #expect(result.label == (disabled ? .alpha(text, 0.4) : text))
        }
    }
}
