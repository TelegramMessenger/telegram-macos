import AppKit
import XCTest
import RichTextEditorCore
@testable import RichTextEditorViews

@available(macOS 12, *)
final class EditorButtonStyleTests: XCTestCase {
    private struct StyleCase {
        let name: String
        let color: ButtonColor?
        let isDisabled: Bool
        let isLink: Bool
        let isBlockPill: Bool
        let overrides: EditorButtonPaletteOverrides
        let expectedFill: EditorButtonColorValue
        let expectedLabel: EditorButtonColorValue
    }

    private struct ColorRGBA: Equatable {
        let r: Int
        let g: Int
        let b: Int
        let a: Int
    }

    private func rgba(_ color: NSColor) -> ColorRGBA {
        let resolved = color.usingColorSpace(.sRGB) ?? color
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        return ColorRGBA(
            r: Int((r * 1000).rounded()),
            g: Int((g * 1000).rounded()),
            b: Int((b * 1000).rounded()),
            a: Int((a * 1000).rounded())
        )
    }

    private func makeCustomAppearance(isDark: Bool) -> EditorAppearance {
        let accent = isDark
            ? NSColor(srgbRed: 0.35, green: 0.65, blue: 1.0, alpha: 1.0)
            : NSColor(srgbRed: 0.0, green: 0.48, blue: 1.0, alpha: 1.0)
        let text = isDark
            ? NSColor(srgbRed: 0.95, green: 0.95, blue: 0.95, alpha: 1.0)
            : NSColor(srgbRed: 0.05, green: 0.05, blue: 0.05, alpha: 1.0)
        return EditorAppearance(
            linkColor: accent,
            defaultForeground: text,
            isDark: isDark,
            buttonNeutralFill: accent.withAlphaComponent(0.1),
            buttonNeutralLabel: accent,
            buttonNeutralBlockFill: isDark ? accent.withAlphaComponent(0.1) : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.05),
            buttonNeutralBlockLabel: text,
            buttonPrimaryFill: accent,
            buttonPrimaryLabel: .white,
            buttonDanger: NSColor(srgbRed: 0.9, green: 0.2, blue: 0.2, alpha: 1.0),
            buttonSuccess: isDark
                ? NSColor(srgbRed: 0.19, green: 0.81, blue: 0.19, alpha: 1.0)
                : NSColor(srgbRed: 0.15, green: 0.59, blue: 0.17, alpha: 1.0)
        )
    }

    func testPortableStyleSelectionTable() {
        let cases: [StyleCase] = [
            .init(name: "neutral inline fallback enabled", color: nil, isDisabled: false, isLink: false, isBlockPill: false, overrides: [],
                  expectedFill: .init(.buttonNeutralFill), expectedLabel: .init(.link)),
            .init(name: "neutral inline fallback disabled", color: nil, isDisabled: true, isLink: false, isBlockPill: false, overrides: [],
                  expectedFill: .init(.buttonNeutralFill), expectedLabel: .init(.link, alpha: 0.4)),
            .init(name: "neutral inline override enabled", color: nil, isDisabled: false, isLink: false, isBlockPill: false, overrides: .all,
                  expectedFill: .init(.buttonNeutralFill), expectedLabel: .init(.buttonNeutralLabel)),
            .init(name: "neutral inline override disabled", color: nil, isDisabled: true, isLink: false, isBlockPill: false, overrides: .all,
                  expectedFill: .init(.buttonNeutralFill), expectedLabel: .init(.buttonNeutralLabel, alpha: 0.4)),

            .init(name: "neutral block fallback enabled", color: nil, isDisabled: false, isLink: false, isBlockPill: true, overrides: [],
                  expectedFill: .init(.buttonNeutralFill), expectedLabel: .init(.defaultForeground)),
            .init(name: "neutral block fallback disabled", color: nil, isDisabled: true, isLink: false, isBlockPill: true, overrides: [],
                  expectedFill: .init(.buttonNeutralFill), expectedLabel: .init(.defaultForeground, alpha: 0.4)),
            .init(name: "neutral block override enabled", color: nil, isDisabled: false, isLink: false, isBlockPill: true, overrides: .all,
                  expectedFill: .init(.buttonNeutralBlockFill), expectedLabel: .init(.buttonNeutralBlockLabel)),
            .init(name: "neutral block partial fill override", color: nil, isDisabled: false, isLink: false, isBlockPill: true, overrides: [.neutralBlockFill],
                  expectedFill: .init(.buttonNeutralBlockFill), expectedLabel: .init(.defaultForeground)),
            .init(name: "neutral block partial label override", color: nil, isDisabled: false, isLink: false, isBlockPill: true, overrides: [.neutralBlockLabel],
                  expectedFill: .init(.buttonNeutralFill), expectedLabel: .init(.buttonNeutralBlockLabel)),

            .init(name: "primary fallback enabled", color: .primary, isDisabled: false, isLink: false, isBlockPill: false, overrides: [],
                  expectedFill: .init(.link), expectedLabel: .init(.white)),
            .init(name: "primary fallback disabled", color: .primary, isDisabled: true, isLink: false, isBlockPill: true, overrides: [],
                  expectedFill: .init(.link), expectedLabel: .init(.white, alpha: 0.4)),
            .init(name: "primary override enabled", color: .primary, isDisabled: false, isLink: false, isBlockPill: false, overrides: .all,
                  expectedFill: .init(.buttonPrimaryFill), expectedLabel: .init(.buttonPrimaryLabel)),
            .init(name: "primary partial fill override", color: .primary, isDisabled: false, isLink: false, isBlockPill: true, overrides: [.primaryFill],
                  expectedFill: .init(.buttonPrimaryFill), expectedLabel: .init(.white)),
            .init(name: "primary partial label override", color: .primary, isDisabled: false, isLink: false, isBlockPill: true, overrides: [.primaryLabel],
                  expectedFill: .init(.link), expectedLabel: .init(.buttonPrimaryLabel)),

            .init(name: "danger inline enabled", color: .danger, isDisabled: false, isLink: false, isBlockPill: false, overrides: [],
                  expectedFill: .init(.buttonDanger, alpha: 0.15), expectedLabel: .init(.buttonDanger)),
            .init(name: "danger block disabled", color: .danger, isDisabled: true, isLink: false, isBlockPill: true, overrides: .all,
                  expectedFill: .init(.buttonDanger, alpha: 0.15), expectedLabel: .init(.buttonDanger, alpha: 0.4)),

            .init(name: "success inline enabled", color: .success, isDisabled: false, isLink: false, isBlockPill: false, overrides: [],
                  expectedFill: .init(.buttonSuccess, alpha: 0.15), expectedLabel: .init(.buttonSuccess)),
            .init(name: "success block disabled", color: .success, isDisabled: true, isLink: false, isBlockPill: true, overrides: .all,
                  expectedFill: .init(.buttonSuccess, alpha: 0.15), expectedLabel: .init(.buttonSuccess, alpha: 0.4)),

            .init(name: "link neutral enabled", color: nil, isDisabled: false, isLink: true, isBlockPill: false, overrides: .all,
                  expectedFill: .init(.clear), expectedLabel: .init(.link)),
            .init(name: "link primary block disabled", color: .primary, isDisabled: true, isLink: true, isBlockPill: true, overrides: .all,
                  expectedFill: .init(.clear), expectedLabel: .init(.link, alpha: 0.4)),
            .init(name: "link danger enabled", color: .danger, isDisabled: false, isLink: true, isBlockPill: false, overrides: [],
                  expectedFill: .init(.clear), expectedLabel: .init(.link)),
            .init(name: "link success disabled", color: .success, isDisabled: true, isLink: true, isBlockPill: true, overrides: [],
                  expectedFill: .init(.clear), expectedLabel: .init(.link, alpha: 0.4)),
        ]

        for entry in cases {
            let actual = EditorButtonStyleResolver.resolve(
                color: entry.color,
                isDisabled: entry.isDisabled,
                isLink: entry.isLink,
                isBlockPill: entry.isBlockPill,
                overrides: entry.overrides
            )
            XCTAssertEqual(actual.fill, entry.expectedFill, entry.name)
            XCTAssertEqual(actual.label, entry.expectedLabel, entry.name)
        }
    }

    func testDefaultAppearanceDayAndNightModes() throws {
        let modes: [(isDark: Bool, appearanceName: NSAppearance.Name)] = [
            (false, .aqua),
            (true, .darkAqua),
        ]

        for mode in modes {
            let appearance = mode.isDark ? EditorAppearance(isDark: true) : .default
            XCTAssertEqual(appearance.buttonPaletteOverrides, [])
            let nsAppearance = try XCTUnwrap(NSAppearance(named: mode.appearanceName))

            nsAppearance.performAsCurrentDrawingAppearance {
                let neutralInline = appearance.resolvedButtonColors(color: nil, isDisabled: false)
                XCTAssertEqual(rgba(neutralInline.fill), rgba(appearance.buttonNeutralFill))
                XCTAssertEqual(rgba(neutralInline.label), rgba(appearance.linkColor))

                let neutralBlock = appearance.resolvedButtonColors(color: nil, isDisabled: false, isBlockPill: true)
                XCTAssertEqual(rgba(neutralBlock.fill), rgba(appearance.buttonNeutralFill))
                XCTAssertEqual(rgba(neutralBlock.label), rgba(appearance.defaultForeground))

                let primary = appearance.resolvedButtonColors(color: .primary, isDisabled: false)
                XCTAssertEqual(rgba(primary.fill), rgba(appearance.linkColor))
                XCTAssertEqual(rgba(primary.label), rgba(NSColor.white))

                let danger = appearance.resolvedButtonColors(color: .danger, isDisabled: false)
                XCTAssertEqual(rgba(danger.fill), rgba(appearance.buttonDanger.withAlphaComponent(0.15)))
                XCTAssertEqual(rgba(danger.label), rgba(appearance.buttonDanger))

                let success = appearance.resolvedButtonColors(color: .success, isDisabled: true, isBlockPill: true)
                XCTAssertEqual(rgba(success.fill), rgba(appearance.buttonSuccess.withAlphaComponent(0.15)))
                XCTAssertEqual(rgba(success.label), rgba(appearance.buttonSuccess.withAlphaComponent(0.4)))

                let link = appearance.resolvedButtonColors(color: .danger, isDisabled: true, isLink: true, isBlockPill: true)
                XCTAssertEqual(rgba(link.fill), rgba(NSColor.clear))
                XCTAssertEqual(rgba(link.label), rgba(appearance.linkColor.withAlphaComponent(0.4)))
            }
        }
    }

    func testCustomOverridesInDayAndNightModes() {
        for isDark in [false, true] {
            let appearance = makeCustomAppearance(isDark: isDark)
            XCTAssertEqual(appearance.buttonPaletteOverrides, .all)

            let neutralInline = appearance.resolvedButtonColors(color: nil, isDisabled: false)
            XCTAssertEqual(rgba(neutralInline.fill), rgba(appearance.buttonNeutralFill))
            XCTAssertEqual(rgba(neutralInline.label), rgba(appearance.buttonNeutralLabel!))

            let neutralBlock = appearance.resolvedButtonColors(color: nil, isDisabled: false, isBlockPill: true)
            XCTAssertEqual(rgba(neutralBlock.fill), rgba(appearance.buttonNeutralBlockFill!))
            XCTAssertEqual(rgba(neutralBlock.label), rgba(appearance.buttonNeutralBlockLabel!))

            let primaryDisabled = appearance.resolvedButtonColors(color: .primary, isDisabled: true)
            XCTAssertEqual(rgba(primaryDisabled.fill), rgba(appearance.buttonPrimaryFill!))
            XCTAssertEqual(rgba(primaryDisabled.label), rgba(appearance.buttonPrimaryLabel!.withAlphaComponent(0.4)))
        }
    }
}
