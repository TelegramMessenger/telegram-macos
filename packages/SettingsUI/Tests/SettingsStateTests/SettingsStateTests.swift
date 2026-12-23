import XCTest
import SettingsState

final class SettingsStateTests: XCTestCase {
    func testSelectColorRestoresCurrentAndSavedValuesBeforeChanging() {
        func resolve(_ token: String) -> String? {
            SelectColorSelection.value(token, current: "collectible:42", saved: "collectible:7", key: { $0 ?? "" }) { Int32(token).map(String.init) }
        }
        XCTAssertEqual(resolve("collectible:42"), "collectible:42")
        XCTAssertEqual(resolve("collectible:7"), "collectible:7")
        XCTAssertEqual(resolve("255"), "255")
        XCTAssertNil(resolve("collectible:17"))
        XCTAssertNil(resolve(""))
    }

    func testSelectColorOnlyUsesCurrentOrAvailableGifts() {
        let offered = [Int64.max]
        func gift(_ token: String) -> Int64? {
            SelectColorSelection.gift(token, current: 9, available: offered, id: \.self)
        }
        XCTAssertEqual(gift("9"), 9)
        XCTAssertEqual(gift(String(Int64.max)), Int64.max)
        XCTAssertNil(gift("09"))
        XCTAssertNil(gift("7"))
    }

    func testProxySecretPreloadsOnceAndClearingSurvivesRebinding() {
        var input = ProxyPreload("draft")
        XCTAssertEqual(input.pending, "draft")
        XCTAssertEqual(input.consume(), "draft")
        XCTAssertNil(input.consume())
        input.rebind()
        XCTAssertEqual(input.pending, "draft")
        input.clear()
        input.rebind()
        XCTAssertNil(input.consume())
    }

    func testProxyPreviewNeverPublishesCredentialsOrResolvesStaleImages() {
        var preview = ProxyPreview(), other = ProxyPreview()
        let link = "tg://socks?server=example.org&port=80&pass=private"
        let name = preview.image(for: link)
        XCTAssertTrue(name.hasPrefix(ProxyPreview.prefix))
        XCTAssertFalse(name.contains("private"))
        XCTAssertEqual(preview.image(for: link), name)
        XCTAssertEqual(preview.link(for: name), link)
        XCTAssertNotEqual(other.image(for: link), name)
        XCTAssertNil(other.link(for: name))
        let changed = preview.image(for: "tg://proxy?server=other.example")
        XCTAssertNil(preview.link(for: name))
        XCTAssertEqual(preview.image(for: ""), "")
        XCTAssertNil(preview.link(for: changed))
        XCTAssertNil(preview.link(for: ""))
        XCTAssertNotEqual(preview.image(for: link), name)
    }

    func testProxyPortsPreserveWebAndSocketRules() {
        XCTAssertEqual(ProxyType.web.port("1080"), 443)
        XCTAssertEqual(ProxyType.socks5.port("1080"), 1080)
        XCTAssertEqual(ProxyType.mtp.port("65535"), 65535)
        XCTAssertEqual(ProxyType.mtp.port("2147483648"), 0)
        XCTAssertEqual(ProxyType.socks5.port(""), 0)
    }

    func testSettingsRootAccountLimitsAndPrivateSpace() {
        func picker(_ accounts: [Bool], support: Bool = false, hidden: Bool = false, blocked: Bool = false) -> SettingsAccounts<Bool, Int> {
            SettingsAccounts(accounts: accounts, current: 1, support: support, hiddenChatsPrivate: hidden, premiumBlocked: blocked)
        }
        XCTAssertFalse(picker([]).canManage(1))
        XCTAssertTrue(picker([], hidden: true).canManage(1))
        XCTAssertTrue(picker([]).canManage(2))
        XCTAssertFalse(picker([], support: true, hidden: true).canManage(2))
        XCTAssertFalse(picker([], support: true).canAdd(limit: 2))
        XCTAssertTrue(picker([false, false]).canAdd(limit: 2))
        XCTAssertTrue(picker([false, false]).requiresPremium(limit: 2) { $0 })
        XCTAssertFalse(picker([false, true]).requiresPremium(limit: 2) { $0 })
        XCTAssertFalse(picker([false, true], blocked: true).canAdd(limit: 2))
        XCTAssertFalse(picker([true, true, true]).canAdd(limit: 2))
    }
}
