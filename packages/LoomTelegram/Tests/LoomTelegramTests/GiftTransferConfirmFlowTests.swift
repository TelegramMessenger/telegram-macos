import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class GiftTransferConfirmFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the gift-to-recipient header (TransferUniqueGiftHeaderItem): the 60 pt gift on its backdrop and pattern, the chevron, the 60 pt recipient avatar (the Fragment icon on the list background for a withdrawal to the own account) and the title (Gift.Withdraw.Title for the own account, otherwise Gift.Transfer.Confirmation.Title); VoiceOver label = title, value = gift title #number, recipient",
        "the centred text: Gift.Transfer.Confirmation.Text with the gift title #number, the peer and the Stars price when the transfer costs Stars, otherwise Gift.Transfer.Confirmation.TextFree",
        "the attributes table: model, symbol and backdrop with their rarity badges, then the value row when the gift has one",
        "the button: Gift.Transfer.Confirmation.Transfer plus the price, or Gift.Transfer.Confirmation.TransferFree; every click runs the caller's transfer",
        "Return runs the transfer like the button (validateData)",
        "analytics screen gifts.transfer.confirmation; the back button and the push come from the picker (giftTransfer.select)",
    ]

    private final class Stubs {
        var transfers = 0
    }

    private func row(_ id: String, _ left: String, _ value: String, badge: String = "") -> Value {
        .record(["id": .string(id), "left": .string(left), "value": .string(value), "badge": .string(badge), "badgeColor": .string(badge.isEmpty ? "" : "#25a3b9ff"), "badgeBg": .string(badge.isEmpty ? "" : "#25a3b933")])
    }

    private func header(fragment: Bool = false, backdrop: Bool = true) -> Value {
        .record([
            "title": .string(fragment ? "Withdraw" : "Transfer Gift"),
            "label": .string("Desk Calendar #234, Alice"),
            "backdrop": .string(backdrop ? "uniqueGiftBackdrop:363738,e0f0f,6c6868,7,30.0,10.0,0" : ""),
            "sticker": .string("giftTransferConfirm:sticker"),
            "avatar": .string(fragment ? "giftTransferConfirm:fragment" : "peer:42"),
        ])
    }

    private func gift(stars: Int, rows: [Value], header: Value? = nil) -> Value {
        .record(["title": .string("Desk Calendar #234"), "peer": .string("Alice"), "stars": .int(stars), "leftWidth": .double(90), "rows": .list(rows), "header": header ?? self.header()])
    }

    private func runtime(_ stubs: Stubs, gift: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.gift.transfer.confirm.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("giftTransferConfirm.transfer") { _, _ in stubs.transfers += 1 }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("gifts.transfer.confirmation"))
        XCTAssertEqual(document.meta["returnKey"], .string("done"))
        XCTAssertNil(document.meta["presentation"])
        let runtime = LoomRuntime(document: document, initialState: ["gift": gift], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime, matching match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var found: [Element] = []
        runtime.root.forEachDescendant { if match($0) { found.append($0) } }
        return found
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        elements(runtime, matching: { $0.style.id == id }).first
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, matching: { !$0.style.text.isEmpty }).map(\.style.text)
    }

    private func tapTransfer(_ runtime: LoomRuntime) throws {
        let container = try XCTUnwrap(element(runtime, "transfer"))
        var button: Element? = container.style.onTap != nil ? container : nil
        container.forEachDescendant { if button == nil, $0.style.onTap != nil { button = $0 } }
        let target = try XCTUnwrap(button)
        runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
        _ = runtime.flush()
    }

    func testPaidTransferShowsPriceAndRunsTransferOnEveryClick() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, gift: gift(stars: 25, rows: [row("model", "Model", "Pepe", badge: "Rare"), row("pattern", "Symbol", "Star", badge: "1.5%"), row("backdrop", "Backdrop", "Black", badge: "2%"), row("value", "Value", "$12")]))
        let info = try XCTUnwrap(element(runtime, "info")?.style.text)
        XCTAssertTrue(info.contains("Gift.Transfer.Confirmation.Text"), info)
        XCTAssertFalse(info.contains("TextFree"), info)
        XCTAssertEqual(elements(runtime, matching: { $0.style.id.hasPrefix("row.") }).map(\.style.id), ["row.model", "row.pattern", "row.backdrop", "row.value"])
        let all = texts(runtime)
        XCTAssertTrue(all.contains("Pepe"))
        XCTAssertTrue(all.contains("Rare"))
        XCTAssertTrue(all.contains("$12"))
        XCTAssertTrue(all.contains { $0.contains("Gift.Transfer.Confirmation.Transfer") && !$0.contains("TransferFree") }, "\(all)")
        try tapTransfer(runtime)
        try tapTransfer(runtime)
        XCTAssertEqual(stubs.transfers, 2)
    }

    func testFreeTransferAndReturnKey() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, gift: gift(stars: 0, rows: []))
        let info = try XCTUnwrap(element(runtime, "info")?.style.text)
        XCTAssertTrue(info.contains("Gift.Transfer.Confirmation.TextFree"), info)
        XCTAssertNil(element(runtime, "attributes"))
        XCTAssertTrue(texts(runtime).contains { $0.contains("Gift.Transfer.Confirmation.TransferFree") })
        XCTAssertTrue(runtime.handle("done"))
        _ = runtime.flush()
        XCTAssertEqual(stubs.transfers, 1)
    }

    func testHeaderDrawsGiftBackdropStickerChevronAvatarAndTitle() throws {
        let runtime = try runtime(Stubs(), gift: gift(stars: 25, rows: []))
        let header = try XCTUnwrap(element(runtime, "header"))
        XCTAssertEqual(header.style.accessibilityLabel, "Transfer Gift")
        XCTAssertEqual(header.style.accessibilityValue, .string("Desk Calendar #234, Alice"))
        let gift = try XCTUnwrap(element(runtime, "header.gift"))
        var images: [String] = []
        gift.forEachDescendant { if !$0.style.image.isEmpty { images.append($0.style.image) } }
        XCTAssertEqual(images, ["uniqueGiftBackdrop:363738,e0f0f,6c6868,7,30.0,10.0,0", "giftTransferConfirm:sticker"])
        XCTAssertEqual(element(runtime, "header.avatar")?.style.image, "peer:42")
        XCTAssertEqual(element(runtime, "header.title")?.style.text, "Transfer Gift")
        XCTAssertEqual(elements(runtime, matching: { $0.style.image == "icon.giftTransferChevron" }).count, 1)
    }

    func testWithdrawalShowsFragmentAvatarAndNoBackdropWithoutOne() throws {
        let runtime = try runtime(Stubs(), gift: gift(stars: 0, rows: [], header: header(fragment: true, backdrop: false)))
        XCTAssertEqual(element(runtime, "header.title")?.style.text, "Withdraw")
        XCTAssertEqual(element(runtime, "header.avatar")?.style.image, "giftTransferConfirm:fragment")
        XCTAssertTrue(elements(runtime, matching: { $0.style.image.hasPrefix("uniqueGiftBackdrop:") }).isEmpty)
    }
}
