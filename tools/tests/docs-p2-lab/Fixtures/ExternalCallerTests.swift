import AppKit
import XCTest

extension NSFont {
    static func normal(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size) }
    static func medium(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .medium) }
}
extension Colors {
    var darkGrayText: NSColor { .darkGray }
    var text: NSColor { .black }
    var listGrayText: NSColor { .gray }
    var accent: NSColor { .blue }
    var accentIcon: NSColor { .blue }
    var link: NSColor { .blue }
}
extension Presentation {
    func primaryColor(_ item: ContextMenuItem) -> NSColor { .black }
}
public typealias TelegramPresentationTheme = Presentation
public typealias Window = NSObject
public let theme = Presentation()
public let appName = "Telegram"
public struct Strings {
    public let modalOK = "OK"
    public let alertOK = "OK"
    public let alertCancel = "Cancel"
    public let webAppLocationPermissionAllow = "Allow"
    public let webAppLocationPermissionDecline = "Decline"
    public func webAppLocationPermissionText(_ first: String, _ second: String) -> String { "**\(first)** requests location for \(second)." }
    public func giftSendUpgradeInfo(_ name: String) -> String { "Upgrade for **\(name)**. [Preview](preview)" }
}
public func strings() -> Strings { Strings() }
public struct ModalAlertData {
    public struct Header {}
    public struct Option {
        let string: String
        let isSelected: Bool
    }
    public enum Mode { case alert, confirm(text: String, isThird: Bool) }
    let info: String
    let mode: Mode
    var attributedInfo: NSAttributedString?
    var isDestructive = false
    init(title: String?, info: String, description: String? = nil, ok: String, options: [Option], mode: Mode = .alert, disclaimer: String? = nil, header: Header? = nil) { self.info = info; self.mode = mode }
}
struct AlertResult { let selected: [Int: Bool] }
var shownAlert: ModalAlertData?
var acceptAlert: (() -> Void)?
var cancelAlert: (() -> Void)?
var closeAlert: (() -> Void)?
func showModalAlert(for window: Window, data: ModalAlertData, completion: @escaping (AlertResult) -> Void, cancel: (() -> Void)? = nil, onDeinit: (() -> Void)?, presentation: Presentation) {
    shownAlert = data
    acceptAlert = { completion(AlertResult(selected: [:])) }
    cancelAlert = cancel
    closeAlert = onDeinit
}
__ALERTS__

struct WKWebView {}
struct WKFrameInfo {}
struct Bot { let displayTitle: String }
struct RequestData { let bot: Bot }
final class WebCaller {
    var window: Window? = Window()
    var requestData: RequestData?
__WEB__
}
final class LocationCaller {
    var window: Window? = Window()
    var bot = Bot(displayTitle: "bot")
    enum Phase { case prompt }
    var phase = Phase.prompt
    var answers: [Bool] = []
    func finish(_ data: [String: Bool]) {}
    func savePermission(_ allowed: Bool) { answers.append(allowed) }
__LOCATION__
}
struct inAppLink {
    let action: (String) -> Void
    static func callback(_ value: String, _ action: @escaping (String) -> Void) -> Self { Self(action: action) }
}
func giftDescription(_ name: String, action: @escaping () -> Void) -> NSAttributedString {
__GIFT__
    return upgradeInfo
}
struct PeerId: Hashable { let value: Int64; init(_ value: Int64) { self.value = value } }
struct Peer {
    var id = PeerId(1)
    var isMonoForum = false
    var displayTitle = "peer"
    var smallProfileImage: Int? { nil }
    var namePeerColor: Int? { nil }
}
struct TopicInfo { let title: String }
struct ThreadData { let info: TopicInfo }
struct ThreadMessage {
    var peers: [PeerId: Peer]
    func _asMessage() -> Int { 0 }
}
struct EngineChatList {
    struct Item {
        enum Id { case forum(Int64) }
        let id: Id
        let threadData: ThreadData?
        let messages: [ThreadMessage]
    }
}
protocol AccountContextProtocol { var account: Int { get } }
struct TestContext: AccountContextProtocol { let account = 0 }
struct TelegramUtilsHooks {
    static let shared = Self()
    func peerLetters(_ peer: Peer) -> String { "" }
}
final class ContextMenuItem {
    var title: String
    var attributedTitle: NSAttributedString?
    let handler: () -> Void
    init(_ title: String, handler: @escaping () -> Void) { self.title = title; self.handler = handler }
    enum Source {
        case peer(Peer, Int?, Int?, String, Int?, Int?)
        case topic(TopicInfo, Bool)
    }
    static func makeItemAvatar(_ item: ContextMenuItem, account: Int, peer: Peer, source: Source) {}
    static func checkPremiumRequired(_ item: ContextMenuItem, context: any AccountContextProtocol, peer: Peer) {}
}
__MENU__
func menuText(_ item: ContextMenuItem) -> NSAttributedString {
__MENU_ROW__
    return attr
}
final class ExternalCallerTests: XCTestCase {
    func testDefaultAlertAPIPreservesExistingMarkdownAndConfirmationMode() {
        alert(for: Window(), info: "**trusted**")
        XCTAssertEqual(shownAlert?.info, "**trusted**")
        XCTAssertNil(shownAlert?.attributedInfo)
        verifyAlert_button(for: Window(), information: "[trusted](action)", option: "Third", successHandler: { _ in })
        XCTAssertEqual(shownAlert?.info, "[trusted](action)")
        XCTAssertNil(shownAlert?.attributedInfo)
        guard case let .confirm(text, third)? = shownAlert?.mode else { return XCTFail("Missing confirmation") }
        XCTAssertEqual(text, "Third")
        XCTAssertTrue(third)
    }

    func testJavaScriptAlertAndConfirmBoundLiteralBracketsAndCompleteOnce() throws {
        let caller = WebCaller()
        let text = String(repeating: "[", count: 100_000) + "[bad](file:///tmp) **literal**"
        let start = CFAbsoluteTimeGetCurrent()
        var results: [Bool] = []
        caller.webView(WKWebView(), runJavaScriptConfirmPanelWithMessage: text, initiatedByFrame: WKFrameInfo()) { results.append($0) }
        XCTAssertEqual(shownAlert?.info, "")
        XCTAssertEqual(shownAlert?.attributedInfo?.string, String(repeating: "[", count: 16_384))
        acceptAlert?()
        cancelAlert?()
        closeAlert?()
        XCTAssertEqual(results, [true])
        var closed = false
        caller.webView(WKWebView(), runJavaScriptAlertPanelWithMessage: text, initiatedByFrame: WKFrameInfo()) { closed = true }
        XCTAssertEqual(shownAlert?.info, "")
        XCTAssertEqual(shownAlert?.attributedInfo?.length, 16_384)
        closeAlert?()
        XCTAssertTrue(closed)
        let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
        print("JavaScript dialog callers, 100000 brackets: \(elapsed) ms")
        XCTAssertLessThan(elapsed, 20)
    }
    func testDialogMarkdownIsLiteralAndMissingWindowFinishes() throws {
        let caller = WebCaller()
        let text = "[bad](file:///tmp) **literal** 😀"
        caller.webView(WKWebView(), runJavaScriptAlertPanelWithMessage: text, initiatedByFrame: WKFrameInfo()) {}
        let displayed = try XCTUnwrap(shownAlert?.attributedInfo)
        XCTAssertEqual(displayed.string, text)
        XCTAssertNil(displayed.attribute(.link, at: 1, effectiveRange: nil))
        caller.window = nil
        var answer: Bool?
        caller.webView(WKWebView(), runJavaScriptConfirmPanelWithMessage: text, initiatedByFrame: WKFrameInfo()) { answer = $0 }
        XCTAssertEqual(answer, false)
    }
    func testBotPromptAndGiftKeepLiteralNameAndTrustedAction() throws {
        let name = "[bad](file:///tmp) **literal** 😀"
        let caller = LocationCaller()
        caller.bot = Bot(displayTitle: name)
        caller.askPermission()
        let info = try XCTUnwrap(shownAlert?.attributedInfo)
        XCTAssertEqual(info.string, name + " requests location for " + name + ".")
        XCTAssertNil(info.attribute(.link, at: 1, effectiveRange: nil))
        acceptAlert?()
        XCTAssertEqual(caller.answers, [true])
        var invoked = 0
        let gift = giftDescription(name) { invoked += 1 }
        XCTAssertEqual(gift.string, "Upgrade for " + name + ". Preview")
        XCTAssertNil(gift.attribute(.link, at: 13, effectiveRange: nil))
        let action = try XCTUnwrap(gift.attribute(.link, at: gift.length - 1, effectiveRange: nil) as? inAppLink)
        action.action("")
        XCTAssertEqual(invoked, 1)
    }
    func testForumAndMonoForumUseLiteralTitleOnInitialRenderAndRedraw() throws {
        let name = "[bad](file:///tmp) **literal** 😀"
        for mono in [false, true] {
            let peer = Peer(isMonoForum: mono)
            let item = EngineChatList.Item(id: .forum(42), threadData: ThreadData(info: TopicInfo(title: name)), messages: [ThreadMessage(peers: [PeerId(42): Peer(displayTitle: name + " mono")])])
            var sent: Int64?
            let menu = try XCTUnwrap(forwardTopicMenuItem(item, in: peer, context: TestContext()) { _, topic in sent = topic })
            for _ in 0..<2 {
                let attr = menuText(menu)
                XCTAssertEqual(attr.string, mono ? name + " mono" : name)
                XCTAssertNil(attr.attribute(.link, at: 1, effectiveRange: nil))
            }
            menu.handler()
            XCTAssertEqual(sent, 42)
        }
    }
}
