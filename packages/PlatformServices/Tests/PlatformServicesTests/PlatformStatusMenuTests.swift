import XCTest
@testable import PlatformServices

final class StatusItemFixture: PlatformStatusItem {
    var onMenuAction: ((String) -> Void)?
    var onMenuOpen: (() -> [PlatformStatusMenuItem])?
    var menus: [[PlatformStatusMenuItem]] = []
    private let onRemove: () -> Void

    init(onRemove: @escaping () -> Void = {}) { self.onRemove = onRemove }
    func setMenu(_ menu: [PlatformStatusMenuItem]) { menus.append(menu) }
    func remove() { onRemove() }
}

final class PlatformStatusMenuTests: XCTestCase {
    private let status = StatusItemFixture()
    private var log: [String] = []

    private func row(_ title: String, primary: String? = nil) -> PlatformStatusMenuRow {
        PlatformStatusMenuRow(title, isChecked: title == primary) { [unowned self] in self.log.append(title) }
    }

    private func content(_ accounts: [String], primary: String?, isLocked: Bool = false) -> PlatformStatusMenu {
        PlatformStatusMenu(accounts: accounts.map { (Int64($0.unicodeScalars.first!.value), row($0, primary: primary)) }, isLocked: isLocked, window: row("Hide"), quit: row("Quit"))
    }

    private func item(_ id: String, _ title: String, checked: Bool = false) -> PlatformStatusMenuItem {
        PlatformStatusMenuItem(id: id, title: title, isChecked: checked)
    }
    private var windowRows: [PlatformStatusMenuItem] { [item("window", "Hide"), item("quit", "Quit")] }

    func testThePrimaryAccountTradesPlacesWithTheFirst() {
        let a = item("account 65", "A"), b = item("account 66", "B"), c = item("account 67", "C")
        XCTAssertEqual(content(["A", "B", "C"], primary: "A").items, [item(a.id, a.title, checked: true), .separator, b, c, .separator] + windowRows)
        XCTAssertEqual(content(["A", "B", "C"], primary: "B").items, [item(b.id, b.title, checked: true), .separator, a, c, .separator] + windowRows)
        XCTAssertEqual(content(["A", "B", "C"], primary: "C").items, [item(c.id, c.title, checked: true), .separator, b, a, .separator] + windowRows)
    }

    func testAccountsWithoutAPrimaryKeepTheirOrder() {
        for primary in [nil, "D"] {
            XCTAssertEqual(content(["A", "B"], primary: primary).items, [item("account 65", "A"), item("account 66", "B"), .separator] + windowRows)
        }
    }

    func testOneAccountOrALockedAppShowsNoAccounts() {
        XCTAssertEqual(content([], primary: nil).items, windowRows)
        XCTAssertEqual(content(["A"], primary: "A").items, windowRows)
        XCTAssertEqual(content(["A", "B"], primary: "B", isLocked: true).items, windowRows)
    }

    func testMoreRowsComeBeforeTheWindowAndTheRowsOfTheirSubmenuRun() {
        let more = PlatformStatusMenuRow("Apps", children: [PlatformStatusMenuRow("None"), row("Clock", primary: "Clock"), .separator, row("Stop")])
        let shown = [PlatformStatusMenuItem(id: "more 0", title: "Apps", children: [
            PlatformStatusMenuItem(id: "more 0 0", title: "None", isEnabled: false), item("more 0 1", "Clock", checked: true), .separator, item("more 0 3", "Stop"),
        ]), item("window", "Hide"), item("notifications", "Disable notifications"), item("quit", "Quit")]
        let accounts: [(id: Int64, row: PlatformStatusMenuRow)] = [(65, row("A", primary: "A")), (66, row("B"))]
        let menu = PlatformStatusMenu(accounts: accounts, isLocked: false, more: [more], window: row("Hide"), notifications: row("Disable notifications"), quit: row("Quit"))
        XCTAssertEqual(menu.items, [item("account 65", "A", checked: true), .separator, item("account 66", "B"), .separator] + shown)
        XCTAssertEqual(PlatformStatusMenu(accounts: accounts, isLocked: true, more: [more], window: row("Hide"), quit: row("Quit")).items, shown.filter { $0.id != "notifications" })
        for id in ["more 0", "more 0 0", "more 0 1", "more 0 2", "more 0 3", "more 1", "notifications"] { menu.choose(id) }
        XCTAssertEqual(log, ["Clock", "Stop", "Disable notifications"])
    }

    func testCallRowsStandAboveTheUsualMenu() {
        let menu = PlatformStatusMenu(call: [row("Share Screen")], accounts: [], isLocked: false, window: row("Hide"), quit: row("Quit"))
        XCTAssertEqual(menu.items, [item("call 0", "Share Screen"), .separator] + windowRows)
        for id in ["call 0", "quit"] { menu.choose(id) }
        XCTAssertEqual(log, ["Share Screen", "Quit"])
    }

    func testCallRowsAreTheWholeMenu() {
        XCTAssertEqual(PlatformStatusMenu(call: []).items, [])
        XCTAssertEqual(PlatformStatusMenu(call: [row("Mute", primary: "Mute"), row("Leave")]).items, [item("call 0", "Mute", checked: true), item("call 1", "Leave")])
    }

    func testARowKeepsItsImage() {
        let image = StatusItemFixture()
        let items = PlatformStatusMenu(call: [PlatformStatusMenuRow("Mute", image: image) {}, row("Leave")]).items
        XCTAssertTrue(items[0].image?.native === image)
        XCTAssertNil(items[1].image)
    }

    func testAChoiceRunsTheRowWithThatID() {
        let menu = content(["A", "B", "C"], primary: "C")
        for id in ["account 66", "window", "", "0", "account 68", "account 67", "quit", "call 0", "account 65"] { menu.choose(id) }
        XCTAssertEqual(log, ["B", "Hide", "C", "Quit", "A"])
    }

    func testAnOpenedMenuIsBuiltAgainAndItsRowsRun() {
        var accounts = ["A", "B"]
        let menu = PlatformStatusItemMenu(slot: PlatformStatusItemSlot { [status] in status }) { [unowned self] in self.content(accounts, primary: "A") }
        XCTAssertTrue(menu.show(true))
        XCTAssertFalse(menu.show(true))
        status.onMenuAction?("quit")
        XCTAssertEqual(status.onMenuOpen?().map(\.title), ["A", "", "B", "", "Hide", "Quit"])
        status.onMenuAction?("account 66")
        accounts = []
        status.onMenuAction?("window")
        XCTAssertEqual(status.onMenuOpen?().map(\.title), ["Hide", "Quit"])
        status.onMenuAction?("account 66")
        status.onMenuAction?("quit")
        XCTAssertEqual(log, ["B", "Hide", "Quit"])
        XCTAssertEqual(status.menus, [])
    }

    func testARowThatIsGoneDoesNothing() {
        var call: [PlatformStatusMenuRow]? = [row("Mute"), row("Leave")]
        let menu = PlatformStatusItemMenu(slot: PlatformStatusItemSlot { [status] in status }) { [unowned self] in
            call.map(PlatformStatusMenu.init(call:)) ?? self.content(["A"], primary: "A")
        }
        menu.show(true)
        menu.refresh()
        let old = status.menus[0].map(\.id)
        call = nil
        menu.refresh()
        XCTAssertEqual(status.menus.last?.map(\.title), ["Hide", "Quit"])
        old.forEach { status.onMenuAction?($0) }
        XCTAssertEqual(log, [])
        call = [row("Mute"), row("Leave")]
        menu.refresh()
        for id in ["window", "quit"] { status.onMenuAction?(id) }
        XCTAssertEqual(log, [])
    }

    func testAnAccountKeepsItsIDWhenThePrimaryChanges() {
        var primary = "A"
        let menu = PlatformStatusItemMenu(slot: PlatformStatusItemSlot { [status] in status }) { [unowned self] in self.content(["A", "B"], primary: primary) }
        menu.show(true)
        menu.refresh()
        let first = status.menus[0].filter { !$0.isSeparator }.prefix(2)
        XCTAssertEqual(first.map(\.title), ["A", "B"])
        primary = "B"
        menu.refresh()
        XCTAssertEqual(status.menus[1].filter { !$0.isSeparator }.prefix(2).map(\.title), ["B", "A"])
        first.forEach { status.onMenuAction?($0.id) }
        XCTAssertEqual(log, ["A", "B"])
    }

    func testRefreshPushesTheMenuToAShownItem() {
        var built = 0
        let menu = PlatformStatusItemMenu(slot: PlatformStatusItemSlot { [status] in status }) { [unowned self] in
            built += 1
            return built < 3 ? self.content(["A", "B"], primary: "B") : nil
        }
        menu.refresh()
        XCTAssertEqual(built, 0)
        menu.show(true)
        XCTAssertEqual(built, 0)
        XCTAssertTrue(menu.item === status)
        menu.refresh()
        XCTAssertEqual(status.menus.last?.map(\.id), ["account 66", "", "account 65", "", "window", "quit"])
        status.onMenuAction?("account 65")
        XCTAssertEqual(log, ["A"])
        menu.show(false)
        XCTAssertNil(menu.item)
        menu.refresh()
        XCTAssertEqual(built, 1)
        status.onMenuAction?("account 65")
        XCTAssertEqual(log, ["A"])
        menu.show(true)
        menu.refresh()
        menu.refresh()
        XCTAssertEqual(status.menus.last, [])
        status.onMenuAction?("account 65")
        XCTAssertEqual(log, ["A"])
    }

    func testAHiddenMenuKeepsNoImages() {
        weak var kept: StatusItemFixture?
        let menu = PlatformStatusItemMenu(slot: PlatformStatusItemSlot { StatusItemFixture() }) {
            let image = StatusItemFixture()
            kept = image
            return PlatformStatusMenu(call: [PlatformStatusMenuRow("Mute", image: image) {}])
        }
        menu.show(true)
        XCTAssertEqual(menu.item?.onMenuOpen?().count, 1)
        XCTAssertNotNil(kept)
        menu.show(false)
        XCTAssertNil(kept)
    }
}
