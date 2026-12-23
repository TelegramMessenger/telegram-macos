import Foundation
import PlatformServices
import WidgetEngineContract
import XCTest

final class WidgetMessageTests: XCTestCase {
    private func text(_ count: Int) -> String { String(repeating: "x", count: count) }

    private func isExact<T>(_ bytes: Data, _ decode: (Data) -> T?) -> Bool {
        (0 ..< bytes.count).allSatisfy { decode(bytes.prefix($0)) == nil } && decode(bytes + Data([0])) == nil
    }

    func testInputsSurviveARoundTrip() {
        let configuration = WidgetEngineConfiguration(width: 320, height: 200, scale: 2, theme: "dark").with {
            $0.locale = "ru"
            $0.features = ["binaryOps", "canvasWords"]
            ($0.memoryLimitBytes, $0.maximumTimers) = (1 << 20, 7)
            ($0.cpuLimit, $0.cpuQuota, $0.cpuQuotaWindow, $0.cpuKillAfter, $0.mainThreadQuota) = (1, 2, 3, 4, 5)
            ($0.isVisible, $0.isProfile, $0.canQuery, $0.isViewerPremium) = (false, true, true, true)
            $0.contentSafeArea = [1, 2, 3, 4, 5, 6]
            ($0.themeParameters, $0.localStorage, $0.sessionStorage) = (["b": "2", "a": "1"], ["l": ""], ["": "s"])
            ($0.chatData, $0.publicData, $0.chatType) = ("chat", "public", "group")
            ($0.viewerID, $0.viewerFirstName, $0.viewerLastName, $0.viewerUsername) = (-7, "First", "Last", "user")
        }
        let messages: [WidgetEngineMessage<WidgetEngineConfiguration>] = [
            .prewarm, .start(html: "<p>я</p>", config: configuration), .event("{}"), .activationEvent("{}", gesture: 3), .frame(-1.5),
            .viewport(width: 1, height: 2, dpr: 3), .resize("[]"), .theme("light", params: ["k": "v"]), .contentSafeArea([0, 1, 2, 3, 4, 5]),
            .data(chat: nil, public: "p"), .visible(true), .press(began: false), .stop("why"),
            .answer(request: 1, answered: true, result: "r", failure: nil), .answer(request: 2, answered: false, result: nil, failure: "TIMEOUT"),
            .collectGarbage,
        ]
        let inputs: [WidgetEngineInput] = messages.map { .message($0) } + [
            .open(.engine(features: "a,b", backend: "nova"), client: 7), .open(.validator(theme: "dark", shared: true, icons: false), client: 8), .close,
            .call(id: 9, .morph("<b>")), .call(id: 10, .evaluate("1")), .answer(query: 11, "{}"),
        ]
        for (index, input) in inputs.enumerated() {
            let bytes = IsolatedWriter.payload([index + 1, input])
            let decoded = WidgetIsolatedPayload.input((Data([9]) + bytes).dropFirst())
            XCTAssertEqual(decoded.map { IsolatedWriter.payload([$0.session, $0.input]) }, bytes, "\(index)")
            XCTAssertTrue(isExact(bytes, WidgetIsolatedPayload.input), "\(index)")
        }
        guard case let .message(.start(_, decoded))? = WidgetIsolatedPayload.input(IsolatedWriter.payload([1, inputs[1]]))?.input else { return XCTFail() }
        XCTAssertEqual(decoded, configuration)
        let golden: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 7, 7, 0, 0, 0, 2, 0x7b, 0x7d, 0, 0, 0, 0, 0, 0, 0, 3]
        XCTAssertEqual([UInt8](IsolatedWriter.payload([7, WidgetEngineInput.message(.activationEvent("{}", gesture: 3))])), golden)
    }

    func testEveryFlagOfAConfigurationHasItsOwnPlace() {
        let flags = [
            \WidgetEngineConfiguration.isVisible, \.isStrict, \.isProfile, \.isCopy, \.isPreview, \.canQuery, \.canQueryInBackground, \.hasWallet, \.isViewerPremium,
        ]
        for flag in flags {
            let configuration = WidgetEngineConfiguration.small.with { value in flags.forEach { value[keyPath: $0] = $0 == flag } }
            let start = IsolatedWriter.payload([1, WidgetEngineInput.message(.start(html: "", config: configuration))])
            guard case let .message(.start(_, decoded))? = WidgetIsolatedPayload.input(start)?.input else { return XCTFail() }
            XCTAssertEqual(decoded, configuration)
        }
    }

    func testInputsOutsideTheirLimitsAreRefused() {
        let refused: [WidgetEngineInput] = [
            .message(.viewport(width: 4097, height: 1, dpr: 1)), .message(.contentSafeArea([1])), .message(.activationEvent("{}", gesture: 0)),
            .message(.answer(request: 1, answered: true, result: nil, failure: "TIMEOUT")), .message(.event(text((1 << 20) + 1))),
            .open(.engine(features: text(4097), backend: "nova"), client: 1), .open(.engine(features: "", backend: "nova"), client: 0),
            .open(.validator(theme: text(65), shared: true, icons: false), client: 1), .call(id: 0, .morph("")), .answer(query: 0, ""),
            .message(.start(html: text((4 << 20) + 1), config: .small)), .call(id: 1, .morph(text((4 << 20) + 1))), .answer(query: 1, text((4 << 20) + 1)),
        ]
        for (index, input) in refused.enumerated() { XCTAssertNil(WidgetIsolatedPayload.input(IsolatedWriter.payload([1, input])), "\(index)") }
        XCTAssertNil(WidgetIsolatedPayload.input(IsolatedWriter.payload([0, WidgetEngineInput.close])))
        let theme = IsolatedWriter.payload([1, WidgetEngineInput.message(.theme("light", params: ["a": "1", "b": "2"]))])
        XCTAssertNotNil(WidgetIsolatedPayload.input(theme))
        XCTAssertNil(WidgetIsolatedPayload.input(Data(theme.map { $0 == UInt8(ascii: "b") ? UInt8(ascii: "a") : $0 })))
    }

    func testCallbacksSurviveARoundTrip() {
        let callbacks: [WidgetEngineCallback] = WidgetEngineCallback.Signal.allCases.map { .signal($0) }
            + WidgetEngineCallback.Message.allCases.map { .message($0, "[\"a\\\"]\"]") }
            + WidgetEngineCallback.Wallet.allCases.map {
                .wallet(id: 3, $0, validUntil: 7, fields: ["from": "a"], messages: [["address": "b"], [:]], data: "d")
            } + [
                .bridge(.ready, []), .bridge(.openLink, ["https://a"]), .bridge(.openTelegramLink, ["https://t.me/a"]), .bridge(.haptic, ["selection"]),
                .bridge(.haptic, ["impact", "light"]), .ops("[{}]", canvas: Data([1])), .binaryOps(words: operations(1, words: 2), strings: Data([2]), canvas: nil), .query(id: 1, "{}"),
                .log(level: "warn", "я"), .diagnostic(kind: "boot", "ok"), .copyText("text"), .request(id: 2, data: "d", wallet: true),
                .storage(local: ["k": "v"], session: nil), .stats([Double](repeating: 0.5, count: 10)),
                .morphed(call: 4, false), .evaluated(call: 5, "v"), .evaluated(call: 6, nil), .died("why"),
            ]
        for callback in callbacks {
            XCTAssertEqual(WidgetEngineCallback((Data([9]) + callback.record).dropFirst()), callback)
            XCTAssertTrue(isExact(callback.record, WidgetEngineCallback.init), "\(callback)")
            XCTAssertEqual(callback.admitted, callback)
        }
        let reply = WidgetIsolatedPayload.encode([(7, 1, callbacks.map(\.record)), (8, 3, [callbacks[0].record])])
        XCTAssertEqual(WidgetIsolatedPayload.batches(reply)?.map(\.callbacks), [callbacks, [callbacks[0]]])
        XCTAssertTrue(isExact(reply, WidgetIsolatedPayload.batches))
        for (session, first, records) in [(7, 1, []), (7, 0, [callbacks[0].record]), (0, 1, [callbacks[0].record])] {
            XCTAssertNil(WidgetIsolatedPayload.batches(WidgetIsolatedPayload.encode([(session, first, records)])))
        }
        for (sessions, records) in [(257, 1), (1, 1025)] {
            let excess = Array(repeating: (session: 1, first: 1, records: Array(repeating: callbacks[0].record, count: records)), count: sessions)
            XCTAssertNil(WidgetIsolatedPayload.batches(WidgetIsolatedPayload.encode(excess)))
        }
        let golden: [UInt8] = [
            0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 7, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 1,
            0, 0, 0, 15, 5, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 2, 0x7b, 0x7d,
        ]
        XCTAssertEqual([UInt8](WidgetIsolatedPayload.encode([(7, 2, [WidgetEngineCallback.query(id: 1, "{}").record])])), golden)
        XCTAssertNil(WidgetEngineCallback(IsolatedWriter.payload([UInt8(8), "exec", ["rm"]])))
    }

    func testBatchLimits() {
        let most = (32 << 20) - 128, words = operations(200_000, words: 400_000), rest = Data(count: most - words.count)
        func list(_ count: Int) -> String { "[" + String(repeating: "0,", count: count - 1) + "0]" }
        let limits: [(allowed: WidgetEngineCallback, excess: WidgetEngineCallback)] = [
            (.binaryOps(words: words, strings: Data(), canvas: nil), .binaryOps(words: operations(200_001, words: 400_002), strings: Data(), canvas: nil)),
            (.binaryOps(words: words, strings: rest, canvas: nil), .binaryOps(words: words, strings: rest + Data([0]), canvas: nil)),
            (.binaryOps(words: words, strings: rest, canvas: nil), .binaryOps(words: words, strings: rest, canvas: Data([0]))),
            (.binaryOps(words: operations(1, words: 2), strings: Data(), canvas: nil), .binaryOps(words: operations(2, words: 3), strings: Data(), canvas: nil)),
            (.binaryOps(words: operations(0, words: 0), strings: Data(), canvas: nil), .binaryOps(words: Data(count: 8), strings: Data(), canvas: nil)),
            (.ops(list(200_000), canvas: nil), .ops(list(200_001), canvas: nil)),
            (.ops("[]", canvas: Data(count: most - 2)), .ops("[]", canvas: Data(count: most - 1))),
        ]
        for batch in [WidgetValidatorRequest(call: .binary, flag: true, words: words, strings: rest), .init(call: .ops, text: "[]", flag: true, canvas: Data(count: most - 2))] {
            let request = IsolatedWriter.payload([1, batch])
            XCTAssertLessThanOrEqual(request.count, IsolatedOperation.widgetValidate.maximumRequestBytes)
            XCTAssertEqual(WidgetIsolatedPayload.validatorRequest(request)?.request, batch)
        }
        XCTAssertGreaterThanOrEqual(IsolatedOperation.widgetValidate.maximumReplyBytes, IsolatedWriter.payload([1, Data()]).count + WidgetValidatorXPCInterface.maxReplyBytes)
        for (index, limit) in limits.enumerated() {
            XCTAssertEqual(limit.allowed.admitted, limit.allowed, "\(index)")
            XCTAssertNil(WidgetEngineCallback(limit.excess.record), "\(index)")
            XCTAssertEqual(limit.excess.admitted, .died("the widget callback payload was too large"), "\(index)")
        }
    }

    func testCallbackLimits() {
        func nested(_ depth: Int) -> String { String(repeating: "[", count: depth) + String(repeating: "]", count: depth) }
        func stats(_ count: Int, _ value: Double = 1) -> WidgetEngineCallback { .stats([Double](repeating: value, count: count)) }
        func wallet(_ fields: Int, _ messages: [[String: String]]) -> WidgetEngineCallback {
            .wallet(id: 1, .signData, validUntil: nil, fields: Dictionary(uniqueKeysWithValues: (0 ..< fields).map { ("\($0)", "") }), messages: messages, data: "d")
        }
        func payment(_ data: String, _ fields: [String: String] = [:], validUntil: Int? = nil) -> WidgetEngineCallback {
            .wallet(id: 1, .sendTransaction, validUntil: validUntil, fields: fields, messages: [], data: data)
        }
        let bulk = Array(repeating: ["payload": text(8192)], count: 127), room = (1 << 20) - wallet(0, bulk + [["payload": ""]]).record.count
        let limits: [(allowed: WidgetEngineCallback, excess: WidgetEngineCallback)] = [
            (.message(.listen, "\"" + text((1 << 20) - 2) + "\""), .message(.listen, "\"" + text((1 << 20) - 1) + "\"")),
            (.message(.anim, nested(24)), .message(.anim, nested(25))),
            (.message(.anim, "[]"), .message(.anim, "[]]")),
            (.message(.anim, "[\"[[\"]"), .message(.anim, "[\"[[]")),
            (.query(id: 1, "{}"), .query(id: 0, "{}")),
            (.bridge(.openLink, ["https://" + text(248)]), .bridge(.openLink, ["https://" + text(249)])),
            (.bridge(.openLink, ["HTTPS://a"]), .bridge(.openLink, ["file:///a"])),
            (.bridge(.openTelegramLink, ["https://t.me"]), .bridge(.openTelegramLink, [])),
            (.bridge(.openTelegramLink, ["https://t.me"]), .bridge(.openTelegramLink, ["http://t.me"])),
            (.bridge(.haptic, ["notification", "error"]), .bridge(.haptic, ["error", "error"])),
            (.bridge(.haptic, ["selection"]), .bridge(.haptic, ["impact"])),
            (.bridge(.ready, []), .bridge(.ready, ["a"])),
            (.copyText(String(repeating: "я", count: 256)), .copyText(text(257))),
            (.copyText("x"), .copyText("")),
            (.request(id: 1, data: text(64), wallet: false), .request(id: 1, data: text(65), wallet: false)),
            (.request(id: 1, data: "d", wallet: false), .request(id: 0, data: "d", wallet: false)),
            (.request(id: 1, data: "d", wallet: false), .request(id: 1, data: "", wallet: false)),
            (wallet(5, Array(repeating: [:], count: 255)), wallet(5, Array(repeating: [:], count: 256))),
            (wallet(5, [["payload": text(8192)]]), wallet(5, [["payload": text(8193)]])),
            (wallet(5, []), wallet(6, [])),
            (wallet(0, [Dictionary(uniqueKeysWithValues: (0 ..< 4).map { ("\($0)", "") })]), wallet(0, [Dictionary(uniqueKeysWithValues: (0 ..< 5).map { ("\($0)", "") })])),
            (payment("d", ["cell": text(8192)]), payment("d", ["cell": text(8193)])),
            (payment(text(64)), payment(text(65))),
            (payment("d"), payment("")),
            (wallet(0, bulk + [["payload": text(room)]]), wallet(0, bulk + [["payload": text(room + 1)]])),
            (payment("d", validUntil: 1), payment("d", validUntil: 0)),
            (.storage(local: ["k": text(4095)], session: nil), .storage(local: nil, session: ["k": text(4096)])),
            (stats(10), stats(9)),
            (stats(10), stats(10, .nan)),
        ]
        for (index, limit) in limits.enumerated() {
            XCTAssertEqual(limit.allowed.admitted, limit.allowed, "\(index)")
            XCTAssertNil(WidgetEngineCallback(limit.excess.record), "\(index)")
            XCTAssertEqual(limit.excess.admitted, .diagnostic(kind: "protocol-violation", "a callback outside its limits"), "\(index)")
        }
    }

    func testLongTextsAreCutToWholeCharacters() {
        let cuts: [(sent: WidgetEngineCallback, heard: WidgetEngineCallback)] = [
            (.log(level: text(65), String(repeating: "я", count: 2001)), .log(level: text(64), String(repeating: "я", count: 2000))),
            (.diagnostic(kind: text(65), "a" + String(repeating: "🙂", count: 1000)), .diagnostic(kind: text(64), "a" + String(repeating: "🙂", count: 999))),
            (.died(text(4001)), .died(text(4000))),
            (.log(level: text(65), ""), .log(level: text(64), "")),
            (.diagnostic(kind: text(65), ""), .diagnostic(kind: text(64), "")),
            (.evaluated(call: 1, text((1 << 20) + 1)), .evaluated(call: 1, nil)),
        ]
        for (index, cut) in cuts.enumerated() {
            XCTAssertNil(WidgetEngineCallback(cut.sent.record), "\(index)")
            XCTAssertEqual(cut.sent.admitted, cut.heard, "\(index)")
            XCTAssertEqual(cut.heard.admitted, cut.heard, "\(index)")
        }
    }
}
