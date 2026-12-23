import EditorButtonLayout
import Foundation
import Testing

struct ButtonRowLayoutTests {
    private let layout = ButtonRowLayout(height: 32, spacing: 6, limit: 3, padding: 7, minimumPadding: 6)

    @Test(arguments: [false, true])
    func packing(rtl: Bool) {
        func pack(_ alignment: ButtonRowLayout.Alignment, _ width: CGFloat, _ widths: [CGFloat]) -> [CGRect] {
            let result = layout.pack(count: widths.count, alignment: alignment, width: width, isRTL: rtl) { _ in
                (false, 0)
            } measure: { index, maximum, _ in
                (index, min(widths[index], maximum), false)
            }
            #expect(result.attachments == (width > 0 ? Array(widths.indices) : []))
            let bottom: CGFloat = result.frames.last.map { $0.origin.y + $0.size.height } ?? 0
            #expect(result.totalHeight == bottom)
            return result.frames
        }
        #expect(pack(.justify, 0, [10]).isEmpty)
        #expect(pack(.left, 100, []).isEmpty)
        let widths: [CGFloat] = [20, 30, 50, 20]
        let justified = pack(.justify, 102, widths)
        #expect(justified.map(\.size.width) == [30, 30, 30, 102])
        #expect(justified.map(\.origin.x) == (rtl ? [72, 36, 0, 0] : [0, 36, 72, 0]))
        #expect(justified.map(\.origin.y) == [0, 0, 0, 38])
        #expect(pack(.justify, 8, widths).map(\.size.width) == [0, 0, 0, 8])
        #expect(pack(.left, 100, widths).map(\.origin.x) == (rtl ? [80, 44, 50, 24] : [0, 26, 0, 56]))
        #expect(pack(.right, 100, widths).map(\.origin.x) == (rtl ? [36, 0, 26, 0] : [44, 70, 24, 80]))
        #expect(pack(.center, 100, widths).map(\.origin.x) == (rtl ? [58, 22, 38, 12] : [22, 48, 12, 68]))
        #expect(pack(.center, 112, widths).map(\.origin.y) == [0, 0, 0, 38])
        let frames = pack(.left, 200, widths)
        #expect(frames.map(\.origin.y) == [0, 0, 0, 38])
        #expect(ButtonRowLayout.nearestIndex(to: NSMakePoint(frames[2].origin.x + 1, 25), in: frames) == 2)
        #expect(ButtonRowLayout.nearestIndex(to: NSMakePoint(frames[3].origin.x + 1, 90), in: frames) == 3)
    }

    @Test func truncationAndBadgeReserve() {
        var limits = [CGFloat]()
        let result = layout.pack(count: 3, alignment: .left, width: 80, isRTL: false) { index in
            (index == 1, index == 2 ? 55 : 28)
        } measure: { index, maximum, padding in
            limits.append(maximum)
            return (padding, min(29, maximum), true)
        }
        #expect(limits == [38, 36, 24, 0, 0])
        #expect(result.attachments == [6, 0, 6])
        #expect(result.frames.map(\.size.width) == [73, 80, 80])
    }

    @Test func emojiNeedsOneShapedGlyph() {
        for text in ["🎁", "👩‍💻", "1️⃣", "☃"] {
            #expect(isSingleButtonEmoji(text) { _ in 1 })
            #expect(!isSingleButtonEmoji(text) { _ in 2 })
            #expect(!isSingleButtonEmoji(text) { _ in nil })
        }
        for text in ["", "A", "1", "#"] {
            #expect(!isSingleButtonEmoji(text) { _ in
                Issue.record("Unexpected shaping of non-emoji text")
                return 1
            })
        }
    }
}
