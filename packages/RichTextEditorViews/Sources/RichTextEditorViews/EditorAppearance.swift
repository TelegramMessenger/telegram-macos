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

    func resolvedButtonColors(color: ButtonColor?, isDisabled: Bool, isLink: Bool = false,
                              isBlockPill: Bool = false) -> (fill: NSColor, label: NSColor) {
        let choice = resolvedEditorButtonColors(color: color, isDisabled: isDisabled, isLink: isLink, isBlockPill: isBlockPill,
                                                neutralLabel: buttonNeutralLabel != nil, neutralBlockFill: buttonNeutralBlockFill != nil,
                                                neutralBlockLabel: buttonNeutralBlockLabel != nil, primaryFill: buttonPrimaryFill != nil,
                                                primaryLabel: buttonPrimaryLabel != nil)
        return (paint(choice.fill), paint(choice.label))
    }

    private func paint(_ choice: EditorButtonColorChoice) -> NSColor {
        let color: NSColor
        switch choice.role {
        case .clear: color = .clear
        case .white: color = .white
        case .link: color = linkColor
        case .foreground: color = defaultForeground
        case .neutralFill: color = buttonNeutralFill
        case .neutralLabel: color = buttonNeutralLabel ?? linkColor
        case .neutralBlockFill: color = buttonNeutralBlockFill ?? buttonNeutralFill
        case .neutralBlockLabel: color = buttonNeutralBlockLabel ?? defaultForeground
        case .primaryFill: color = buttonPrimaryFill ?? linkColor
        case .primaryLabel: color = buttonPrimaryLabel ?? .white
        case .danger: color = buttonDanger
        case .success: color = buttonSuccess
        }
        return choice.alpha == 1 ? color : color.withAlphaComponent(choice.alpha)
    }

    public static let `default` = EditorAppearance()
}

enum EditorButtonColorRole: Equatable {
    case clear, white, link, foreground, neutralFill, neutralLabel, neutralBlockFill, neutralBlockLabel, primaryFill, primaryLabel, danger, success
}

struct EditorButtonColorChoice: Equatable {
    var role: EditorButtonColorRole
    var alpha: Double
}

func resolvedEditorButtonColors(color: ButtonColor?, isDisabled: Bool, isLink: Bool = false, isBlockPill: Bool = false,
                                neutralLabel: Bool = false, neutralBlockFill: Bool = false, neutralBlockLabel: Bool = false,
                                primaryFill: Bool = false, primaryLabel: Bool = false)
    -> (fill: EditorButtonColorChoice, label: EditorButtonColorChoice) {
    let fill: EditorButtonColorChoice
    let label: EditorButtonColorChoice
    if isLink {
        fill = EditorButtonColorChoice(role: .clear, alpha: 1)
        label = EditorButtonColorChoice(role: .link, alpha: 1)
    } else {
        switch color {
        case .none:
            fill = EditorButtonColorChoice(role: isBlockPill && neutralBlockFill ? .neutralBlockFill : .neutralFill, alpha: 1)
            label = EditorButtonColorChoice(role: isBlockPill ? (neutralBlockLabel ? .neutralBlockLabel : .foreground)
                                                              : (neutralLabel ? .neutralLabel : .link), alpha: 1)
        case .primary:
            fill = EditorButtonColorChoice(role: primaryFill ? .primaryFill : .link, alpha: 1)
            label = EditorButtonColorChoice(role: primaryLabel ? .primaryLabel : .white, alpha: 1)
        case .danger:
            fill = EditorButtonColorChoice(role: .danger, alpha: 0.15)
            label = EditorButtonColorChoice(role: .danger, alpha: 1)
        case .success:
            fill = EditorButtonColorChoice(role: .success, alpha: 0.15)
            label = EditorButtonColorChoice(role: .success, alpha: 1)
        }
    }
    return (fill, isDisabled ? EditorButtonColorChoice(role: label.role, alpha: 0.4) : label)
}
