import os
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[3]
def block(source, marker):
    start = source.index(marker)
    opening = source.index('{', start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]
profile = (root/'packages/PeerInfoUI/Sources/PeerInfoUI/UserInfoEntries.swift').read_text()
html = (root/'packages/HTMLBubbles/Sources/HTMLBubbles/HTMLBubbleState.swift').read_text()
profile_test = (root/'packages/PeerInfoUI/Tests/PeerInfoUITests/BotProfileWidgetPolicyTests.swift').read_text()
html_test = (root/'packages/HTMLBubbles/Tests/HTMLBubblesTests/WidgetDataTests.swift').read_text()
package = Path(tempfile.mkdtemp(prefix='lockdown-web-policy-'))
(package/'Sources/LockdownWebPolicyHarness').mkdir(parents=True)
(package/'Tests/LockdownWebPolicyTests').mkdir(parents=True)
(package/'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "LockdownWebPolicy", platforms: [.macOS(.v12)], dependencies: [.package(path: "%s/packages/LockdownMode")], targets: [.target(name: "LockdownWebPolicyHarness", dependencies: [.product(name: "LockdownMode", package: "LockdownMode")]), .testTarget(name: "LockdownWebPolicyTests", dependencies: ["LockdownWebPolicyHarness", .product(name: "LockdownMode", package: "LockdownMode")])])
''' % root)
adapters = '''import Foundation
import LockdownMode
class PeerInfoState { init() {} }
struct UserInfoEditingState: Equatable {}
struct PeerInfoUpdatingPhotoState: Equatable {}
enum AgentConnectionsState: Equatable { case unavailable; case available }
'''
(package/'Sources/LockdownWebPolicyHarness/Profile.swift').write_text(adapters + block(profile, 'final class UserInfoState : PeerInfoState'))
regex = next(line for line in html.splitlines() if 'private static let widgetRegex =' in line)
html_adapters = '''import Foundation
import LockdownMode
final class Prepared { var discarded = false; func discard() { discarded = true } }
final class Slot { var drops = 0; var live = true; var updates = 0; var drop: (() -> Void)?; init() { drop = { [weak self] in self?.drops += 1 } }; func markLive(_ value: Bool) { live = value }; func setNeedsUpdate() { updates += 1 } }
final class Bubble { let slot = Slot(); var cleared = false; func clearSnapshot() { cleared = true } }
enum HTMLWidgetStore { static func crashCount(_ key: String) -> Int { 0 }; static let crashLimit = 3 }
final class HTMLBubbleState {
    var isWidgetMessage = false
    var isProfilePage = false
    var widgetPreview = false
    let isWidget: Bool
    var widgetCrashKey: String? { nil }
    let lock = NSLock()
    var twidgetPrepared: (value: Prepared)?
    var twidgetLayouts: [String: Int] = [:]
    var version = 0
    var twidgetBubble: Bubble? = Bubble()
    var remoteDropped = false
    var notifications = 0
    private var lockdownObserver: NSObjectProtocol?
    init(html: String, outgoing: Bool) {
        isWidget = Self.isWidget(html)
        lockdownObserver = NotificationCenter.default.addObserver(forName: LockdownMode.changed, object: nil, queue: .main) { [weak self] _ in
            self?.lockdownPolicyChanged()
        }
    }
    deinit { if let lockdownObserver { NotificationCenter.default.removeObserver(lockdownObserver) } }
    func dropRemotePrepared() { remoteDropped = true }
    func notify() { notifications += 1 }
'''
html_adapters = html_adapters.replace('var twidgetPrepared: (value: Prepared)?','struct PreparedEntry { let value: Prepared }; var twidgetPrepared: PreparedEntry?')
(package/'Sources/LockdownWebPolicyHarness/HTML.swift').write_text(html_adapters + regex + '\n' + block(html, '    public static func isWidget(') + '\n' + block(html, '    var widgetStopped: Bool') + '\n' + block(html, '    private func lockdownPolicyChanged()') + '\n}\n')
widget = (root/'packages/ChatUI/Sources/ChatUI/ChatHTMLRowItem.swift').read_text()
authorization = (root/'packages/LockdownDialogs/Sources/LockdownDialogs/LockdownCategoryAuthorization.swift').read_text()
widget_adapters = r'''import Foundation
import LockdownMode
public final class Window {}
final class WidgetContext { let window = Window() }
enum HTMLWidgetLinkPrompt { static var isShown = false }
enum L {
    enum inAppLinks {
        static let confirmOpenExternalHeader = "Open Link"
        static let confirmOpenExternalOK = "Open"
        static func confirmOpenExternalNew(_ url: String) -> String { url }
    }
    enum modal {
        static let cancel = "Cancel"
    }
}
enum WidgetPromptSpy {
    static var ordinaryCount = 0
    static var dragCount = 0
    static var blockedCount = 0
    static var dragAnswer: ((Bool) -> Void)?
    static var ordinarySuccess: (() -> Void)?
    static var ordinaryCancel: (() -> Void)?
    static func reset() {
        ordinaryCount = 0
        dragCount = 0
        blockedCount = 0
        dragAnswer = nil
        ordinarySuccess = nil
        ordinaryCancel = nil
        HTMLWidgetLinkPrompt.isShown = false
    }
}
func confirmLockdownAction(for window: Window, title: String, information: String, action: String, completion: @escaping (Bool) -> Void) {
    WidgetPromptSpy.dragCount += 1
    WidgetPromptSpy.dragAnswer = completion
}
func alert(for window: Window, info: String) { WidgetPromptSpy.blockedCount += 1 }
func verifyAlert_button(for window: Window, header: String, information: String, ok: String, cancel: String, successHandler: @escaping (Int) -> Void, cancelHandler: @escaping () -> Void, onDeinit: @escaping () -> Void) {
    WidgetPromptSpy.ordinaryCount += 1
    WidgetPromptSpy.ordinarySuccess = { successHandler(1) }
    WidgetPromptSpy.ordinaryCancel = cancelHandler
}
'''
widget_adapters += block(authorization, 'public func confirmLockdownCategory(') + "\n"
widget_adapters += """final class WidgetLinkHost {
    let context = WidgetContext()
    var opened = 0
    func open() { confirmWidgetLink(URL(string: "https://example.com")!) { self.opened += 1 } }
"""
widget_adapters += block(widget, '    private func confirmWidgetLink(') + "\n}\n"
(package/'Sources/LockdownWebPolicyHarness/WidgetLink.swift').write_text(widget_adapters)
widget_tests = r'''import XCTest
@testable import LockdownMode
@testable import LockdownWebPolicyHarness
final class WidgetLinkTests: XCTestCase {
    private func withRule(_ rule: LockdownMode.Rule, test: (WidgetLinkHost) -> Void) {
        let suite = "WidgetLinkTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previous = LockdownMode.defaults
        LockdownMode.defaults = defaults
        WidgetPromptSpy.reset()
        defer {
            WidgetPromptSpy.reset()
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = previous
        }
        LockdownMode.isEnabled = true
        LockdownMode.setRule(rule, for: .links)
        test(WidgetLinkHost())
    }

    func testNeverDoesNotOpenOrPresentAnOrdinaryOrDragPrompt() {
        withRule(.never) { host in
            host.open()
            XCTAssertEqual(host.opened, 0)
            XCTAssertEqual(WidgetPromptSpy.ordinaryCount, 0)
            XCTAssertEqual(WidgetPromptSpy.dragCount, 0)
            XCTAssertEqual(WidgetPromptSpy.blockedCount, 1)
            XCTAssertFalse(HTMLWidgetLinkPrompt.isShown)
        }
    }

    func testDefaultAskKeepsButtonConfirmationAndHonorsCancel() {
        withRule(.ask) { host in
            host.open()
            XCTAssertEqual(WidgetPromptSpy.ordinaryCount, 1)
            XCTAssertEqual(WidgetPromptSpy.dragCount, 0)
            XCTAssertEqual(host.opened, 0)
            WidgetPromptSpy.ordinaryCancel?()
            XCTAssertEqual(host.opened, 0)
            XCTAssertFalse(HTMLWidgetLinkPrompt.isShown)
        }
    }

    func testDefaultAskOpensAfterButtonConfirmation() {
        withRule(.ask) { host in
            host.open()
            XCTAssertEqual(host.opened, 0)
            WidgetPromptSpy.ordinarySuccess?()
            XCTAssertEqual(host.opened, 1)
            XCTAssertFalse(HTMLWidgetLinkPrompt.isShown)
        }
    }

    func testNeverChosenDuringDefaultButtonPreventsPendingOpen() {
        withRule(.ask) { host in
            host.open()
            LockdownMode.setRule(.never, for: .links)
            WidgetPromptSpy.ordinarySuccess?()
            XCTAssertEqual(host.opened, 0)
            XCTAssertEqual(WidgetPromptSpy.ordinaryCount, 1)
            XCTAssertFalse(HTMLWidgetLinkPrompt.isShown)
        }
    }

    func testAllowRetainsTheOrdinaryConfirmation() {
        withRule(.allow) { host in
            host.open()
            XCTAssertEqual(WidgetPromptSpy.ordinaryCount, 1)
            XCTAssertEqual(WidgetPromptSpy.dragCount, 0)
            XCTAssertEqual(host.opened, 0)
            WidgetPromptSpy.ordinarySuccess?()
            XCTAssertEqual(host.opened, 1)
            XCTAssertFalse(HTMLWidgetLinkPrompt.isShown)
        }
    }

    func testNeverChosenDuringOrdinaryConfirmationPreventsThePendingOpen() {
        withRule(.allow) { host in
            host.open()
            LockdownMode.setRule(.never, for: .links)
            WidgetPromptSpy.ordinarySuccess?()
            XCTAssertEqual(host.opened, 0)
            XCTAssertEqual(WidgetPromptSpy.blockedCount, 1)
            XCTAssertFalse(HTMLWidgetLinkPrompt.isShown)
        }
    }
}
'''
(package/'Tests/LockdownWebPolicyTests/WidgetLinkTests.swift').write_text(widget_tests)
payment = (root/'packages/PaymentsUI/Sources/PaymentsUI/PaymentWebInteractionController.swift').read_text() + (root/'packages/PaymentsUI/Sources/PaymentsUI/PaymentWebLoomLibrary.swift').read_text()
payment_adapters = r'''import Foundation
import LockdownMode
struct BotCheckoutPaymentWebToken { let title: String; let data: String; let saveOnServer: Bool }
struct WKScriptMessage {
    struct Frame { var isMainFrame = true }
    let body: Any
    var frameInfo = Frame()
}
final class WKWebView {}
enum WKNavigationActionPolicy { case allow; case cancel }
struct WKNavigationAction {
    enum NavigationType { case other; case linkActivated }
    let request: URLRequest
    var navigationType: NavigationType = .other
    init(url: String) { request = URLRequest(url: URL(string: url)!) }
}
struct PaymentPresentation { func end() {} }
struct PaymentAnalyticsContext { func beginPresentation() -> PaymentPresentation { PaymentPresentation() } }
enum Analytics {
    static let shared = PaymentAnalyticsContext()
}
extension PaymentAnalyticsContext { func unresolvedContext() -> PaymentAnalyticsContext { self } }
struct PaymentsHooks {
    static let shared = PaymentsHooks()
    func meUrlHost() -> String { "t.me" }
}
'''
payment_adapters += block(payment, 'public enum PaymentWebInteractionIntent').replace('public enum', 'enum') + '\n'
payment_adapters += '''final class PaymentCallbackHost {
    let intent: PaymentWebInteractionIntent
    var completed = false
    var closed = 0
    let window: Window? = Window()
    var analyticsContext: PaymentAnalyticsContext?
    init(intent: PaymentWebInteractionIntent) { self.intent = intent }
    func close() { closed += 1 }
    func submit(_ message: WKScriptMessage) { handleScriptMessage(message) }
'''
payment_adapters += block(payment, '    private func handleScriptMessage(') + '\n'
payment_adapters += block(payment, '    func webView(_ webView: WKWebView, decidePolicyFor') + '\n}\n'
(package/'Sources/LockdownWebPolicyHarness/Payment.swift').write_text(payment_adapters)
(package/'Tests/LockdownWebPolicyTests/PaymentCallbackTests.swift').write_text((root/'tools/tests/lockdown-web/PaymentCallbackTests.swift').read_text())
tests = '''import XCTest
@testable import LockdownMode
@testable import LockdownWebPolicyHarness
final class WebPolicyTests: XCTestCase {
'''
tests += block(profile_test, '    func testRestrictedMiniAppsStartOnNativeInfoBeforeCreatingAProfileWidget()') + '\n'
tests += block(html_test, '    func testNeverStopsMessageProfilePreviewAndHTMLWidgetHosts()') + '\n'
tests += '''
func testPolicyNotificationDropsAnExistingWidgetHostAndPreparedJobs() {
    let suite = "WebPolicyTests-\\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    LockdownMode.defaults = defaults
    defer { defaults.removePersistentDomain(forName: suite); LockdownMode.defaults = .standard }
    let state = HTMLBubbleState(html: "<div class='widget'>Live</div>", outgoing: false)
    let prepared = Prepared()
    state.twidgetPrepared = HTMLBubbleState.PreparedEntry(value: prepared)
    state.twidgetLayouts["cached"] = 123
    LockdownMode.isEnabled = true
    LockdownMode.setRule(.never, for: .miniApps)
    XCTAssertTrue(prepared.discarded)
    XCTAssertNil(state.twidgetPrepared)
    XCTAssertTrue(state.twidgetLayouts.isEmpty)
    XCTAssertTrue(state.remoteDropped)
    XCTAssertEqual(state.twidgetBubble?.slot.drops, 1)
    XCTAssertEqual(state.twidgetBubble?.slot.live, false)
    XCTAssertEqual(state.twidgetBubble?.cleared, true)
    LockdownMode.setRule(.allow, for: .miniApps)
    XCTAssertFalse(state.widgetStopped)
}
}
'''
(package/'Tests/LockdownWebPolicyTests/Tests.swift').write_text(tests)
env = dict(os.environ)
env['CLANG_MODULE_CACHE_PATH'] = str(package/'ModuleCache')
env['SWIFTPM_MODULECACHE_OVERRIDE'] = str(package/'ModuleCache')
print('Harness:', package, flush=True)
subprocess.run(['swift','test','--package-path',str(package),'--disable-sandbox','--jobs','4'],env=env,check=True)
