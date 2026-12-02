import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class WalletAmountHeroTests: XCTestCase {
    private func measured(hero: String, pending: Bool, fiat: String, status: String, integral: Int = 48) -> Value {
        let span: (String, Int, String) -> Value = { text, size, color in
            .record(["text": .string(text), "size": .int(size), "weight": .string("bold"), "rounded": .bool(true), "color": .string(color)])
        }
        return .record([
            "hero": .string(hero), "pending": .bool(pending),
            "amount": .list([span("+12", integral, "green"), span(".345", 32, "green"), span(" GRAM", 32, "#0088ff|#30A1F5")]),
            "amountFontSize": .int(integral), "amountMax": .int(300), "amountY": .int(hero.isEmpty ? 16 : 74), "fiat": .string(fiat), "fiatY": .int(132), "status": .string(status),
            "statusColor": .string("accent"), "height": .int(160), "label": .string("+12.345 GRAM"), "value": .string([fiat, status].filter { !$0.isEmpty }.joined(separator: ", ")),
        ])
    }

    private func screen(_ result: Value) throws -> (LoomRuntime, [[Value]]) {
        let source = """
        import walletAmount
        state fields = ["amount": "12345000000"]
        Screen { WalletAmountHero(hero: walletAmount.hero(fields, 360, ["GRAM", "USDT", "Processing", "Failed"]), width: 360) }
        """
        let libraries = LoomTelegramLibraries.registry()
        var calls: [[Value]] = []
        libraries.implement("walletAmount.hero") { args in
            calls.append(args)
            return result
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: [:]), libraries: libraries, trust: .app)
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 360, height: 800))
        return (runtime, calls)
    }

    private func all(_ runtime: LoomRuntime, _ kind: NodeKind) -> [Element] {
        var found: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == kind { found.append($0) } }
        return found
    }

    private func absolute(_ e: Element) -> CGRect {
        var frame = e.frame
        var parent = e.parent
        while let p = parent {
            frame.origin.x += p.frame.origin.x
            frame.origin.y += p.frame.origin.y
            parent = p.parent
        }
        return frame
    }

    func testDiamondHeroAmountAndFiatLine() throws {
        let (runtime, calls) = try screen(measured(hero: "diamond", pending: false, fiat: "$36.66", status: ""))
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?[1], .int(360))
        XCTAssertEqual(calls.first?[2], .list([.string("GRAM"), .string("USDT"), .string("Processing"), .string("Failed")]))
        let media = all(runtime, .media)
        XCTAssertEqual(media.map(\.style.image), ["walletAmount.diamond"])
        XCTAssertEqual(media.first?.style.opacity, 1)
        let texts = all(runtime, .text)
        let amount = try XCTUnwrap(texts.first { $0.style.spans != .null })
        XCTAssertEqual(LoomSpans.plainText(amount.style.spans), "+12.345 GRAM")
        XCTAssertEqual(amount.effectiveFont.size, 48)
        XCTAssertEqual(absolute(amount).minY, 74)
        XCTAssertEqual(amount.style.mask, .string(""))
        let fiat = try XCTUnwrap(texts.first { $0.style.text == "$36.66" })
        XCTAssertEqual(absolute(fiat).minY, 132)
        XCTAssertFalse(texts.contains { $0.style.text == "•" })
        var groups: [Element] = []
        runtime.root.forEachDescendant { if $0.style.accessibilityLabel == "+12.345 GRAM" { groups.append($0) } }
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.frame.height, 160)
    }

    func testPendingDimsTheHeroShimmersTheAmountAndShowsTheStatus() throws {
        let (runtime, _) = try screen(measured(hero: "diamond", pending: true, fiat: "—", status: "Processing"))
        XCTAssertEqual(all(runtime, .media).first?.style.opacity, 0.5)
        let texts = all(runtime, .text)
        let amount = try XCTUnwrap(texts.first { $0.style.spans != .null })
        XCTAssertEqual(amount.style.mask, .string("pending"))
        let dot = try XCTUnwrap(texts.first { $0.style.text == "•" })
        let status = try XCTUnwrap(texts.first { $0.style.text == "Processing" })
        let fiat = try XCTUnwrap(texts.first { $0.style.text == "—" })
        XCTAssertEqual(absolute(dot).minX - absolute(fiat).maxX, 6)
        XCTAssertEqual(absolute(status).minX - absolute(dot).maxX, 4)
        XCTAssertEqual(absolute(status).minY, absolute(fiat).minY)
    }

    func testLongAmountUsesItsFittedFontForTheLineMetrics() throws {
        let (runtime, _) = try screen(measured(hero: "diamond", pending: false, fiat: "", status: "", integral: 36))
        let amount = try XCTUnwrap(all(runtime, .text).first { $0.style.spans != .null })
        XCTAssertEqual(amount.effectiveFont.size, 36)
    }

    func testUsdtImageAndNoHero() throws {
        let (usdt, _) = try screen(measured(hero: "usdt", pending: false, fiat: "", status: ""))
        XCTAssertTrue(all(usdt, .media).isEmpty)
        XCTAssertEqual(all(usdt, .image).map(\.style.image), ["walletAmount:usdt"])
        let (plain, _) = try screen(measured(hero: "", pending: false, fiat: "", status: ""))
        XCTAssertTrue(all(plain, .media).isEmpty && all(plain, .image).isEmpty)
        let amount = try XCTUnwrap(all(plain, .text).first { $0.style.spans != .null })
        XCTAssertEqual(absolute(amount).minY, 16)
    }

    func testIntroRollsTheAmountAndTheFiatFromOneClock() throws {
        let source = """
        import walletAmount
        state intro = ["phase": "pending", "at": 0, "pace": 1]
        Screen { WalletAmountHero(hero: walletAmount.hero(["amount": "1"], 360, []), width: 360, intro: intro) }
        """
        let libraries = LoomTelegramLibraries.registry()
        let result = measured(hero: "diamond", pending: false, fiat: "$36.66", status: "")
        libraries.implement("walletAmount.hero") { _ in result }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: [:]), libraries: libraries, trust: .app)
        _ = runtime.flush()
        func rolls() -> [String: LoomRecord] {
            var out: [String: LoomRecord] = [:]
            runtime.root.forEachDescendant {
                guard $0.kind == .text, case let .record(r) = $0.style.roll else { return }
                out[$0.style.spans != .null ? "amount" : $0.style.text] = r
            }
            return out
        }
        XCTAssertEqual(rolls()["amount"]?["pending"], .bool(true))
        XCTAssertEqual(rolls()["$36.66"]?["pending"], .bool(true))
        runtime.set("intro", .record(["phase": .string("roll"), "at": .double(100), "pace": .double(0.5)]))
        _ = runtime.flush()
        let amount = try XCTUnwrap(rolls()["amount"])
        let fiat = try XCTUnwrap(rolls()["$36.66"])
        XCTAssertEqual(amount["pending"], .bool(false))
        XCTAssertEqual(amount["at"]?.asDouble, 100)
        XCTAssertEqual(amount["duration"]?.asDouble ?? 0, 0.21, accuracy: 1e-9)
        XCTAssertEqual(fiat["delay"]?.asDouble ?? 0, 0.025, accuracy: 1e-9)
        XCTAssertEqual(fiat["duration"]?.asDouble ?? 0, 0.185, accuracy: 1e-9)
    }

    func testDetailsTableHidesThenScramblesAddressesDuringTheIntro() throws {
        let source = """
        import walletDetails
        state intro = ["phase": "pending", "tick": 0, "reveal": 0]
        Screen { WalletDetailsTable(table: walletDetails.table([], 320, false), intro: intro) }
        """
        let libraries = LoomTelegramLibraries.registry()
        let row: Value = .record([
            "id": .string("address"), "label": .string("Recipient"), "value": .string(""), "icon": .string(""), "badge": .string(""), "badgeColor": .string("accent"),
            "action": .string(""), "secondary": .string(""), "valueColor": .string("text"), "address": .bool(true), "loading": .bool(false), "tap": .bool(false),
            "showAction": .bool(false), "height": .int(70), "valueMax": .int(180), "placeholderY": .int(11), "spans": .list([.record(["text": .string("AAAA")])]),
        ])
        libraries.implement("walletDetails.table") { _ in .record(["column": .int(80), "spoken": .string(""), "rows": .list([row])]) }
        var scrambles: [[Value]] = []
        libraries.implement("walletDetails.scramble") { args in
            scrambles.append(args)
            return .list([.record(["text": .string("xyzA"), "color": .string("text@0.35")])])
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: [:]), libraries: libraries, trust: .app)
        _ = runtime.flush()
        func address() -> Element? {
            var found: Element?
            runtime.root.forEachDescendant { if $0.kind == .text, $0.style.spans != .null { found = $0 } }
            return found
        }
        XCTAssertEqual(address()?.style.opacity, 0)
        XCTAssertTrue(scrambles.isEmpty)
        runtime.set("intro", .record(["phase": .string("reveal"), "tick": .int(3), "reveal": .double(0.5)]))
        _ = runtime.flush()
        XCTAssertEqual(address()?.style.opacity, 1)
        XCTAssertEqual(address().map { LoomSpans.plainText($0.style.spans) }, "xyzA")
        XCTAssertEqual(scrambles.last, [.list([.record(["text": .string("AAAA")])]), .int(3), .double(0.5)])
        runtime.set("intro", .record(["phase": .string(""), "tick": .int(3), "reveal": .double(2)]))
        _ = runtime.flush()
        XCTAssertEqual(address().map { LoomSpans.plainText($0.style.spans) }, "AAAA")
    }

    func testRoundedSpanKeyParses() {
        let rich = LoomSpans.parse(.list([.record(["text": .string("12"), "rounded": .bool(true)]), .record(["text": .string(" GRAM")])]))
        XCTAssertEqual(rich.runs.map(\.rounded), [true, false])
    }
}
