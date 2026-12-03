import AppKit
import XCTest
import Postbox
import TelegramCore
import TGUIKit
@testable import ChatUI

final class ChatLoomDrawnTodoInvoiceTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func option(height: CGFloat, selected: Bool = false) -> ChatTodoLoomOption {
        let layout = TextViewLayout(.initialize(string: "Task", color: .black, font: .normal(.text)))
        layout.measure(width: 200)
        return ChatTodoLoomOption(nameText: layout, author: nil, isSelected: selected, canFinish: true, peer: nil,
                                  contentSize: NSMakeSize(100, height), leftOptionInset: 46)
    }

    func testTodoOptionsAreLaidOutBackToBackLikeTheLegacyNode() {
        let options = [option(height: 30), option(height: 40), option(height: 25)]
        let offsets = ChatLoomDrawnTodo.optionOffsets(options, start: 50)
        XCTAssertEqual(offsets, [50, 80, 120 + ChatTodoActions.loomSpaceBetweenOptions])
    }

    func testTodoTotalSitsBelowTheOptionsAndTheirSpacing() {
        let options = [option(height: 30), option(height: 40)]
        let spacing = ChatTodoActions.loomSpaceBetweenOptions
        XCTAssertEqual(ChatLoomDrawnTodo.totalY(options, start: 10, inner: 6), 10 + 30 + 40 + spacing + 6)
        XCTAssertEqual(ChatLoomDrawnTodo.totalY([], start: 10, inner: 6), 16)
    }

    func testTodoCorpusIsPartiallyCompleted() {
        let chat = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_200))
        for i: Int32 in 1 ... 6 {
            guard let todo = ChatLoomDrawnTodo.corpusMedia(i, chat: chat).first as? TelegramMediaTodo else {
                return XCTFail("corpus todo missing")
            }
            XCTAssertEqual(todo.items.count, 4)
            XCTAssertEqual(todo.completions.count, Int(i % 3))
            XCTAssertEqual(todo.flags.contains(.othersCanComplete), i % 2 == 0)
        }
    }

    func testInvoiceButtonIsCenteredOnThePreview() {
        let bounds = NSMakeSize(300, 200)
        let frame = ChatLoomDrawnInvoice.buttonFrame("Unlock for 5", bounds: bounds)
        XCTAssertEqual(frame.height, ChatLoomDrawnInvoice.buttonSize.height)
        XCTAssertEqual(frame.minX, round((bounds.width - frame.width) / 2))
        XCTAssertEqual(frame.minY, round((bounds.height - frame.height) / 2))
        let layout = ChatLoomDrawnInvoice.buttonLayout("Unlock for 5")
        XCTAssertEqual(frame.width, layout.layoutSize.width + ChatLoomDrawnInvoice.buttonPadding + ChatLoomDrawnInvoice.lockImage().backingSize.width)
        XCTAssertTrue(ChatLoomDrawnInvoice.buttonLayout("Unlock for 5") === layout)
    }

    func testInvoiceCorpusAlternatesPhotoTestAndReceipt() {
        let chat = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_200))
        let invoices = (1 ... 8).compactMap { ChatLoomDrawnInvoice.corpusMedia(Int32($0), chat: chat).first as? TelegramMediaInvoice }
        XCTAssertEqual(invoices.count, 8)
        XCTAssertTrue(invoices.contains { $0.photo != nil })
        XCTAssertTrue(invoices.contains { $0.photo == nil })
        XCTAssertTrue(invoices.contains { $0.flags.contains(.isTest) })
        XCTAssertTrue(invoices.contains { $0.receiptMessageId != nil })
    }

    func testInvoiceImageNamesAreOwnedByTheInvoiceSource() {
        let name = ChatLoomDrawnInvoiceImages.prefix + "photo_x"
        XCTAssertTrue(ChatLoomDrawnInvoiceImages.handles(name))
        XCTAssertFalse(ChatLoomDrawnInvoiceImages.handles("photo:1_0_1"))
    }

    func testTodoAndInvoiceFamiliesAreRichAndSwitchable() {
        XCTAssertTrue(ChatLoomBubbleFamilies.rich.contains(.todo))
        XCTAssertTrue(ChatLoomBubbleFamilies.rich.contains(.invoice))
        XCTAssertTrue(ChatLoomBubbleFamilies.all.contains(.todo))
        XCTAssertEqual(ChatLoomBubbleFamilies(list: "todo,invoice"), [.todo, .invoice])
    }
}
