import AppKit
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class EditorAppearanceTests: XCTestCase {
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
                let success = appearance.resolvedButtonColors(color: .success, isDisabled: false)
                XCTAssertEqual(success.fill, appearance.buttonSuccess.withAlphaComponent(0.15))
                XCTAssertEqual(success.label, appearance.buttonSuccess)
            }
        }
    }
}
