import Foundation
import InputTextView
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import Colors; import FoundationUtils
import XCTest
@testable import ChatUI

final class ChatWalletCommentCaptionTests: XCTestCase {
    private typealias Transfer = ChatServicePayloads.WalletTransferData

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        applyMacEnglishStrings()
    }

    private func transfer(comment: String? = nil, encrypted: Bool = false, color: PlatformColor = .black) -> Transfer {
        Transfer(amount: 1, isIncoming: true, transactionId: "", comment: comment, commentEncrypted: encrypted, peer: nil, peerAddress: "", name: "",
                 textColor: color)
    }

    func testEncryptedCommentKeepsItsMeasuresAndHidesTheWholeText() throws {
        let color = PlatformColor(red: 1, green: 0.5, blue: 0, alpha: 0.4)
        let data = transfer(comment: "ignored", encrypted: true, color: color), caption = try XCTUnwrap(data.captionLayout)
        XCTAssertEqual(caption.attributedString.string, "Encrypted comment")
        let line = LoomCoreTextBackend.Label("Encrypted comment", font: .normal(13)).line, ink = line.width - line.trailingWhitespace
        XCTAssertEqual(caption.layoutSize, CGSize(width: ceil(ink), height: 16))
        XCTAssertEqual(caption.lineCount, 1)
        XCTAssertEqual(caption.drawnOrigins[0].x, (ceil(ink) - ink) / 2, accuracy: 0.01)
        XCTAssertEqual(caption.drawnOrigins[0].y, 13)
        XCTAssertEqual(data.height, 183)
        let host = try XCTUnwrap(ChatPlainLabel.hostLayout(caption))
        XCTAssertEqual(host.spoilers.count, 1)
        XCTAssertEqual(host.spoilers[0].range, NSRange(location: 0, length: caption.attributedString.length))
        XCTAssertEqual(host.spoilers[0].rect.minX, caption.drawnOrigins[0].x, accuracy: 0.01)
        XCTAssertEqual(host.spoilers[0].rect.maxX, caption.drawnOrigins[0].x + ink, accuracy: 0.01)
        XCTAssertEqual(host.spoilers[0].rect.minY, 0)
        XCTAssertEqual(host.spoilers[0].rect.width, ink, accuracy: 0.01)
        #if canImport(CoreText)
        XCTAssertEqual(ink, 122.326, accuracy: 0.01)
        #endif
        XCTAssertEqual(host.spoilers[0].rect.height, 18)
        XCTAssertEqual(host.spoilerColor, color.withAlphaComponent(1).cgColor)
    }

    func testPlainCommentWrapsInsideTheCardWithoutASpoiler() throws {
        let data = transfer(comment: "First line\nSecond line")
        let caption = try XCTUnwrap(data.captionLayout)
        XCTAssertEqual(caption.lineCount, 2)
        XCTAssertEqual(caption.layoutSize.height, 32)
        XCTAssertEqual(data.height, 199)
        XCTAssertTrue(try XCTUnwrap(ChatPlainLabel.hostLayout(caption)).spoilers.isEmpty)
        let long = try XCTUnwrap(transfer(comment: String(repeating: "comment ", count: 40)).captionLayout)
        XCTAssertGreaterThan(long.lineCount, 4)
        XCTAssertLessThanOrEqual(long.layoutSize.width, 192)
        XCTAssertNil(transfer(comment: "").captionLayout)
        XCTAssertEqual(transfer().height, 156)
    }

    func testCaptionViewTakesTheTextSizeAndIgnoresThePointer() throws {
        let caption = try XCTUnwrap(transfer(encrypted: true).captionLayout)
        let text = ChatPlainLabel()
        text.update(caption)
        let view = text.view
        XCTAssertEqual(view.frame.size, caption.layoutSize)
        XCTAssertTrue(text.label === caption)
        XCTAssertNil(view.hitTest(CGPoint(x: 10, y: 8)))
    }
}
