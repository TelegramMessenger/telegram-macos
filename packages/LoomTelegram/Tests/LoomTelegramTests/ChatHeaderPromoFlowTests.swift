import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderPromoFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The proxy sponsor / PSA title and text (legacy ChatAccessoryView + ChatSponsoredModel, hosted) start at x 20, as wide as the panel minus 70",
        "A click on the panel shows the proxy sponsor alert (Proxy Settings) or the PSA alert with its Learn More link",
        "The cross sits 10 pt from the trailing edge and hides the promo (FastSettings.removePromoTitle, initial action cleared; dismiss)",
    ]

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.style.id == id { found = element }
        }
        return found
    }

    private final class Calls {
        var taps: [String] = []
    }

    func testOpenAndDismiss() throws {
        let calls = Calls()
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.promo.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(.record(["dismissWidth": .double(16), "dismissY": .double(10), "label": .string("Proxy Sponsor")]))
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in calls.taps.append(chatHeaderActionDescription(action, arguments)) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(380))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(runtime.root, in: CGSize(width: 380, height: 36))
        var content: Element?
        runtime.root.forEachDescendant { if $0.kind == .media, $0.style.image == "promo:content" { content = $0 } }
        let media = try XCTUnwrap(content)
        XCTAssertEqual(media.frame.minX, 20, legacyBehaviors[0])
        XCTAssertEqual(media.frame.width, 310, legacyBehaviors[0])
        let open = try XCTUnwrap(element("open", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(open.style.onTap), on: open)
        _ = runtime.flush()
        let dismiss = try XCTUnwrap(element("dismiss", in: runtime.root))
        XCTAssertEqual(dismiss.frame.minX, 380 - 10 - 16, legacyBehaviors[2])
        runtime.perform(action: try XCTUnwrap(dismiss.style.onTap), on: dismiss)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["openPromo", "dismissPromo"], legacyBehaviors[1])

        let longText = "تنبيه للقناة والمشتركين عند فتح الرسائل أو مشاركة المنشورات عبر الأجهزة المتصلة"
        for (title, text, label) in [
            ("", "", ""),
            ("Proxy Sponsor", "", "Proxy Sponsor"),
            ("", "A sponsor message", "A sponsor message"),
            ("Proxy Sponsor", "This channel is shown by your proxy server", "Proxy Sponsor. This channel is shown by your proxy server"),
            ("Public Service Announcement", "psa.chat.text", "Public Service Announcement. psa.chat.text"),
            ("تنبيه", longText, "تنبيه. " + longText),
        ] {
            runtime.set("panel", .record(["title": .string(title), "text": .string(text), "headerHeight": .int(16)]))
            _ = runtime.flush()
            XCTAssertEqual(element("open", in: runtime.root)?.style.accessibilityLabel, label)
        }
    }
}
