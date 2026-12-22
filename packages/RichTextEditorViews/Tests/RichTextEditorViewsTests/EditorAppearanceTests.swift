import AppKit
import XCTest
@testable import RichTextEditorViews

@available(macOS 12, *)
final class EditorAppearanceTests: XCTestCase {
    func test_dayAndNightButtonColors() throws {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            try XCTUnwrap(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                func check(_ actual: (fill: NSColor, label: NSColor), _ fill: NSColor, _ label: NSColor, line: UInt = #line) {
                    XCTAssertEqual(actual.fill, fill, name.rawValue, line: line)
                    XCTAssertEqual(actual.label, label, name.rawValue, line: line)
                }
                let base = EditorAppearance.default
                check(base.resolvedButtonColors(color: nil, isDisabled: false), base.buttonNeutralFill, base.linkColor)
                check(base.resolvedButtonColors(color: nil, isDisabled: false, isBlockPill: true), base.buttonNeutralFill, base.defaultForeground)
                check(base.resolvedButtonColors(color: .danger, isDisabled: true), base.buttonDanger.withAlphaComponent(0.15), base.buttonDanger.withAlphaComponent(0.4))
                check(base.resolvedButtonColors(color: .success, isDisabled: false), base.buttonSuccess.withAlphaComponent(0.15), base.buttonSuccess)
                check(base.resolvedButtonColors(color: .primary, isDisabled: false), base.linkColor, .white)
                check(EditorAppearance(buttonPrimaryFill: .red).resolvedButtonColors(color: .primary, isDisabled: false), .red, .white)
                check(EditorAppearance(buttonPrimaryLabel: .green).resolvedButtonColors(color: .primary, isDisabled: false), base.linkColor, .green)
                let custom = EditorAppearance(linkColor: .purple, buttonPrimaryFill: .red, buttonPrimaryLabel: .green)
                check(custom.resolvedButtonColors(color: .primary, isDisabled: true, isLink: true), .clear, NSColor.purple.withAlphaComponent(0.4))
            }
        }
    }
}
