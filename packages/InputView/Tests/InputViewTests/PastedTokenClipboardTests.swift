import Foundation
import XCTest
@testable import InputView
@testable import ChatInputText

final class PastedTokenClipboardTests: XCTestCase {
    func testOrdinaryCopyOffersProtectionAndUsesNativeFallbackOnlyOnDecline() {
        let token = NSRange(location: 10, length: 6)
        for selection in [NSRange(location: 8, length: 2), NSRange(location: 12, length: 0), NSRange(location: 16, length: 1)] {
            for reply: Bool? in [nil, false, true] {
                var calls: [String] = []
                InputTextTokenRanges.copy(selection, tokens: [token], hasDelegate: reply != nil, offerAttributed: {
                    calls.append("offer")
                    return reply == true
                }, offerExpanded: {
                    XCTFail("A disjoint or empty selection cannot expand a pasted token")
                    return (NSAttributedString(string: ""), false)
                }, publishPlain: { _ in
                    XCTFail("Ordinary copy must use the native fallback")
                }, native: {
                    calls.append("native")
                })
                let expected = reply == nil ? ["native"] : (reply == true ? ["offer"] : ["offer", "native"])
                XCTAssertEqual(calls, expected)
            }
        }
    }

    func testExpandedCopyPreservesExactSelectionAndUnboundedPlainFallback() throws {
        let payload = String(repeating: "😀", count: 200_001)
        let tokens = try InputTextTokens(pattern: NSRegularExpression(pattern: "<token>"), title: { _ in "Synthetic token" },
                                         accessibilityLabel: { _ in nil }, expanded: { _ in payload })
        let draft = NSAttributedString(string: "🧑<token> end")
        let ranges = tokens.ranges(in: draft.string)
        let partial = NSRange(location: 1 + "🧑".utf16.count, length: 4)
        let whole = try XCTUnwrap(ranges.first)

        for (selection, plainText) in [(partial, "toke"), (whole, payload)] {
            for accepted in [false, true] {
                var calls: [String] = []
                InputTextTokenRanges.copy(selection, tokens: ranges, hasDelegate: accepted, offerAttributed: {
                    XCTFail("A token selection must use the expanded-copy path")
                    return false
                }, offerExpanded: {
                    let copied = tokens.expandedText(draft.attributedSubstring(from: selection))
                    XCTAssertTrue(copied.string == plainText)
                    calls.append("offer expanded")
                    return (copied, accepted)
                }, publishPlain: { published in
                    XCTAssertTrue(published == plainText)
                    calls.append("publish")
                }, native: {
                    XCTFail("Expanded copy must never use the native fallback")
                })
                XCTAssertEqual(calls, accepted ? ["offer expanded"] : ["offer expanded", "publish"])
            }
        }
    }

    func testTokenCutCopiesAndPublishesBeforeDeletionWithReentrantCopy() {
        let token = NSRange(location: 4, length: 5)
        var calls: [String] = []
        InputTextTokenRanges.cut(token, tokens: [token], copy: {
            calls.append("copy")
            InputTextTokenRanges.copy(token, tokens: [token], hasDelegate: true, offerAttributed: {
                XCTFail("The selected token must use expanded copy")
                return false
            }, offerExpanded: {
                calls.append("offer expanded")
                InputTextTokenRanges.copy(NSRange(location: 0, length: 1), tokens: [token], hasDelegate: true, offerAttributed: {
                    calls.append("nested offer")
                    return true
                }, offerExpanded: {
                    XCTFail("The nested selection contains no token")
                    return (NSAttributedString(string: ""), false)
                }, publishPlain: { _ in
                    XCTFail("The accepted nested copy must not publish plain text")
                }, native: {
                    XCTFail("The accepted nested copy must not use AppKit")
                })
                return (NSAttributedString(string: "synthetic expanded token"), false)
            }, publishPlain: { _ in
                calls.append("publish")
            }, native: {
                XCTFail("A token copy must never use AppKit")
            })
        }, delete: {
            calls.append("delete")
        }, native: {
            XCTFail("A token cut must copy before deletion")
        })
        XCTAssertEqual(calls, ["copy", "offer expanded", "nested offer", "publish", "delete"])
    }

    func testOrdinaryCutStaysNative() {
        var nativeCalls = 0
        InputTextTokenRanges.cut(NSRange(location: 9, length: 1), tokens: [NSRange(location: 4, length: 5)], copy: {
            XCTFail("An adjacent token must not change cut routing")
        }, delete: {
            XCTFail("Native cut owns deletion")
        }, native: { nativeCalls += 1 })
        XCTAssertEqual(nativeCalls, 1)
    }
}
