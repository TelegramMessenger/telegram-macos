import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class DiceStakeFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the header: a random animated dice face changing every 6 s (the bundled dice animation until they load), Emoji Stake with a BETA badge, the description, the close button and the TON balance",
        "RESULTS AND RETURNS: 4 + 3 cells with the dice faces (three for the jackpot) and the x multipliers from the game configuration; the streak line with the dice image",
        "the stake field takes digits and dots; below the minimum or above the maximum it shakes, shows Minimum/Maximum stake and clamps to the limit; the field shows the dollar estimate",
        "the previous game's stake fills the field when the configuration arrives; the presets (rows of 3) fill it",
        "Save and Roll and Return: a stake out of limits shows the limit, a stake above the balance opens Add TON balance for the difference, otherwise the dice is sent with the stake and the modal closes",
        "analytics screen chat.dice_stake",
    ]

    private final class Stubs {
        var calls: [String] = []
        var updatePrevious: ((Value) -> Void)?
        var updateSticker: ((Value) -> Void)?
    }

    private func runtime(_ stubs: Stubs, balance: Int? = 5_000_000_000) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.dice.stake.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("diceStake.state") { _, _, update in
            update(.record([
                "balance": balance.map { .int($0) } ?? .null, "balanceLabel": .string("5"), "parameters": .list([]),
                "presetLabels": .list([.string("0.1"), .string("1"), .string("2")]),
                "minStake": .int(100_000_000), "maxStake": .int(10_000_000_000), "minLabel": .string("0.1"), "maxLabel": .string("10"),
            ]))
            return {}
        }
        libraries.implementSource("diceStake.previousStake") { _, _, update in
            stubs.updatePrevious = update
            return {}
        }
        libraries.implementSource("diceStake.sticker") { _, _, update in
            stubs.updateSticker = update
            return {}
        }
        libraries.implement("diceStake.parse") { args in
            guard let value = Double(args[0].text), value != 0 else { return .null }
            return .int(Int(value * 1_000_000_000))
        }
        libraries.implement("diceStake.usd") { args in .string("$" + args[0].text) }
        libraries.implementAction("diceStake.topUp") { args, _ in stubs.calls.append("topUp \(args[0].asInt ?? -1)") }
        libraries.implementAction("diceStake.send") { args, _ in stubs.calls.append("send \(args.first?.asInt.map(String.init) ?? "nil")") }
        libraries.implementAction("ui.shake") { args, _ in stubs.calls.append("shake " + args[0].text) }
        libraries.implementAction("ui.toast") { args, _ in stubs.calls.append("toast " + args[0].text) }
        libraries.implementAction("ui.done") { args, _ in stubs.calls.append(args.isEmpty ? "done" : "unexpected result") }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("chat.dice_stake"))
        XCTAssertEqual(document.meta["button"], .string("DiceRoll.SaveAndRoll"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    private func type(_ runtime: LoomRuntime, _ text: String) throws {
        runtime.set("stake", .string(text))
        let field = try XCTUnwrap(element(runtime, "stake"))
        runtime.perform(action: try XCTUnwrap(field.style.onChange), on: field, arguments: [.string(text)])
        _ = runtime.flush()
    }

    func testLayoutAndPreviousStake() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        for id in ["dismiss", "balance", "title", "info", "results", "streak", "stake", "usd", "presets", "preset.1", "roll.0", "roll.6"] {
            XCTAssertNotNil(element(runtime, id), id)
        }
        XCTAssertEqual(element(runtime, "sticker")?.style.image, "lottie:dice_roll:once")
        stubs.updateSticker?(.record(["face": .int(1), "other": .int(1), "sequence": .int(1)]))
        XCTAssertEqual(element(runtime, "sticker")?.style.image, "diceStake:file:1")
        stubs.updateSticker?(.record(["face": .int(1), "other": .int(1), "sequence": .int(2)]))
        XCTAssertEqual(element(runtime, "sticker")?.style.image, "diceStake:file:2")
        stubs.updatePrevious?(.string("2"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "stake"), .string("2"))
        let preset = try XCTUnwrap(element(runtime, "preset.0.1"))
        runtime.perform(action: try XCTUnwrap(preset.style.onTap), on: preset)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "stake"), .string("0.1"))
    }

    func testClampsOutOfLimitInput() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        try type(runtime, "0.01")
        XCTAssertEqual(runtime.value(of: "stake"), .string("0.1"))
        try type(runtime, "50")
        XCTAssertEqual(runtime.value(of: "stake"), .string("10"))
        try type(runtime, "3")
        XCTAssertEqual(runtime.value(of: "stake"), .string("3"))
        XCTAssertEqual(stubs.calls, ["shake stake", "toast DiceRoll.MinStake", "shake stake", "toast DiceRoll.MaxStake"])
    }

    func testPrimaryTopsUpOrSends() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, balance: 1_000_000_000)
        runtime.set("stake", .string("3"))
        XCTAssertTrue(runtime.handle("primary"))
        runtime.set("stake", .string("0.5"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["topUp 2000000000", "send 500000000", "done"])
    }

    func testPrimaryWithoutStakeSendsPlainDice() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, balance: nil)
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["send nil", "done"])
    }
}
