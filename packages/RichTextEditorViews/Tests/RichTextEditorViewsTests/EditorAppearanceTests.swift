import AppKit
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class EditorAppearanceTests: XCTestCase {
    func test_resolvedButtonColorsCoverLinkBlockFallbackAndDisabled() {
        assertChoice(nil, false, true, false, fill: .clear, fillAlpha: 1, label: .link, labelAlpha: 1)
        assertChoice(nil, true, true, false, fill: .clear, fillAlpha: 1, label: .link, labelAlpha: 0.4)
        assertChoice(nil, false, false, false, fill: .neutralFill, fillAlpha: 1, label: .link, labelAlpha: 1)
        assertChoice(nil, false, false, false, neutralLabel: true, fill: .neutralFill, fillAlpha: 1, label: .neutralLabel, labelAlpha: 1)
        assertChoice(nil, false, false, true, fill: .neutralFill, fillAlpha: 1, label: .foreground, labelAlpha: 1)
        assertChoice(nil, false, false, true, neutralBlockFill: true, neutralBlockLabel: true,
                     fill: .neutralBlockFill, fillAlpha: 1, label: .neutralBlockLabel, labelAlpha: 1)
        assertChoice(.primary, false, false, false, fill: .link, fillAlpha: 1, label: .white, labelAlpha: 1)
        assertChoice(.primary, false, false, false, primaryFill: true, primaryLabel: true,
                     fill: .primaryFill, fillAlpha: 1, label: .primaryLabel, labelAlpha: 1)
        assertChoice(.danger, false, false, false, fill: .danger, fillAlpha: 0.15, label: .danger, labelAlpha: 1)
        assertChoice(.success, true, false, false, fill: .success, fillAlpha: 0.15, label: .success, labelAlpha: 0.4)
        assertChoice(.danger, false, true, true, neutralLabel: true, neutralBlockFill: true, neutralBlockLabel: true,
                     primaryFill: true, primaryLabel: true, fill: .clear, fillAlpha: 1, label: .link, labelAlpha: 1)
    }

    func test_defaultAppearanceKeepsDayAndNightButtonColors() throws {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            try XCTUnwrap(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                let appearance = EditorAppearance.default
                let neutral = appearance.resolvedButtonColors(color: nil, isDisabled: false)
                XCTAssertEqual(neutral.fill, appearance.buttonNeutralFill)
                XCTAssertEqual(neutral.label, appearance.linkColor)
                let block = appearance.resolvedButtonColors(color: nil, isDisabled: false, isBlockPill: true)
                XCTAssertEqual(block.fill, appearance.buttonNeutralFill)
                XCTAssertEqual(block.label, appearance.defaultForeground)
                let danger = appearance.resolvedButtonColors(color: .danger, isDisabled: true)
                XCTAssertEqual(danger.fill, appearance.buttonDanger.withAlphaComponent(0.15))
                XCTAssertEqual(danger.label, appearance.buttonDanger.withAlphaComponent(0.4))
            }
        }
    }

    private func assertChoice(_ color: ButtonColor?, _ isDisabled: Bool, _ isLink: Bool, _ isBlockPill: Bool,
                              neutralLabel: Bool = false, neutralBlockFill: Bool = false, neutralBlockLabel: Bool = false,
                              primaryFill: Bool = false, primaryLabel: Bool = false,
                              fill: EditorButtonColorRole, fillAlpha: Double, label: EditorButtonColorRole, labelAlpha: Double) {
        let resolved = resolvedEditorButtonColors(color: color, isDisabled: isDisabled, isLink: isLink, isBlockPill: isBlockPill,
                                                  neutralLabel: neutralLabel, neutralBlockFill: neutralBlockFill,
                                                  neutralBlockLabel: neutralBlockLabel, primaryFill: primaryFill, primaryLabel: primaryLabel)
        XCTAssertEqual(resolved.fill.role, fill)
        XCTAssertEqual(resolved.fill.alpha, fillAlpha)
        XCTAssertEqual(resolved.label.role, label)
        XCTAssertEqual(resolved.label.alpha, labelAlpha)
    }
}
