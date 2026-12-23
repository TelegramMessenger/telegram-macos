import Colors; import Foundation; import LoomCore; import LoomUI; import PlatformServices
import EditorButtonColors
import RichTextEditorCore

@available(macOS 12, *)
public struct EditorAppearance: Equatable {
    public var caretColor: PlatformColor = .system(.label)
    public var selectionFocused: PlatformColor = .system(.selection)
    public var selectionUnfocused: PlatformColor = .system(.inactiveSelection)
    public var background: PlatformColor = .system(.textBackground)
    public var linkColor: PlatformColor = .system(.link)
    public var inlineCodeBackground: PlatformColor = PlatformColor.system(.gray).withAlphaComponent(0.15)
    public var defaultForeground: PlatformColor = .black
    public var secondaryForeground: PlatformColor = .system(.secondaryLabel)
    public var spoilerCoverColor: PlatformColor = .system(.secondaryLabel)
    public var codeAccent: PlatformColor?
    public var codeLanguageText: PlatformColor?
    public var codeLanguagePlaceholder: PlatformColor?
    public var isDark: Bool = false
    public var buttonNeutralFill: PlatformColor = PlatformColor(white: 0.5, alpha: 0.12)
    public var buttonNeutralLabel: PlatformColor?
    public var buttonNeutralBlockFill: PlatformColor?
    public var buttonNeutralBlockLabel: PlatformColor?
    public var buttonPrimaryFill: PlatformColor?
    public var buttonPrimaryLabel: PlatformColor?
    public var buttonDanger: PlatformColor = .system(.red)
    public var buttonSuccess: PlatformColor = .system(.green)

    public init(_ configure: (inout Self) -> Void = { _ in }) { configure(&self) }

    func unlinkedForeground(for ref: TextNodeRef) -> PlatformColor {
        if case .caption = ref { return secondaryForeground }
        return defaultForeground
    }

    func resolvedButtonColors(color: ButtonColor?, isDisabled: Bool, isLink: Bool = false,
                              isBlockPill: Bool = false) -> (fill: PlatformColor, label: PlatformColor) {
        let palette: EditorButtonPalette<PlatformColor>
        switch color {
        case .none:
            palette = .neutral(fill: buttonNeutralFill, label: buttonNeutralLabel,
                               blockFill: buttonNeutralBlockFill, blockLabel: buttonNeutralBlockLabel)
        case .primary:
            palette = .primary(fill: buttonPrimaryFill, label: buttonPrimaryLabel)
        case .danger:
            palette = .tinted(buttonDanger)
        case .success:
            palette = .tinted(buttonSuccess)
        }
        return palette.colors(isDisabled: isDisabled, isLink: isLink, isBlockPill: isBlockPill,
                              link: linkColor, foreground: defaultForeground, clear: .clear, white: .white) {
            $0.withAlphaComponent($1)
        }
    }

    public static var `default`: EditorAppearance { EditorAppearance() }
}
