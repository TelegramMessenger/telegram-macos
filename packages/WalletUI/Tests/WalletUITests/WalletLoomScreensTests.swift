import XCTest
import InputDataUI
import LoomAppKit; import FoundationUtils; import Colors
import LoomCore
import LoomTelegram
@testable import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import WalletContext
@testable import WalletUI

final class WalletLoomScreensTests: WalletUITestCase {
    private let screenIds = [
        "wallet.authorize", "wallet.password", "wallet.recipientInfo", "wallet.receive", "wallet.words", "wallet.settings",
        "wallet.staking", "wallet.connectedApps", "wallet.connectedApp", "wallet.info", "wallet.recoveryWarning",
        "wallet.collectible", "wallet.import", "wallet.recipient", "wallet.send", "wallet.sendComment", "wallet.transaction",
        "wallet.moveGiftToWallet", "wallet.giftReview", "wallet.giftDepositConfirmation",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.walletAppPasslock)
        AppActions.unregister(.walletOpenTonEarnings)
        super.tearDown()
    }

    func testRegisterPopulatesWalletScreensWithBundledDocuments() throws {
        WalletLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            XCTAssertEqual(entry.requiresAccount, !["wallet.authorize", "wallet.recipientInfo", "wallet.moveGiftToWallet"].contains(id), id)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }

    func testWalletAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<Void, Signal<Bool, NoError>>.walletAppPasslock.name, "wallet.appPasslock")
        XCTAssertEqual(AppAction<Void, Void>.walletOpenTonEarnings.name, "wallet.openTonEarnings")
        AppActions.register(.walletAppPasslock) { _, _ in .single(false) }
        AppActions.register(.walletOpenTonEarnings) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.walletAppPasslock))
        XCTAssertTrue(AppActions.isRegistered(.walletOpenTonEarnings))
    }

    @available(macOS 10.15, *)
    func testImportRecordHoldsNoRecoveryWordNorSuggestion() {
        var input = WalletImportState(words: ["abandon", "ability", "able"] + Array(repeating: "zoo", count: 9))
        input.suggestions = WalletWordSuggestions(index: 1, words: ["ability", "able"])
        let record = WalletPhraseInput.record(input, mode: .importWallet, verificationIndices: [],
                                                    didCompleteVerification: false, isMnemonicWord: { $0 != "able" }).value
        let text = String(describing: record)
        for word in ["abandon", "ability", "able", "zoo"] {
            XCTAssertFalse(text.contains(word), word)
        }
        guard case let .record(fields) = record, case let .record(suggestions)? = fields["suggestions"], case let .list(words)? = fields["words"] else {
            return XCTFail("record shape")
        }
        XCTAssertEqual(suggestions["chips"], .int(2))
        XCTAssertEqual(words, ["mnemonic", "mnemonic", "unknown"] + Array(repeating: "mnemonic", count: 9))
    }

    @available(macOS 10.15, *)
    func testRevealWordsSourceSetsAndClearsTheSecretTextsOfTheHostingView() throws {
        WalletLoomScreens.register()
        let document = try XCTUnwrap(LoomScreenRegistry.entry("wallet.words")).source.bundledDocument()
        let libraries = LoomLibraries.secretTexts(["abandon", "ability"], prefix: "wallet.word.")
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 360, height: 600), trust: .app)
        view.updateNow()
        func word(_ index: Int) -> Element? {
            view.elements(where: { $0.style.secretText == "wallet.word.\(index)" }).first
        }
        func shown(_ index: Int) -> String? {
            (word(index)?.textLayout as? TextBox).map { $0.string as String }
        }
        XCTAssertEqual(view.runtime.value(of: "wordCount"), .int(2))
        XCTAssertEqual(shown(0), "abandon")
        XCTAssertEqual(shown(1), "ability")
        XCTAssertEqual(word(0)?.style.text, "")
        view.runtime.stopSources()
        view.updateNow()
        XCTAssertEqual(shown(0), "")
        XCTAssertEqual(shown(1), "")
    }

    @available(macOS 10.15, *)
    func testAuthorizeNextButtonIsVerticallyCenteredWithMarginNotPadding() throws {
        WalletLoomScreens.register()
        let document = try XCTUnwrap(LoomScreenRegistry.entry("wallet.authorize")).source.bundledDocument()
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 300, height: 168), trust: .app)
        view.runtime.set("touchId", .bool(true))
        view.updateNow()
        let next = try XCTUnwrap(view.elements(where: { $0.style.id == "next" }).first)
        let touch = try XCTUnwrap(view.elements(where: { $0.style.id == "useTouchId" }).first)
        XCTAssertEqual(next.frame.minY, 25, accuracy: 0.5)
        XCTAssertEqual(touch.frame.minY, 5, accuracy: 0.5)
        XCTAssertEqual(next.frame.height, 26, accuracy: 0.5)
    }

    @available(macOS 10.15, *)
    func testTonConnectAllocatesUniqueImageRevisions() {
        let iconA = WalletApproval.allocateIconVersion()
        let iconB = WalletApproval.allocateIconVersion()
        XCTAssertNotEqual(iconA, iconB)
    }
}
