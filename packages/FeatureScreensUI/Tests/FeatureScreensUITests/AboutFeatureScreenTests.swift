import AppAnalytics
import AppKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TelegramContext
import XCTest
@testable import FeatureScreensUI

final class AboutFeatureScreenTests: XCTestCase {
    private let environment = LoomUIEnvironment {
        var context = LoomUIContext(theme: .light, localize: { $0 })
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let owner: (LoomCall) -> LoomScreenController? = { ($0.origin as? NSView).flatMap(LoomScreenController.owner(of:)) }
        libraries.implementAction("ui.done") { args, call in owner(call)?.finish(args.first ?? .null) }
        libraries.implementAction("ui.publish") { args, call in owner(call)?.onPublish?(args.first ?? .null) }
        context.libraries = libraries
        return context
    }

    override func setUp() {
        super.setUp()
        FeatureScreensTestTheme.install()
        FeatureLoomScreens.register()
    }

    override func tearDown() {
        AppActions.unregister(.aboutFeatureOpenLink)
        super.tearDown()
    }

    private func open(_ kind: String, premium: Bool = false, onResult: @escaping (Value) -> Void = { _ in }) throws -> LoomScreenController {
        let context = FeatureTestAccountContext()
        context.premium = premium
        let presented = LoomScreens.controller("about.feature", environment: environment, account: context, state: ["kind": .string(kind)],
                                               native: ["analyticsContext": Analytics.shared.unresolvedContext()], onResult: onResult)
        let screen = try XCTUnwrap((presented as? LoomScreenModal)?.screen)
        _ = screen.view
        return screen
    }

    func testKindAndPremiumArriveThroughTheRegisteredScreen() throws {
        for premium in [false, true] {
            let screen = try open("sharing", premium: premium)
            XCTAssertEqual(screen.loomView?.runtime.value(of: "kind"), .string("sharing"))
            XCTAssertEqual(screen.loomView?.runtime.value(of: "premium"), .bool(premium))
        }
    }

    func testOnlyPremiumConfirmationIsDelivered() throws {
        var results: [Value] = []
        let premium = try open("sharing", premium: true) { results.append($0) }
        XCTAssertTrue(premium.handle("primary"))
        XCTAssertEqual(results, [.bool(true)])

        results = []
        let dismissed = try open("sharing", premium: true) { results.append($0) }
        XCTAssertTrue(dismissed.handle("key", [.string("return")]))
        XCTAssertFalse(results.contains(.bool(true)))
    }

    func testHandledLinkDismissesTheSheetOnce() throws {
        var links: [String] = [], handled = false
        AppActions.register(.aboutFeatureOpenLink) { _, input in
            links.append(input.0)
            return handled
        }
        var results: [Value] = []
        let screen = try open("cocoon") { results.append($0) }
        let publish = try XCTUnwrap(screen.onPublish)

        publish(.string("https://example.com/cocoon"))
        XCTAssertEqual(results, [])

        handled = true
        publish(.string("https://t.me/cocoon"))
        XCTAssertEqual(links, ["https://example.com/cocoon", "https://t.me/cocoon"])
        XCTAssertEqual(results.count, 1)
        XCTAssertNotEqual(results.first, .bool(true))
    }
}
