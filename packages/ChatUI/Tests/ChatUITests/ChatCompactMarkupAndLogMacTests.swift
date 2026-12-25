import AppKit
import HostedRows
import LoomUI
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testProtectedFallbackSelectsSpeaksAndNeverCopies() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, _ in
            let size = CGSize(width: 460, height: 0)
            let fallback = try mountedFallback(size, peer: peer, context: context), item = fallback.item, preview = fallback.preview, caption = fallback.caption, range = fallback.range
            defer { fallback.window.close() }
            let view = preview.view, frame = view.frame
            let interactions = item.textLayout.label.interactions
            let prev = (interactions.processURL, interactions.copy, interactions.copyValue)
            defer { interactions.processURL = prev.0; interactions.copy = prev.1; interactions.copyValue = prev.2 }
            var opened = 0
            interactions.processURL = { _ in opened += 1 }
            let group = try XCTUnwrap(view.accessibilityChildren()?.first as? NSAccessibilityElement)
            XCTAssertEqual(group.accessibilityLabel(), caption)
            let links = try XCTUnwrap(group.accessibilityChildren() as? [NSAccessibilityElement])
            XCTAssertTrue(links.map { $0.accessibilityLabel() } == ["Alice"] && links.first?.accessibilityPerformPress() == true && opened == 1)

            var copied = false
            interactions.copy = { copied = true; return true }
            interactions.copyValue = { _, _ in copied = true; return true }
            view.setTextSelection(try XCTUnwrap(view.element(id: "fallback-body-ink")), range)
            XCTAssertEqual(view.selectedText, "Alice")
            let origH = item.height
            _ = item.makeSize(255, oldWidth: size.width)
            let narrow = CGRect(x: 12, y: 20, width: 255, height: item.height)
            XCTAssertTrue(narrow.height > origH && preview.bind(item, in: narrow, animated: false))
            XCTAssertTrue(try XCTUnwrap(view.copyAttributedText)(try XCTUnwrap(view.selectedAttributedText)) && !copied)

            let reserved = try fallback.reserved()
            XCTAssertTrue((reserved as? any HostedRowPreviewItem)?.mountPreview(in: frame) == nil && !preview.bind(reserved, in: frame, animated: false))
            _ = reserved.makeSize(size.width, oldWidth: 0)
            let mount = try XCTUnwrap(ChatHistoryContentFallbackMount(item: reserved, frame: frame))
            let canvas = mount.view
            canvas.setTextSelection(try XCTUnwrap(canvas.element(id: "fallback-body-ink")), range)
            let copyFn = try XCTUnwrap(canvas.copyAttributedText), selectedAttr = try XCTUnwrap(canvas.selectedAttributedText)
            XCTAssertTrue(canvas.subviews.isEmpty && canvas.selectedText == "Alice" && copyFn(selectedAttr) && !copied)
            mount.update(item: item, size: narrow.size)
            XCTAssertEqual(canvas.rect(of: try XCTUnwrap(canvas.element(id: "fallback-body"))), item.bodyFrame)
        }
    }
}
