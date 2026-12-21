import AppKit
import XCTest
import InstantPageRendering
@testable import ChatUI

final class ChatRichMentionRoutingTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testInvalidRichMentionRemainsPlainText() {
        for value: Int64 in [0, -1, Int64.min, 1 << 52, Int64.max] {
            let text = instantPageText(.textMentionName(text: .plain("Alice"), peerId: value), styleStack: InstantPageTextStyleStack())
            XCTAssertEqual(text.string, "Alice")
            let routed = text.spans.contains { $0.url != nil }
            XCTAssertFalse(routed, "Impossible user ID must not create an active profile link")
        }
    }

    func testOnlyValidMentionLinksResolveToProfiles() {
        for value: Int64 in [1, (1 << 52) - 1] {
            guard case let .mention(peerId) = ChatInputRichTextEditorLink.parse("tg://user?id=\(value)") else { return XCTFail("\(value) must open a profile") }
            XCTAssertEqual(peerId.id._internalGetInt64Value(), value)
        }
        for link in ["tg://user?id=0", "tg://user?id=-1", "tg://user?id=\(Int64(1) << 52)", "tg://user?id=x", "tg://timestamp?t=1700000000", "https://telegram.org/user?id=1"] {
            if case .mention = ChatInputRichTextEditorLink.parse(link) { XCTFail("\(link) must not open a profile") }
        }
        guard case .date(1700000000) = ChatInputRichTextEditorLink.parse("tg://timestamp?t=1700000000") else { return XCTFail("timestamp") }
        guard case .url("https://telegram.org/user?id=1") = ChatInputRichTextEditorLink.parse("https://telegram.org/user?id=1") else { return XCTFail("url") }
    }
}
