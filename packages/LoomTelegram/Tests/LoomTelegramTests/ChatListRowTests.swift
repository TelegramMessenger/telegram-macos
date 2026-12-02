import XCTest
@testable import LoomCore
@testable import LoomCompiler
import LoomTelegram

final class ChatListRowTests: XCTestCase {
    private final class RowMeasurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            let size = element.style.font.size ?? 13
            let line: CGFloat = size >= 14 ? 17 : (size >= 13 ? 16 : 15)
            let w = CGFloat(element.style.text.count * 7)
            if maxWidth.isFinite, w > maxWidth, maxWidth > 0 {
                let lines = min((w / maxWidth).rounded(.up), CGFloat(max(element.style.lineLimit, 1)))
                return CGSize(width: maxWidth, height: line * lines)
            }
            return CGSize(width: w, height: line)
        }
        func imageSize(_ element: Element) -> CGSize {
            element.style.image == "icon.chatListPinned" ? CGSize(width: 16, height: 16) : CGSize(width: 12, height: 12)
        }
    }

    private let source = """
    import chatList
    state opened = ""
    state menu = ""
    state saved = ["ready": false, "items": []] from chatList.saved()
    on open(id) { opened = id }
    on menu(id) { menu = id }
    Screen {
        for c in saved.items key c.id {
            ChatListRow(id: c.id, avatar: c.avatar, title: c.title, text: c.text, date: c.date, pinned: c.pinned, muted: c.muted)
        }
    }
    """

    private func record(_ id: String, title: String, text: String, date: String, pinned: Bool, muted: Bool) -> Value {
        .record(["id": .string(id), "peerId": .string(id), "title": .string(title), "avatar": .string("peer:" + id), "text": .string(text), "date": .string(date), "pinned": .bool(pinned), "muted": .bool(muted)])
    }

    private func absoluteFrames(_ root: Element) -> [(Element, CGRect)] {
        var out: [(Element, CGRect)] = []
        func visit(_ e: Element, _ origin: CGPoint) {
            let f = e.frame.offsetBy(dx: origin.x, dy: origin.y)
            out.append((e, f))
            for c in e.layoutChildren { visit(c, f.origin) }
        }
        visit(root, .zero)
        return out
    }

    private func run(_ items: [Value]) throws -> (LoomRuntime, LoomLibraries) {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatList.saved") { _, _, update in
            update(.record(["ready": .bool(true), "items": .list(items)]))
            return {}
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        LayoutEngine(measurer: RowMeasurer()).layout(runtime.root, in: CGSize(width: 400, height: 600))
        return (runtime, libraries)
    }

    func testSavedRowMetrics() throws {
        let (runtime, _) = try run([
            record("1", title: "Alice", text: "Hello", date: "12:30", pinned: true, muted: false),
            record("2", title: "Bob", text: "Hi", date: "Mon", pinned: false, muted: true),
        ])
        let frames = absoluteFrames(runtime.root)
        let rows = frames.filter { $0.0.style.id == "1" || $0.0.style.id == "2" }
        XCTAssertEqual(rows.map { $0.1.height }, [70, 70])
        XCTAssertEqual(rows.map { $0.1.width }, [400, 400])
        let top = rows[0].1.minY
        func find(_ match: (Element) -> Bool) -> CGRect? { frames.first { match($0.0) }?.1 }

        let avatar = try XCTUnwrap(find { $0.kind == .image && $0.style.image == "peer:1" })
        XCTAssertEqual(avatar, CGRect(x: 10, y: top + 10, width: 50, height: 50))
        let title = try XCTUnwrap(find { $0.kind == .text && $0.style.text == "Alice" })
        XCTAssertEqual(title.origin, CGPoint(x: 70, y: top + 8))
        let date = try XCTUnwrap(find { $0.kind == .text && $0.style.text == "12:30" })
        XCTAssertEqual(date.maxX, 391)
        XCTAssertEqual(date.minY, top + 9)
        let text = try XCTUnwrap(find { $0.kind == .text && $0.style.text == "Hello" })
        XCTAssertEqual(text.origin, CGPoint(x: 70, y: top + 27))
        let pin = try XCTUnwrap(find { $0.kind == .image && $0.style.image == "icon.chatListPinned" })
        XCTAssertEqual(pin, CGRect(x: 400 - 16 - 10, y: top + 70 - 16 - 10, width: 16, height: 16))
        let dividers = frames.filter { $0.0.kind == .divider }.map { $0.1 }
        XCTAssertEqual(dividers.first?.minX, 70)
        XCTAssertEqual(dividers.first?.maxX, 399)
        XCTAssertEqual(dividers.first?.maxY, top + 70)

        let bob = try XCTUnwrap(find { $0.kind == .text && $0.style.text == "Bob" })
        let mute = try XCTUnwrap(find { $0.kind == .image && $0.style.image == "icon.chatListMuted" })
        XCTAssertEqual(mute.minX, bob.maxX + 4)
        XCTAssertEqual(mute.minY, bob.minY + 3)
        XCTAssertNil(frames.first { $0.0.kind == .image && $0.0.style.image == "icon.chatListPinned" && $0.1.minY > top + 70 })
    }

    func testTitleTruncatesBeforeTheDate() throws {
        let long = String(repeating: "W", count: 80)
        let (runtime, _) = try run([record("1", title: long, text: "", date: "12:30", pinned: false, muted: true)])
        let frames = absoluteFrames(runtime.root)
        let title = try XCTUnwrap(frames.first { $0.0.kind == .text && $0.0.style.text == long }?.1)
        let date = try XCTUnwrap(frames.first { $0.0.kind == .text && $0.0.style.text == "12:30" }?.1)
        XCTAssertEqual(title.width, 400 - 82 - date.width - 12 - 4)
    }

    func testClickOpensAndRightClickAsksForTheMenu() throws {
        let (runtime, _) = try run([record("7", title: "Carol", text: "Short", date: "1/2/26", pinned: false, muted: false)])
        var row: Element?
        runtime.root.forEachDescendant { if $0.style.id == "7" { row = $0 } }
        let element = try XCTUnwrap(row)
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        runtime.perform(action: try XCTUnwrap(element.style.onMenu), on: element)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "opened"), .string("7"))
        XCTAssertEqual(runtime.value(of: "menu"), .string("7"))
    }

    func testChatListIsReservedForAppScreens() {
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }
}
