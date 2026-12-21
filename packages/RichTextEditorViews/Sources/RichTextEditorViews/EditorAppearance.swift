import AppKit
import RichTextEditorCore

@available(macOS 12, *)
public struct EditorAppearance: Equatable {
    public var caretColor: NSColor
    public var selectionFocused: NSColor
    public var selectionUnfocused: NSColor
    public var background: NSColor
    public var linkColor: NSColor
    public var inlineCodeBackground: NSColor
    public var defaultForeground: NSColor
    public var secondaryForeground: NSColor
    public var spoilerCoverColor: NSColor
    public var codeAccent: NSColor?
    public var codeLanguageText: NSColor?
    public var codeLanguagePlaceholder: NSColor?
    public var isDark: Bool
    public var buttonNeutralFill: NSColor
    public var buttonNeutralLabel: NSColor?
    public var buttonNeutralBlockFill: NSColor?
    public var buttonNeutralBlockLabel: NSColor?
    public var buttonPrimaryFill: NSColor?
    public var buttonPrimaryLabel: NSColor?
    public var buttonDanger: NSColor
    public var buttonSuccess: NSColor

    public init(
        caretColor: NSColor = .labelColor,
        selectionFocused: NSColor = .selectedTextBackgroundColor,
        selectionUnfocused: NSColor = .unemphasizedSelectedTextBackgroundColor,
        background: NSColor = .textBackgroundColor,
        linkColor: NSColor = .linkColor,
        inlineCodeBackground: NSColor = NSColor.systemGray.withAlphaComponent(0.15),
        defaultForeground: NSColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
        secondaryForeground: NSColor = .secondaryLabelColor,
        spoilerCoverColor: NSColor = .secondaryLabelColor,
        codeAccent: NSColor? = nil,
        codeLanguageText: NSColor? = nil,
        codeLanguagePlaceholder: NSColor? = nil,
        isDark: Bool = false,
        buttonNeutralFill: NSColor = NSColor(white: 0.5, alpha: 0.12),
        buttonNeutralLabel: NSColor? = nil,
        buttonNeutralBlockFill: NSColor? = nil,
        buttonNeutralBlockLabel: NSColor? = nil,
        buttonPrimaryFill: NSColor? = nil,
        buttonPrimaryLabel: NSColor? = nil,
        buttonDanger: NSColor = .systemRed,
        buttonSuccess: NSColor = .systemGreen
    ) {
        self.caretColor = caretColor
        self.selectionFocused = selectionFocused
        self.selectionUnfocused = selectionUnfocused
        self.background = background
        self.linkColor = linkColor
        self.inlineCodeBackground = inlineCodeBackground
        self.defaultForeground = defaultForeground
        self.secondaryForeground = secondaryForeground
        self.spoilerCoverColor = spoilerCoverColor
        self.codeAccent = codeAccent
        self.codeLanguageText = codeLanguageText
        self.codeLanguagePlaceholder = codeLanguagePlaceholder
        self.isDark = isDark
        self.buttonNeutralFill = buttonNeutralFill
        self.buttonNeutralLabel = buttonNeutralLabel
        self.buttonNeutralBlockFill = buttonNeutralBlockFill
        self.buttonNeutralBlockLabel = buttonNeutralBlockLabel
        self.buttonPrimaryFill = buttonPrimaryFill
        self.buttonPrimaryLabel = buttonPrimaryLabel
        self.buttonDanger = buttonDanger
        self.buttonSuccess = buttonSuccess
    }

    var buttonPaletteOverrides: EditorButtonPaletteOverrides {
        var overrides: EditorButtonPaletteOverrides = []
        if buttonNeutralLabel != nil { overrides.insert(.neutralLabel) }
        if buttonNeutralBlockFill != nil { overrides.insert(.neutralBlockFill) }
        if buttonNeutralBlockLabel != nil { overrides.insert(.neutralBlockLabel) }
        if buttonPrimaryFill != nil { overrides.insert(.primaryFill) }
        if buttonPrimaryLabel != nil { overrides.insert(.primaryLabel) }
        return overrides
    }

    func resolvedButtonStyle(color: ButtonColor?, isDisabled: Bool, isLink: Bool = false,
                             isBlockPill: Bool = false) -> EditorButtonStyle {
        EditorButtonStyleResolver.resolve(
            color: color,
            isDisabled: isDisabled,
            isLink: isLink,
            isBlockPill: isBlockPill,
            overrides: buttonPaletteOverrides
        )
    }

    func resolvedButtonColors(color: ButtonColor?, isDisabled: Bool, isLink: Bool = false,
                              isBlockPill: Bool = false) -> (fill: NSColor, label: NSColor) {
        let style = resolvedButtonStyle(color: color, isDisabled: isDisabled, isLink: isLink, isBlockPill: isBlockPill)
        return (resolveColor(style.fill), resolveColor(style.label))
    }

    private func resolveColor(_ value: EditorButtonColorValue) -> NSColor {
        let base: NSColor
        switch value.role {
        case .clear: base = .clear
        case .white: base = .white
        case .link: base = linkColor
        case .defaultForeground: base = defaultForeground
        case .buttonNeutralFill: base = buttonNeutralFill
        case .buttonNeutralLabel: base = buttonNeutralLabel ?? linkColor
        case .buttonNeutralBlockFill: base = buttonNeutralBlockFill ?? buttonNeutralFill
        case .buttonNeutralBlockLabel: base = buttonNeutralBlockLabel ?? defaultForeground
        case .buttonPrimaryFill: base = buttonPrimaryFill ?? linkColor
        case .buttonPrimaryLabel: base = buttonPrimaryLabel ?? .white
        case .buttonDanger: base = buttonDanger
        case .buttonSuccess: base = buttonSuccess
        }
        if let alpha = value.alpha {
            return base.withAlphaComponent(alpha)
        }
        return base
    }

    public static let `default` = EditorAppearance()
}
