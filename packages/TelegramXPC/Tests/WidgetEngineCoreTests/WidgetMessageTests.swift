import Foundation
import WidgetEngineContract
import XCTest

final class WidgetMessageTests: XCTestCase {
    private func text(_ count: Int) -> String { String(repeating: "x", count: count) }

    private func configuration(in bytes: Data) -> WidgetEngineConfiguration? {
        guard case let .message(.start(_, configuration))? = WidgetEngineWire.input(bytes) else { return nil }
        return configuration
    }

    private func received(_ configuration: WidgetEngineConfiguration) -> WidgetEngineConfiguration? {
        self.configuration(in: WidgetEngineWire.encode(.start(html: "", config: configuration)))
    }

    func testMessagesSurviveARoundTrip() {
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
        let messages: [WidgetEngineMessage] = [
            .prewarm, .start(html: "<p>я</p>", config: configuration), .event("{}"), .activationEvent("{}", gesture: 3), .frame(-1.5),
            .viewport(width: 1, height: 2, dpr: 3), .resize("[]"), .theme("light", params: ["k": "v"]), .contentSafeArea([0, 1, 2, 3, 4, 5]),
            .data(chat: nil, public: "p"), .visible(true), .press(began: false), .stop("why"),
            .answer(request: 1, answered: true, result: "r", failure: nil), .answer(request: 2, answered: false, result: nil, failure: "TIMEOUT"),
            .collectGarbage,
        ]
        for (index, message) in messages.enumerated() {
            let bytes = WidgetEngineWire.encode(message)
            guard case let .message(decoded)? = WidgetEngineWire.input((Data([9]) + bytes).dropFirst()) else { XCTFail("\(index)"); continue }
            XCTAssertEqual(WidgetEngineWire.encode(decoded), bytes, "\(index)")
            for damaged in (0 ..< bytes.count).map({ Data(bytes.prefix($0)) }) + [bytes + Data([0])] { XCTAssertNil(WidgetEngineWire.input(damaged), "\(index)") }
        }
        XCTAssertEqual(received(configuration), configuration)
        let golden: [UInt8] = [5, 0, 0, 0, 2, 0x7b, 0x7d, 0, 0, 0, 0, 0, 0, 0, 3]
        XCTAssertEqual([UInt8](WidgetEngineWire.encode(.activationEvent("{}", gesture: 3))), golden)
    }

    func testEveryFlagOfAConfigurationHasItsOwnPlace() {
        let flags = [
            \WidgetEngineConfiguration.isVisible, \.isStrict, \.isProfile, \.isCopy, \.isPreview, \.canQuery, \.canQueryInBackground, \.hasWallet, \.isViewerPremium,
        ]
        for flag in flags {
            let configuration = WidgetEngineConfiguration.small.with { value in flags.forEach { value[keyPath: $0] = $0 == flag } }
            XCTAssertEqual(received(configuration), configuration)
        }
    }

    func testMalformedConfigurationsAreRefused() {
        let long = text(129)
        let changes: [(inout WidgetEngineConfiguration) -> Void] = [
            { $0.width = 4097 }, { $0.height = .nan }, { $0.scale = 0.5 }, { $0.theme = long }, { $0.locale = long }, { $0.cpuQuota = -1 },
            { $0.memoryLimitBytes = 0 }, { $0.maximumTimers = 4097 }, { $0.contentSafeArea = [0] }, { $0.chatType = "secret" },
            { $0.features = Set((0 ... 256).map(String.init)) }, { $0.features = [String(repeating: "x", count: 4097)] },
            { $0.localStorage = ["": String(repeating: "x", count: (1 << 20) + 1)] },
            { $0.publicData = String(repeating: "x", count: (1 << 20) + 1) }, { $0.viewerUsername = String(repeating: "x", count: 4097) },
            { $0.height = 16385 }, { $0.scale = 4.5 }, { $0.memoryLimitBytes = (512 << 20) + 1 }, { $0.contentSafeArea += [0] },
            { $0.localStorage = [String(repeating: "x", count: 4097): ""] }, { value in value.sessionStorage = Dictionary(uniqueKeysWithValues: (0 ... 4096).map { (String($0), "") }) },
        ]
        let limits: [(inout WidgetEngineConfiguration) -> Void] = [
            { $0.width = 4096 }, { $0.height = 16384 }, { $0.scale = 4 }, { $0.theme = String(repeating: "x", count: 64) },
            { $0.locale = String(repeating: "x", count: 128) }, { $0.cpuQuota = 1e9 }, { $0.memoryLimitBytes = 512 << 20 }, { $0.maximumTimers = 4096 },
            { $0.features = Set((0 ..< 256).map(String.init)) }, { $0.features = [String(repeating: "x", count: 4096)] },
            { $0.localStorage = [String(repeating: "x", count: 4096): String(repeating: "x", count: 1 << 20)] },
            { value in value.sessionStorage = Dictionary(uniqueKeysWithValues: (0 ..< 4096).map { (String($0), "") }) },
            { $0.publicData = String(repeating: "x", count: 1 << 20) }, { $0.viewerUsername = String(repeating: "x", count: 4096) },
        ]
        for (index, change) in limits.enumerated() { XCTAssertNotNil(received(.small.with(change)), "\(index)") }
        XCTAssertEqual(received(.small), .small)
        for (index, change) in changes.enumerated() {
            XCTAssertNil(received(.small.with(change)), "\(index)")
            XCTAssertFalse(WidgetEngineMessage.start(html: "", config: .small.with(change)).isAdmitted, "\(index)")
        }
    }

    func testMessagesOutsideTheirLimitsAreRefused() {
        let refused = [
            WidgetEngineWire.encode(.viewport(width: 4097, height: 1, dpr: 1)), WidgetEngineWire.encode(.contentSafeArea([1])),
            WidgetEngineWire.encode(.activationEvent("{}", gesture: 0)), WidgetEngineWire.encode(.event(text((1 << 20) + 1))),
            WidgetEngineWire.encode(.answer(request: 1, answered: true, result: nil, failure: "TIMEOUT")),
            WidgetEngineWire.encode(.start(html: text((4 << 20) + 1), config: .small)), WidgetEngineWire.encode(.morph(text((4 << 20) + 1))),
            WidgetEngineWire.encodeOpen(features: text(4097), backend: "nova"), WidgetEngineWire.encodeOpen(features: "", backend: text(65)),
        ]
        for (index, bytes) in refused.enumerated() { XCTAssertNil(WidgetEngineWire.input(bytes), "\(index)") }
        XCTAssertNotNil(WidgetEngineWire.input(WidgetEngineWire.encodeOpen(features: text(4096), backend: text(64))))
        let theme = WidgetEngineWire.encode(.theme("light", params: ["a": "1", "b": "2"]))
        XCTAssertNotNil(WidgetEngineWire.input(theme))
        XCTAssertNil(WidgetEngineWire.input(Data(theme.map { $0 == UInt8(ascii: "b") ? UInt8(ascii: "a") : $0 })))
    }
}

private extension WidgetEngineConfiguration {
    static let small = WidgetEngineConfiguration(width: 320, height: 200, scale: 2, theme: "light")

    func with(_ change: (inout Self) -> Void) -> Self {
        var copy = self
        change(&copy)
        return copy
    }
}
