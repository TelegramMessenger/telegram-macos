import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class FragmentCollectibleFlowTests: XCTestCase {
    private final class Flow {
        var calls: [String] = []
        var copied: [String] = []
        var toasts: [String] = []
        var links: [String] = []
        var doneCount = 0
        var publish: ((Value) -> Void)?
    }

    private func makeRuntime(_ flow: Flow, strings: [String: String]? = nil) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("MonetizationUI/Sources/MonetizationUI/Loom/fragment.collectible.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("collectible.info") { args, _, update in
            XCTAssertTrue(args.isEmpty)
            flow.calls.append("subscribe")
            flow.publish = update
            return {
                flow.calls.append("unsubscribe")
                flow.publish = nil
            }
        }
        libraries.implementAction("collectible.copy") { args, _ in
            flow.calls.append("copy")
            flow.copied.append(args.first?.asString ?? "")
        }
        libraries.implementAction("ui.toast") { args, _ in
            flow.calls.append("toast")
            flow.toasts.append(args.first?.asString ?? "")
        }
        libraries.implementAction("ui.done") { args, _ in
            XCTAssertTrue(args.isEmpty)
            flow.calls.append("done")
            flow.doneCount += 1
        }
        libraries.implementAction("navigate.link") { args, _ in
            flow.calls.append("link")
            flow.links.append(args.first?.asString ?? "")
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("CollectibleItemInfo.ButtonOpenInfo"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["width"], .int(340))
        XCTAssertEqual(document.meta["height"], .int(300))
        XCTAssertEqual(document.meta["modalBackground"], .string("card"))
        XCTAssertEqual(document.meta["background"], .string("card"))
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.collectible"))
        XCTAssertEqual(document.meta["ready"], .string("info"))
        XCTAssertNil(document.meta["closeButton"])

        let localization = DefaultEnvironment(strings: strings ?? [
            "CollectibleItemInfo.UsernameTitle": "[%@]() is a collectible username\nthat belongs to",
            "CollectibleItemInfo.PhoneTitle": "[%@]() is a collectible phone number\nthat belongs to",
            "CollectibleItemInfo.UsernameText": "The **@%1$@** username was acquired on\nFragment on %2$@ for %3$@ **%4$@** (~%5$@).\n\n[Copy Link]()",
            "CollectibleItemInfo.PhoneText": "The phone number **%1$@** was acquired on\nFragment on %2$@ for %3$@ **%4$@** (~%5$@).\n\n[Copy Link]()",
            "Share.Link.Copied": "Copied to Clipboard",
            "VoiceOver.Common.Close": "Close",
        ])
        let runtime = LoomRuntime(document: document, environment: localization, libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func collectibleValue(
        kind: String = "username",
        subject: String = "durov",
        formattedPhone: String? = nil,
        date: String = "Oct 27, 2022",
        crypto: String = "1,000",
        fiat: String = "$1,500",
        url: String = "https://fragment.com/username/durov",
        peerTitle: String? = "Pavel Durov"
    ) -> Value {
        .record([
            "ready": .bool(true),
            "kind": .string(kind),
            "subject": .string(subject),
            "formattedPhone": formattedPhone.map(Value.string) ?? .null,
            "date": .string(date),
            "crypto": .string(crypto),
            "fiat": .string(fiat),
            "url": .string(url),
            "peer": peerTitle.map { .record(["title": .string($0), "avatar": .string("collectible:avatar")]) } ?? .null,
        ])
    }

    private func find(_ root: Element, id: String) -> Element? {
        if root.style.id == id { return root }
        for child in root.children {
            if let hit = find(child, id: id) { return hit }
        }
        return nil
    }

    private func all(_ root: Element, where predicate: (Element) -> Bool) -> [Element] {
        var result: [Element] = []
        func visit(_ element: Element) {
            if predicate(element) { result.append(element) }
            for child in element.children { visit(child) }
        }
        visit(root)
        return result
    }

    func testUsernameCollectibleDisplaysContentCopiesAndOpensFragmentOnce() throws {
        let flow = Flow()
        let runtime = try makeRuntime(flow)
        _ = runtime.flush()
        XCTAssertNil(find(runtime.root, id: "collectible"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(flow.calls, ["subscribe"])

        try XCTUnwrap(flow.publish)(collectibleValue())
        _ = runtime.flush()

        let container = try XCTUnwrap(find(runtime.root, id: "collectible"))
        let media = all(container) { $0.kind == .media }
        XCTAssertEqual(media.map { $0.style.image }, ["lottie:fragment:tint"])
        XCTAssertEqual(media.map { $0.style.foreground }, [.token("accentText")])

        let header = try XCTUnwrap(find(container, id: "header"))
        XCTAssertEqual(header.style.text, "[@durov]() is a collectible username\nthat belongs to")

        let peer = try XCTUnwrap(find(container, id: "peer"))
        XCTAssertEqual(all(peer) { $0.kind == .image }.map { $0.style.image }, ["collectible:avatar"])
        XCTAssertEqual(all(peer) { $0.kind == .text }.map { $0.style.text }, ["Pavel Durov"])

        let info = try XCTUnwrap(find(container, id: "info"))
        let spans = try XCTUnwrap(info.style.spans.asList)
        XCTAssertEqual(LoomSpans.plainText(info.style.spans), "The **@durov** username was acquired on\nFragment on Oct 27, 2022 for 🤡 **1,000** (~$1,500).\n\nCopy Link")
        let emojiSpan = try XCTUnwrap(spans.first { $0.recordFields?["emoji"] != nil }?.recordFields)
        XCTAssertEqual(emojiSpan["text"], .string("🤡"))
        XCTAssertEqual(emojiSpan["emoji"], .string("brilliant_static"))
        let linkSpan = try XCTUnwrap(spans.first { $0.recordFields?["link"] != nil }?.recordFields)
        XCTAssertEqual(linkSpan["text"], .string("Copy Link"))
        XCTAssertEqual(linkSpan["size"], .int(14))
        XCTAssertEqual(linkSpan["weight"], .string("medium"))
        XCTAssertEqual(linkSpan["link"], .string("copy"))

        let dismiss = try XCTUnwrap(find(container, id: "dismiss"))
        XCTAssertEqual(dismiss.style.accessibilityLabel, "Close")
        XCTAssertEqual(all(dismiss) { $0.kind == .image }.map { $0.style.image }, ["icon.glassClose"])

        runtime.perform(action: try XCTUnwrap(header.style.onLink), on: header, arguments: [.string("")])
        runtime.perform(action: try XCTUnwrap(info.style.onLink), on: info, arguments: [.string("copy")])
        XCTAssertEqual(flow.copied, ["@durov", "@durov"])
        XCTAssertEqual(flow.toasts, ["Copied to Clipboard", "Copied to Clipboard"])

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(flow.links, ["https://fragment.com/username/durov"])
        XCTAssertEqual(flow.doneCount, 1)
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(true))
    }

    func testPhoneCollectibleAndDismissButton() throws {
        let flow = Flow()
        let runtime = try makeRuntime(flow)
        try XCTUnwrap(flow.publish)(collectibleValue(
            kind: "phoneNumber",
            subject: "88801234567",
            formattedPhone: "+888 0123 4567",
            date: "Dec 1, 2022",
            crypto: "50",
            fiat: "$75",
            url: "https://fragment.com/number/88801234567",
            peerTitle: "Alice"
        ))
        _ = runtime.flush()

        let header = try XCTUnwrap(find(runtime.root, id: "header"))
        XCTAssertEqual(header.style.text, "[+888 0123 4567]() is a collectible phone number\nthat belongs to")

        let info = try XCTUnwrap(find(runtime.root, id: "info"))
        XCTAssertEqual(LoomSpans.plainText(info.style.spans), "The phone number **+888 0123 4567** was acquired on\nFragment on Dec 1, 2022 for 🤡 **50** (~$75).\n\nCopy Link")

        runtime.perform(action: try XCTUnwrap(header.style.onLink), on: header, arguments: [.string("")])
        XCTAssertEqual(flow.copied, ["+888 0123 4567"])
        XCTAssertEqual(flow.toasts, ["Copied to Clipboard"])

        let dismiss = try XCTUnwrap(find(runtime.root, id: "dismiss"))
        runtime.perform(action: try XCTUnwrap(dismiss.style.onTap), on: dismiss)
        XCTAssertEqual(flow.doneCount, 1)
        XCTAssertTrue(flow.links.isEmpty)
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(false))
    }

    func testLocalizedSpanOrderingAndMissingPeerOrEmptyUrl() throws {
        let flow = Flow()
        let runtime = try makeRuntime(flow, strings: [
            "CollectibleItemInfo.UsernameTitle": "[%@]() title",
            "CollectibleItemInfo.UsernameText": "[Copy Link]() [note] **@%1$@** %2$@ %3$@ **%4$@** (%5$@)",
            "Share.Link.Copied": "Copied",
            "VoiceOver.Common.Close": "Close",
        ])
        try XCTUnwrap(flow.publish)(collectibleValue())
        _ = runtime.flush()

        let info = try XCTUnwrap(find(runtime.root, id: "info"))
        let spans = try XCTUnwrap(info.style.spans.asList)
        XCTAssertEqual(LoomSpans.plainText(info.style.spans), "Copy Link [note] **@durov** Oct 27, 2022 🤡 **1,000** ($1,500)")
        XCTAssertEqual(spans.first?.recordFields?["link"], .string("copy"))
        XCTAssertEqual(spans.first?.recordFields?["size"], .int(14))
        XCTAssertEqual(spans.first?.recordFields?["weight"], .string("medium"))
        XCTAssertTrue(spans.contains { $0.recordFields?["emoji"] == .string("brilliant_static") })

        try XCTUnwrap(flow.publish)(collectibleValue(url: "", peerTitle: nil))
        _ = runtime.flush()
        XCTAssertNil(find(runtime.root, id: "collectible"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(flow.links.isEmpty)
        XCTAssertEqual(flow.doneCount, 1)

        runtime.stopSources()
        XCTAssertEqual(flow.calls.last, "unsubscribe")
    }

    func testCopyUsesThePhoneFallbackAndPreservesEmptyAndRTLSubjects() throws {
        let flow = Flow()
        let runtime = try makeRuntime(flow)
        let publish = try XCTUnwrap(flow.publish)
        let values = [
            collectibleValue(kind: "phoneNumber", subject: "88801234567"),
            collectibleValue(kind: "phoneNumber", subject: "88801234567", formattedPhone: ""),
            collectibleValue(subject: "اسم_المستخدم", peerTitle: "اسم طويل لصاحب اسم المستخدم"),
            collectibleValue(subject: ""),
        ]
        for value in values {
            publish(value)
            _ = runtime.flush()
            let info = try XCTUnwrap(find(runtime.root, id: "info"))
            runtime.perform(action: try XCTUnwrap(info.style.onLink), on: info, arguments: [.string("copy")])
        }
        XCTAssertEqual(flow.copied, ["88801234567", "@اسم_المستخدم", "@"])
        XCTAssertEqual(flow.toasts, Array(repeating: "Copied to Clipboard", count: 3))
    }
}

private extension Value {
    var recordFields: [String: Value]? {
        if case let .record(r) = self { return r.dictionary }
        return nil
    }
}
