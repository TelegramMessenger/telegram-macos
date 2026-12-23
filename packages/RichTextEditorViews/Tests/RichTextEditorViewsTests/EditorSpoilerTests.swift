import Foundation
import LoomUI
@testable import RichTextEditorViews
import Testing

@MainActor
struct EditorSpoilerTests {
    @Test func coverUsesFixedOpacityEvenWithTranslucentInk() throws {
        guard #available(macOS 12, *) else { return }
        let rect = CGRect(x: 0, y: 0, width: 48, height: 16)
        let effect = DefaultSpoilerEffect(frame: rect)
        effect.update(size: rect.size, color: LoomTheme.rgb(0x336699, 0.2), lineRects: [rect], wordRects: [])
        let cover = try #require(effect.surface.element(id: "spoiler-cover-0"))
        let ink = try #require(effect.surface.theme.colorOrNil(cover.style.background))
        #expect(ink.alpha == 0.9)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1))) func repeatedRevealCompletesOncePerRequestAndRemovesTheCover() async {
        let canvas = makeCanvas([para("a", "secret")])
        let rect = CGRect(x: 0, y: 0, width: 48, height: 16)
        let effect = DefaultSpoilerEffect(frame: rect)
        canvas.view.addSubview(effect.surface)
        effect.update(size: rect.size, color: LoomTheme.rgb(0x336699), lineRects: [rect], wordRects: [rect])
        var repeats = 0
        await withCheckedContinuation { done in
            effect.dissolve(explodingAt: nil) {
                #expect(effect.surface.superview == nil)
                done.resume()
            }
            effect.dissolve(explodingAt: nil) { repeats += 1 }
            #expect(repeats == 1)
        }
        #expect(repeats == 1)
    }
}
