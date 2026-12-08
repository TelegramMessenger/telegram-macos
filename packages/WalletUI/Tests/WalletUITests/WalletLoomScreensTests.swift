import XCTest
import InputDataUI
import LoomCore
import LoomCompiler
import LoomTelegram
@testable import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import WalletContext
@testable import WalletUI

final class WalletLoomScreensTests: WalletUITestCase {
    private let screenIds = [
        "wallet.authorize",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.walletAppPasslock)
        AppActions.unregister(.walletOpenTonEarnings)
        AppActions.unregister(.walletOpenGiftVariants)
        super.tearDown()
    }

    func testRegisterPopulatesWalletScreensWithBundledDocuments() throws {
        WalletLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            XCTAssertFalse(entry.requiresAccount, id)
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
        XCTAssertEqual(AppAction<(StarGift.UniqueGift, String), Void>.walletOpenGiftVariants.name, "wallet.openGiftVariants")
        AppActions.register(.walletAppPasslock) { _, _ in .single(false) }
        AppActions.register(.walletOpenTonEarnings) { _, _ in }
        AppActions.register(.walletOpenGiftVariants) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.walletAppPasslock))
        XCTAssertTrue(AppActions.isRegistered(.walletOpenTonEarnings))
        XCTAssertTrue(AppActions.isRegistered(.walletOpenGiftVariants))
    }

    @available(macOS 10.15, *)
    func testImportRecordHoldsNoRecoveryWordNorSuggestion() {
        var input = WalletImportState(words: ["abandon", "ability", "able"] + Array(repeating: "zoo", count: 9))
        input.suggestions = WalletWordSuggestions(index: 1, words: ["ability", "able"])
        let walletState = WalletContext.State(phase: .empty, balance: .idle,
                                             transactions: .init(items: [], offset: 0, canLoadMore: false, isLoadingMore: false, error: nil),
                                             pendingTransfers: [], activeOperation: nil)
        let record = WalletImportLoomLibrary.record(input, mode: .importWallet, verificationIndices: [], walletState: walletState,
                                                    didCompleteVerification: false, isMnemonicWord: { $0 != "able" })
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
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 3 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("Sources/WalletUI/Loom/wallet.words.loom"), encoding: .utf8)
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        installWalletRevealWords(on: libraries, words: ["abandon", "ability"])
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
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
}
