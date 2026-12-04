import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class PremiumShowStatusFlowTests: XCTestCase {
    private func make(readTime: Bool, strings: [String: String] = [:], record: @escaping (String) -> Void) throws -> LoomRuntime {
        var directory = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { directory.deleteLastPathComponent() }
        let source = try String(contentsOf: directory.appendingPathComponent("PremiumUI/Sources/PremiumUI/Loom/premium.privacy_upsell.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("premiumPrivacy.update") { args, _ in record(args[0].isTruthy ? "read" : "lastSeen") }
        libraries.implementAction("premiumPrivacy.subscribe") { _, _ in record("subscribe") }
        libraries.implementAction("ui.done") { _, _ in record("close") }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "Premium.ShowStatus.ShowYourLastSeen")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: strings), libraries: libraries, trust: .app)
        runtime.set("readTime", .bool(readTime))
        runtime.set("peer", .record(["kind": .string("user"), "firstName": .string("Ada")]))
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime, where match: (Element) -> Bool) -> [Element] {
        var result: [Element] = []
        func visit(_ element: Element) {
            if match(element) { result.append(element) }
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return result
    }

    private func tap(_ id: String, runtime: LoomRuntime) throws {
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            for child in element.children {
                if let found = find(child) { return found }
            }
            return nil
        }
        let button = try XCTUnwrap(find(runtime.root))
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
    }

    func testPrivacyUsesTheCorrectSettingAndClosesOnce() throws {
        for readTime in [false, true] {
            var calls: [String] = []
            let runtime = try make(readTime: readTime) { calls.append($0) }
            try tap("privacy", runtime: runtime)
            try tap("premium", runtime: runtime)
            XCTAssertEqual(calls, [readTime ? "read" : "lastSeen", "close"])
        }
    }

    func testPrivacyCompletionResolvesTheNoticeForTheSubmittedMode() throws {
        let runtime = try make(readTime: false, strings: [
            "Premium.ShowStatus.Success.LastSeen": "Last Seen shared",
            "Premium.ShowStatus.Success.ReadTime": "Read time shared",
        ]) { _ in }
        for (read, expected) in [(true, "Read time shared"), (false, "Last Seen shared")] {
            XCTAssertTrue(runtime.handle("privacyUpdated", [.bool(read)]))
            XCTAssertEqual(runtime.value(of: "successNotice"), .string(expected))
        }
    }

    func testSubscribeUsesBoardingAndClosesWithoutChangingPrivacy() throws {
        var calls: [String] = []
        let runtime = try make(readTime: true) { calls.append($0) }
        try tap("premium", runtime: runtime)
        try tap("privacy", runtime: runtime)
        XCTAssertEqual(calls, ["subscribe", "close"])
    }

    func testStatusAndReadModesMatchLegacyKeysAndOrder() throws {
        let strings = [
            "Premium.ShowStatus.ShowYourLastSeen.Info": "ShowYourLastSeen.Info:%@",
            "Premium.ShowStatus.ShowYourReadDate.Info": "ShowYourReadDate.Info:%@",
            "Premium.ShowStatus.UpgradeToPremium.LastSeen.Info": "UpgradeToPremium.LastSeen.Info:%@",
            "Premium.ShowStatus.UpgradeToPremium.Read.Info": "UpgradeToPremium.Read.Info:%@",
        ]
        let status = try make(readTime: false, strings: strings) { _ in }
        XCTAssertEqual(elements(status) { $0.kind == .media }.map(\.style.image), ["lottie:show_status_profile:tint:loop"])
        XCTAssertEqual(elements(status) { $0.kind == .text }.map(\.style.text), [
            "ShowYourLastSeen.Info:Ada",
            "Premium.ShowStatus.ShowMyStatus",
            "Premium.ShowStatus.Or",
            "Premium.ShowStatus.UpgradeToPremium",
            "UpgradeToPremium.LastSeen.Info:Ada",
            "Premium.ShowStatus.Subscribe",
        ])

        let read = try make(readTime: true, strings: strings) { _ in }
        XCTAssertEqual(elements(read) { $0.kind == .media }.map(\.style.image), ["lottie:show_status_read:tint:loop"])
        XCTAssertEqual(elements(read) { $0.kind == .text }.map(\.style.text), [
            "ShowYourReadDate.Info:Ada",
            "Premium.ShowStatus.ShowMyReadTime",
            "Premium.ShowStatus.Or",
            "Premium.ShowStatus.UpgradeToPremium",
            "UpgradeToPremium.Read.Info:Ada",
            "Premium.ShowStatus.Subscribe",
        ])
    }
}
