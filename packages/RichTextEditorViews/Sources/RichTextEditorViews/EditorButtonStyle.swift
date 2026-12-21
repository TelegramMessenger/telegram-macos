import RichTextEditorCore

@available(macOS 12, *)
enum EditorButtonColorRole: Equatable, Sendable {
    case clear
    case white
    case link
    case defaultForeground
    case buttonNeutralFill
    case buttonNeutralLabel
    case buttonNeutralBlockFill
    case buttonNeutralBlockLabel
    case buttonPrimaryFill
    case buttonPrimaryLabel
    case buttonDanger
    case buttonSuccess
}

@available(macOS 12, *)
struct EditorButtonColorValue: Equatable, Sendable {
    let role: EditorButtonColorRole
    let alpha: Double?

    init(_ role: EditorButtonColorRole, alpha: Double? = nil) {
        self.role = role
        self.alpha = alpha
    }
}

@available(macOS 12, *)
struct EditorButtonStyle: Equatable, Sendable {
    let fill: EditorButtonColorValue
    let label: EditorButtonColorValue
}

@available(macOS 12, *)
struct EditorButtonPaletteOverrides: OptionSet, Equatable, Sendable {
    let rawValue: UInt8

    static let neutralLabel = EditorButtonPaletteOverrides(rawValue: 1 << 0)
    static let neutralBlockFill = EditorButtonPaletteOverrides(rawValue: 1 << 1)
    static let neutralBlockLabel = EditorButtonPaletteOverrides(rawValue: 1 << 2)
    static let primaryFill = EditorButtonPaletteOverrides(rawValue: 1 << 3)
    static let primaryLabel = EditorButtonPaletteOverrides(rawValue: 1 << 4)
    static let all: EditorButtonPaletteOverrides = [
        .neutralLabel, .neutralBlockFill, .neutralBlockLabel, .primaryFill, .primaryLabel,
    ]
}

@available(macOS 12, *)
enum EditorButtonStyleResolver {
    static func resolve(
        color: ButtonColor?,
        isDisabled: Bool,
        isLink: Bool = false,
        isBlockPill: Bool = false,
        overrides: EditorButtonPaletteOverrides = []
    ) -> EditorButtonStyle {
        let fill: EditorButtonColorValue
        let baseLabel: EditorButtonColorRole
        if isLink {
            fill = EditorButtonColorValue(.clear)
            baseLabel = .link
        } else {
            switch color {
            case .none:
                if isBlockPill {
                    fill = EditorButtonColorValue(overrides.contains(.neutralBlockFill) ? .buttonNeutralBlockFill : .buttonNeutralFill)
                    baseLabel = overrides.contains(.neutralBlockLabel) ? .buttonNeutralBlockLabel : .defaultForeground
                } else {
                    fill = EditorButtonColorValue(.buttonNeutralFill)
                    baseLabel = overrides.contains(.neutralLabel) ? .buttonNeutralLabel : .link
                }
            case .primary:
                fill = EditorButtonColorValue(overrides.contains(.primaryFill) ? .buttonPrimaryFill : .link)
                baseLabel = overrides.contains(.primaryLabel) ? .buttonPrimaryLabel : .white
            case .danger:
                fill = EditorButtonColorValue(.buttonDanger, alpha: 0.15)
                baseLabel = .buttonDanger
            case .success:
                fill = EditorButtonColorValue(.buttonSuccess, alpha: 0.15)
                baseLabel = .buttonSuccess
            }
        }
        let label = EditorButtonColorValue(baseLabel, alpha: isDisabled ? 0.4 : nil)
        return EditorButtonStyle(fill: fill, label: label)
    }
}
