import Foundation
import LoomUI
@testable import RichTextEditorViews
import Testing
import XCTest

@MainActor
struct EditorSpoilerTests {
    @Test func coverUsesFixedOpacityEvenWithTranslucentInk() throws {
        guard #available(macOS 12, *) else { return }
        let rect = CGRect(x: 0, y: 0, width: 48, height: 16)
        let effect = DefaultSpoilerEffect(frame: rect)
        effect.update(size: rect.size, color: LoomTheme.rgb(0x336699, 0.2), lineRects: [rect], wordRects: [])
        let cover = try #require(effect.surface.visualStyle(ofElement: "spoiler-cover-0"))
        let ink = try #require(effect.surface.theme.colorOrNil(cover.background))
        #expect(ink.alpha == 0.9)
    }
}

@available(macOS 12, *)
final class SpoilerRevealTests: AppKitTestCase {
    func testRepeatedRevealFadesOnceAndRemovesTheCover() {
        let canvas = makeCanvas([para("a", "secret")])
        let rect = CGRect(x: 0, y: 0, width: 48, height: 16)
        let effect = DefaultSpoilerEffect(frame: rect)
        canvas.view.addSubview(effect.surface)
        effect.update(size: rect.size, color: LoomTheme.rgb(0x336699), lineRects: [rect], wordRects: [rect])
        effect.dissolve()
        effect.dissolve()
        XCTAssertTrue(effect.surface.superview === canvas.view)
        XCTAssertTrue(effect.surface.runtime.value(of: "revealed")?.isTruthy == true)
        let deadline = Date().addingTimeInterval(30)
        while effect.surface.superview != nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertNil(effect.surface.superview)
    }
}
