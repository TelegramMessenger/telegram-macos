import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class WalletDetailsTableTests: XCTestCase {
    private final class Sink: LoomRuntimeDelegate {
        var events: [String] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append("\(name):\(args.map(\.text).joined(separator: ","))") }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func row(_ id: String, _ fields: [String: Value]) -> Value {
        var base: [String: Value] = [
            "id": .string(id), "label": .string(id), "value": .string("v"), "icon": .string(""), "badge": .string(""), "badgeColor": .string("accent"),
            "action": .string(""), "secondary": .string(""), "valueColor": .string("text"), "address": .bool(false), "loading": .bool(false),
            "tap": .bool(false), "showAction": .bool(false), "height": .int(38), "valueMax": .int(180), "placeholderY": .int(11),
        ]
        for (k, v) in fields { base[k] = v }
        return .record(base)
    }

    private func screen(receipt: Bool = false) throws -> (LoomRuntime, Sink) {
        let source = """
        state table = ["column": 80, "spoken": "", "rows": []]
        Screen { WalletDetailsTable(table: table, receipt: \(receipt), label: "Details") }
        """
        let libraries = LoomTelegramLibraries.registry()
        let measured: Value = .record([
            "column": .int(80),
            "spoken": .string("fee: 1"),
            "rows": .list([
                row("recipient", ["tap": .bool(true), "action": .string("send"), "showAction": .bool(true), "actionWidth": .int(40), "actionY": .int(-1), "actionLabel": .string("Send"), "valueColor": .string("accent")]),
                row("address", ["address": .bool(true), "spans": .list([.record(["text": .string("AAAA")]), .record(["text": .string(" ")]), .record(["text": .string("BBBB"), "color": .string("secondary")])]), "height": .int(70), "tap": .bool(true), "action": .string("send"), "showAction": .bool(false)]),
                row("fee", ["icon": .string("icon.gram"), "iconY": .int(0), "secondary": .string("$1"), "secondaryMax": .int(100), "secondaryY": .int(0), "badge": .string("1%"), "badgeMax": .int(100), "badgeY": .int(-1)]),
                row("loading", ["loading": .bool(true), "value": .string("")]),
            ]),
        ])
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: [:]), libraries: libraries, trust: .app)
        let sink = Sink()
        runtime.delegate = sink
        runtime.set("table", measured)
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 360, height: 800))
        return (runtime, sink)
    }

    private func texts(_ runtime: LoomRuntime) -> [Element] {
        var found: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == .text { found.append($0) } }
        return found
    }

    func testRowsUseMeasuredHeightsAndSharedColumn() throws {
        let (runtime, _) = try screen()
        let all = texts(runtime)
        let labels = all.filter { ["recipient", "address", "fee", "loading"].contains($0.style.text) }
        XCTAssertEqual(labels.map { absolute($0).minX }, [32, 32, 32, 32])
        XCTAssertEqual(labels.map { absolute($0).minY - absolute(labels[0]).minY }, [0, 38, 108, 146])
        let fee = try XCTUnwrap(all.first { $0.style.text == "$1" })
        XCTAssertEqual(absolute(fee).minY, absolute(labels[2]).minY)
        let pills = all.filter { $0.style.text == "send" }
        XCTAssertEqual(pills.count, 1, "the address row's Send pill is dropped when showAction is false")
    }

    func testTapsReachTheScreenOnlyForTappableRowsAndThePill() throws {
        let (runtime, sink) = try screen()
        var taps: [Element] = []
        runtime.root.forEachDescendant { if $0.style.onTap != nil { taps.append($0) } }
        for target in taps {
            runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
        }
        _ = runtime.flush()
        XCTAssertEqual(sink.events.sorted(), ["detail:address", "detail:recipient", "detailAction:recipient"])
    }

    func testReceiptTintsBothColumns() throws {
        let (runtime, _) = try screen(receipt: true)
        var fills: [ColorRef] = []
        runtime.root.forEachDescendant { if $0.kind == .rect, let fill = $0.style.background { fills.append(fill) } }
        XCTAssertTrue(fills.contains(try XCTUnwrap(ColorRef(string: "text@0.043|text@0.157"))))
        XCTAssertTrue(fills.contains(try XCTUnwrap(ColorRef(string: "text@0.016|text@0.083"))))
    }
}
