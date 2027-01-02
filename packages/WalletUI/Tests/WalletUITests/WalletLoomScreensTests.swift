import XCTest
import InputDataUI
import FoundationUtils; import Colors
import LoomCore
import LoomTelegram
@testable import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import WalletContext
import WalletRules
@testable import WalletUI

final class WalletLoomScreensTests: WalletUITestCase {
    @available(macOS 10.15, *)
    func testCardTextureAssetsKeepNativeSizeAndIdentity() throws {
        for (name, side) in [("WalletCardBrush", 256), ("WalletCardGlyph", 176)] {
            let image = try XCTUnwrap(WalletCardAssets.image(name))
            XCTAssertEqual(image.width, side)
            XCTAssertEqual(image.height, side)
            XCTAssertTrue(WalletCardAssets.image(name) === image)
        }
        XCTAssertNil(WalletCardAssets.image("WalletCardMissing"))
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
        context.libraries = LoomTelegramLibraries.registry().merged(with: libraries)
        let view = LoomPlatformView.openPage(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 360, height: 600), trust: .app)
        view.updateNow()
        func word(_ index: Int) -> Element? {
            view.elements(where: { $0.style.secretText == "wallet.word.\(index)" }).first
        }
        func shown(_ index: Int) -> String? {
            #if os(macOS) && !LOOM_PORTABLE
            return word(index).flatMap(view.textBox).map { $0.string as String }
            #else
            return (word(index)?.textLayout as? TextBox).map { $0.string as String }
            #endif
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
        let view = LoomPlatformView.openPage(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 300, height: 168), trust: .app)
        view.runtime.set("touchId", .bool(true))
        view.updateNow()
        let next = try XCTUnwrap(view.pageRect(id: "next")), touch = try XCTUnwrap(view.pageRect(id: "useTouchId"))
        let rows = view.elements(where: { $0.kind == .hstack }).map(view.rect)
        XCTAssertEqual(next.minY - (try XCTUnwrap(rows.last { $0.contains(next) })).minY, 25, accuracy: 0.5)
        XCTAssertEqual(touch.minY - (try XCTUnwrap(rows.last { $0.contains(touch) })).minY, 5, accuracy: 0.5)
        XCTAssertEqual(next.height, 26, accuracy: 0.5)
    }

    @available(macOS 10.15, *)
    func testTonConnectAllocatesUniqueImageRevisions() {
        let iconA = WalletApproval.allocateIconVersion()
        let iconB = WalletApproval.allocateIconVersion()
        XCTAssertNotEqual(iconA, iconB)
    }
}
