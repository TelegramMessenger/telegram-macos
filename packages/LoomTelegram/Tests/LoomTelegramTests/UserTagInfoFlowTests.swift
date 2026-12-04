import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class UserTagInfoFlowTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(70, maxWidth), height: 14)
        }

        func imageSize(_ element: Element) -> CGSize {
            switch element.style.image {
            case "icon.userTag": return CGSize(width: 100, height: 100)
            case "icon.glassClose": return CGSize(width: 16, height: 16)
            default: return CGSize(width: 150, height: 72)
            }
        }
    }

    private func makeRuntime(badge: String = "member", canEditRank: Bool = false, done: @escaping ([Value]) -> Void = { _ in }) throws -> (Document, LoomRuntime) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("packages/EditTagLabelUI/Sources/EditTagLabelUI/Loom/chat.member_tag_info.loom"), encoding: .utf8)
        let catalog = try Data(contentsOf: root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))
        let strings = try XCTUnwrap(PropertyListSerialization.propertyList(from: catalog, format: nil) as? [String: String])
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.done") { args, _ in done(args) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(
            document: document,
            environment: DefaultEnvironment(strings: strings),
            initialState: ["badge": .string(badge), "canEditRank": .bool(canEditRank), "tag": .string("**🐈Tag**"), "authorName": .string("Avery"), "groupName": .string("Design Group")],
            libraries: libraries,
            trust: .app
        )
        _ = runtime.flush()
        return (document, runtime)
    }

    private func elements(_ element: Element) -> [Element] {
        [element] + element.children.flatMap(elements)
    }

    private func frameInScreen(_ element: Element) -> CGRect {
        var frame = element.frame
        var ancestor = element.parent
        while let parent = ancestor {
            frame.origin.x += parent.frame.minX
            frame.origin.y += parent.frame.minY
            ancestor = parent.parent
        }
        return frame
    }

    func testPrimaryReturnAndGlassCloseFinishWithoutAResult() throws {
        var results: [[Value]] = []
        let (document, runtime) = try makeRuntime { results.append($0) }
        XCTAssertEqual(document.meta["analytics"], .string("chat.member_tag_info"))
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("UserTag.Info.Understood"))
        XCTAssertEqual(document.meta["width"], .int(340))
        XCTAssertNil(document.meta["closeButton"])
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle(try XCTUnwrap(document.meta["returnKey"]?.asString)))
        let dismiss = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "dismiss" })
        XCTAssertEqual(dismiss.style.accessibilityLabel, "Close")
        runtime.perform(action: try XCTUnwrap(dismiss.style.onTap), on: dismiss)
        XCTAssertEqual(results, [[], [], []])
        XCTAssertEqual(runtime.value(of: "badge"), .string("member"))
        XCTAssertEqual(runtime.value(of: "tag"), .string("**🐈Tag**"))
    }

    func testBadgeDescriptionsPreviewsAndRankHint() throws {
        let variants: [(badge: String, title: String, prefix: String, suffix: String, example: String, editable: Bool)] = [
            ("owner", "Owner", "This red tag ", " is Avery's owner tag. Avery is the creator of Design Group.", "Owner Tag", true),
            ("admin", "Admin", "This green tag ", " is Avery's admin tag. Avery is an administrator of Design Group.", "Admin Tag", false),
            ("member", "Member", "The tag ", " is Avery's custom tag in Design Group.", "Admin Tag", true),
        ]
        for variant in variants {
            let (_, runtime) = try makeRuntime(badge: variant.badge, canEditRank: variant.editable)
            let views = elements(runtime.root)
            XCTAssertEqual(views.first { $0.style.id == "badge-title" }?.style.text, variant.title)
            let description = try XCTUnwrap(views.first { $0.style.id == "description" })
            XCTAssertEqual(LoomSpans.plainText(description.style.spans), variant.prefix + " **🐈Tag**" + variant.suffix)
            XCTAssertEqual(views.first { $0.style.id == "preview" }?.style.accessibilityLabel, "Member Tag, " + variant.example)
            XCTAssertEqual(views.first { $0.style.id == "own-tag-hint" }?.style.text, variant.editable ? "You can set your own member tag in this group." : nil)
        }
    }

    func testHeaderAndPreviewUseLegacyArtworkPositionsAtBothScales() throws {
        let (_, runtime) = try makeRuntime(badge: "owner")
        let views = elements(runtime.root)
        let dismiss = try XCTUnwrap(views.first { $0.style.id == "dismiss" })
        let icon = try XCTUnwrap(views.first { $0.style.image == "icon.userTag" })
        let preview = try XCTUnwrap(views.first { $0.style.id == "preview" })
        let bubbles = elements(preview).filter { $0.style.image == "icon.userTagMessageBubble" }
        let timestamps = elements(preview).filter { $0.style.text == "9:41" }
        XCTAssertEqual(bubbles.count, 2)
        XCTAssertEqual(timestamps.count, 2)
        for scale: CGFloat in [1, 2] {
            let layout = LayoutEngine(measurer: Measurer())
            layout.scale = scale
            layout.layout(runtime.root, in: CGSize(width: 340, height: 420))
            let previewFrame = frameInScreen(preview)
            XCTAssertEqual(frameInScreen(dismiss), CGRect(x: 10, y: 10, width: 36, height: 36))
            XCTAssertEqual(frameInScreen(icon), CGRect(x: 120, y: 20, width: 100, height: 100))
            XCTAssertEqual(previewFrame.height, 92)
            for (index, bubble) in bubbles.enumerated() {
                let bubbleFrame = frameInScreen(bubble)
                let timestampFrame = frameInScreen(timestamps[index])
                XCTAssertEqual(bubbleFrame, CGRect(x: 15 + index * 160, y: Int(previewFrame.minY) + 10, width: 150, height: 72))
                XCTAssertEqual(timestampFrame.maxX, bubbleFrame.maxX - 8)
                XCTAssertEqual(timestampFrame.maxY, bubbleFrame.maxY - 7)
            }
        }
    }
}
