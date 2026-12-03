import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class MediaPaidPriceFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the price field takes digits only and turns red at 0 or above the stars_paid_post_amount_max limit (default 10000)",
        "typing above the limit clamps the text to the limit and shakes the field",
        "Done (Paid.Media.Ok) and Return with an amount in 1...limit call callback(amount) once and close; otherwise the field shakes and nothing is sent",
        "the footer (Paid.Media.Info markdown) opens its link externally",
        "the header close button calls cancelled() unless already resolved; any disappearance calls dismissed() once",
        "analytics screen chat.media_composer.price",
    ]

    private struct Call: Equatable {
        let name: String
        let arguments: [Value]

        init(_ name: String, _ arguments: [Value] = []) {
            self.name = name
            self.arguments = arguments
        }
    }

    private final class Calls {
        var entries: [Call] = []
        var updateMaximum: ((Value) -> Void)?
    }

    private var openingCalls: [Call] { [Call("paidPrice.maximum")] }
    private var shake: Call { Call("ui.shake", [.string("amount")]) }

    private func screen(maximum: Int = 10000) throws -> (LoomRuntime, Calls) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let sourceURL = root.appendingPathComponent("PreviewSenderUI/Sources/PreviewSenderUI/Loom/media.paidprice.loom")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let calls = Calls()
        libraries.implementSource("paidPrice.maximum") { args, _, update in
            calls.entries.append(Call("paidPrice.maximum", args))
            calls.updateMaximum = update
            return {
                calls.updateMaximum = nil
                calls.entries.append(Call("stop paidPrice.maximum"))
            }
        }
        for name in ["paidPrice.cancelled", "ui.shake", "ui.done", "ui.pass", "navigate.link"] {
            libraries.implementAction(name) { args, _ in calls.entries.append(Call(name, args)) }
        }

        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let binary = document.encoded()
        XCTAssertEqual(binary, try LoomScreenBuild.binary(at: sourceURL.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
        XCTAssertEqual(document.title, "PaidMedia.Title")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("PaidMedia.Ok"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["analytics"], .string("chat.media_composer.price"))

        let runtime = try LoomRuntime(document: Document(data: binary), libraries: libraries, trust: .app)
        runtime.activateSources()
        try XCTUnwrap(calls.updateMaximum)(.int(maximum))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "maximum"), .int(maximum))
        return (runtime, calls)
    }

    private func element(_ id: String, in runtime: LoomRuntime) throws -> Element {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return try XCTUnwrap(find(runtime.root))
    }

    private func edit(_ value: String, in runtime: LoomRuntime) throws {
        runtime.writeBinding(try element("amount", in: runtime), .string(value), newValue: .record(["text": .string(value), "entities": .list([])]))
        _ = runtime.flush()
    }

    private func submit(_ runtime: LoomRuntime) throws {
        let field = try element("amount", in: runtime)
        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
    }

    func testFieldIsADigitsOnlyRichFieldThatTurnsRedOutsideTheRange() throws {
        let (runtime, _) = try screen(maximum: 500)
        let field = try element("amount", in: runtime)
        XCTAssertEqual(field.style.rich, .record(["transforms": .bool(false), "digits": .bool(true), "selectOnShake": .bool(false)]))
        XCTAssertEqual(field.style.foreground, .token("red"))
        try edit("42", in: runtime)
        XCTAssertEqual(try element("amount", in: runtime).style.foreground, .token("text"))
        try edit("0", in: runtime)
        XCTAssertEqual(try element("amount", in: runtime).style.foreground, .token("red"))
        try edit("500", in: runtime)
        XCTAssertEqual(try element("amount", in: runtime).style.foreground, .token("text"))
        try edit("501", in: runtime)
        XCTAssertEqual(runtime.value(of: "amount"), .string("500"))
        try edit("5001", in: runtime)
        XCTAssertEqual(runtime.value(of: "amount"), .string("500"))
    }

    func testEmptyZeroAndUnclampedOverLimitShakeWithoutFinishing() throws {
        let (runtime, calls) = try screen()
        XCTAssertEqual(try element("amount", in: runtime).style.placeholder, "PaidMedia.Placeholder")
        XCTAssertTrue(runtime.handle("primary"))
        try edit("0", in: runtime)
        try submit(runtime)
        XCTAssertEqual(runtime.value(of: "amount"), .string("0"))

        runtime.set("amount", .string("10001"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.entries, openingCalls + [shake, shake, shake])
        XCTAssertEqual(runtime.value(of: "amount"), .string("10001"))
        XCTAssertEqual(runtime.value(of: "resolved"), .bool(false))

        try edit("abc", in: runtime)
        XCTAssertEqual(runtime.value(of: "amount"), .string(""))
        XCTAssertEqual(calls.entries, openingCalls + [shake, shake, shake])
    }

    func testTypingAboveTheConfiguredLimitClampsEvenOnIntegerOverflow() throws {
        let (runtime, calls) = try screen(maximum: 2222)
        try edit("2,223 stars", in: runtime)
        XCTAssertEqual(runtime.value(of: "amount"), .string("2222"))
        try edit(String(repeating: "9", count: 40), in: runtime)
        XCTAssertEqual(runtime.value(of: "amount"), .string("2222"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(runtime.value(of: "resolved"), .bool(true))
        XCTAssertEqual(calls.entries, openingCalls + [shake, shake, Call("ui.done", [.int(2222)])])
    }

    func testEditingFiltersDigitsThenSubmitHandsBackAnIntegerOnce() throws {
        let (runtime, calls) = try screen()
        let leadingZeros = String(repeating: "0", count: 25)
        let digits = Value.string(leadingZeros + "1234")
        try edit(leadingZeros + "1a234", in: runtime)
        XCTAssertEqual(runtime.value(of: "amount"), digits)
        XCTAssertTrue(runtime.handle("submit", [.string("other")]))
        try submit(runtime)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertFalse(runtime.handle("close"))
        XCTAssertTrue(runtime.handle("closeButton"))
        XCTAssertEqual(calls.entries, openingCalls + [Call("ui.done", [.int(1234)])])
        XCTAssertEqual(runtime.value(of: "amount"), digits)
        XCTAssertEqual(runtime.value(of: "resolved"), .bool(true))
    }

    func testWindowReturnSubmitsAndOtherKeysPassThrough() throws {
        let (runtime, calls) = try screen()
        try edit("42", in: runtime)
        XCTAssertTrue(runtime.handle("key", [.string("delete")]))
        XCTAssertTrue(runtime.handle("key", [.string("search")]))
        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        XCTAssertEqual(calls.entries, openingCalls + [Call("ui.pass"), Call("ui.pass"), Call("ui.done", [.int(42)])])
        XCTAssertEqual(runtime.value(of: "amount"), .string("42"))
        XCTAssertEqual(runtime.value(of: "resolved"), .bool(true))
    }

    func testFooterOpensItsLinkAndOnlyHeaderCloseCancels() throws {
        let url = "https://telegram.org/blog/telegram-stars"
        let (runtime, calls) = try screen()
        try edit("42", in: runtime)
        let footer = try element("info", in: runtime)
        let link = try XCTUnwrap(footer.style.onLink)
        runtime.perform(action: link, on: footer, arguments: [.string(url)])
        XCTAssertFalse(runtime.handle("close"))
        XCTAssertEqual(calls.entries, openingCalls + [Call("navigate.link", [.string(url)])])

        XCTAssertTrue(runtime.handle("closeButton"))
        XCTAssertTrue(runtime.handle("closeButton"))
        XCTAssertTrue(runtime.handle("primary"))
        runtime.perform(action: link, on: footer, arguments: [.string(url)])
        runtime.stopSources()

        XCTAssertEqual(calls.entries, openingCalls + [Call("navigate.link", [.string(url)]), Call("paidPrice.cancelled"), Call("ui.done"), Call("stop paidPrice.maximum")])
        XCTAssertEqual(runtime.value(of: "amount"), .string("42"))
        XCTAssertEqual(runtime.value(of: "resolved"), .bool(true))
        XCTAssertNil(calls.updateMaximum)
    }
}
