import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class BusinessHoursDayRowTests: XCTestCase {
    private var window: NSWindow?

    override func tearDown() {
        window?.close()
        window = nil
        super.tearDown()
    }

    func testDaySwitchAndRowRunDifferentActions() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("BusinessUI/Sources/BusinessUI/Loom/business.hours.loom"), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.contains("StickerHeader(") }.joined(separator: "\n")
        let libraries = LoomTelegramLibraries.registry()
        var opened: [String] = []
        libraries.implement("business.time") { args in .string("\((args[0].asInt ?? 0) / 60):00") }
        libraries.implement("business.schedule") { args in args[0].isTruthy ? args[2] : .null }
        libraries.implementAction("business.openDay") { args, _ in opened.append("\(args[0].text) \(args[1].text) \(args[3].text)") }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let monday: Value = .record(["open": .bool(true), "hours": .list([.record(["id": .int(0), "from": .int(540), "to": .int(1080)])])])
        let state: [String: Value] = ["hours": .record(["ready": .bool(true), "enabled": .bool(true), "timezone": .string(""), "days": .list([monday]), "saved": .null])]
        let view = LoomView(document: doc, initialState: state, frame: NSRect(x: 0, y: 0, width: 400, height: 600), trust: .app)
        view.runtime.libraries = libraries
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        self.window = window
        view.updateNow()
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + (args.first?.text ?? "")) }
        var toggle: Element?
        var title: Element?
        view.runtime.root.forEachDescendant {
            if $0.kind == .toggle { toggle = $0 }
            if title == nil, $0.kind == .text, $0.style.text == "Weekday.Monday" { title = $0 }
        }
        func click(_ e: Element) {
            let r = view.rect(of: e)
            let p = view.convert(NSPoint(x: r.midX, y: r.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                view.perform(type == .leftMouseDown ? #selector(NSView.mouseDown(with:)) : #selector(NSView.mouseUp(with:)), with: NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
        }
        click(try XCTUnwrap(toggle))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "changed"), .bool(true))
        var closed = false
        view.runtime.root.forEachDescendant { if $0.kind == .text, $0.style.text == "Business.Hours.Closed" { closed = true } }
        XCTAssertTrue(closed)
        click(try XCTUnwrap(title))
        XCTAssertEqual(opened, ["dayChanged 0 Weekday.Monday"])
        XCTAssertEqual(events, [])
    }
}
