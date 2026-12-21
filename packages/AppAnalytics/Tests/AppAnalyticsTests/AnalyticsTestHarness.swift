import XCTest
import TelegramCore
@testable import AppAnalytics

class AnalyticsFlowTestCase: XCTestCase {
    enum Revocation: CaseIterable { case disable, privatePresentation, sinkReset, accountChange }

    let owner = NSObject()
    var now: TimeInterval = 0
    var clockReads = 0
    var onClock: (() -> Void)?
    var sent: [[String: JSON]] = []
    var events: [(String, [String: JSON])] = []
    var logs: [String] = []

    override func setUp() {
        super.setUp()
        now = 0; clockReads = 0; onClock = nil; sent = []; events = []; logs = []
    }

    func hub(expectFlowEnd: Bool = true, clockStep: TimeInterval = 0, enabled: Bool = true) -> Analytics {
        let analytics = Analytics(clock: { [unowned self] in
            self.clockReads += 1; self.now += clockStep; self.onClock?(); return self.now
        })
        analytics.setSink({ [unowned self] name, value in
            if expectFlowEnd { XCTAssertEqual(name, AnalyticsEventName.flowEnd.rawValue) }
            if case let .dictionary(data) = value { self.sent.append(data); self.events.append((name, data)) }
        }, owner: owner)
        analytics.log = { [unowned self] in self.logs.append($0) }
        analytics.isEnabled = enabled
        return analytics
    }

    func ordinary(_ analytics: Analytics) -> AnalyticsContext { analytics.captureContext(owner: owner, privacy: .ordinary) }
    func scope(_ analytics: Analytics) -> AnalyticsScope? { analytics.policy.makeScope(owner: owner, privacy: .ordinary) }

    func revoke(_ analytics: Analytics, _ kind: Revocation, failMessage: String = "Revived") {
        switch kind {
        case .disable: analytics.isEnabled = false; analytics.isEnabled = true
        case .privatePresentation: let p = analytics.excludedContext().beginPresentation(); p.end()
        case .sinkReset: analytics.setSink(nil, owner: nil); analytics.setSink({ _, _ in XCTFail(failMessage) }, owner: owner)
        case .accountChange: analytics.setSink({ _, _ in XCTFail(failMessage) }, owner: NSObject())
        }
    }

    func incompatibleContexts(for analytics: Analytics, includeDifferentOwner: Bool = true) -> [AnalyticsContext] {
        let foreign = Analytics()
        foreign.setSink({ _, _ in XCTFail("Foreign hub received event") }, owner: owner); foreign.isEnabled = true
        var contexts = [analytics.excludedContext(), analytics.unresolvedContext(), ordinary(analytics)]
        if includeDifferentOwner { contexts.append(analytics.captureContext(owner: NSObject(), privacy: .ordinary)) }
        contexts.append(foreign.captureContext(owner: owner, privacy: .ordinary))
        return contexts
    }

    func stepNames(_ payload: [String: JSON]) -> [String] {
        guard case let .array(values)? = payload["steps"] else { return [] }
        return values.compactMap { guard case let .array(pair) = $0, case let .string(name)? = pair.first else { return nil }; return name }
    }

    func steps(_ index: Int? = nil) -> [String] {
        let idx = index ?? (sent.count - 1)
        return sent.indices.contains(idx) ? stepNames(sent[idx]) : []
    }

    func assertPayload(_ expected: [String: JSON?], steps expectedSteps: [String]? = nil, absent: [String] = [], at index: Int? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let idx = index ?? (sent.count - 1)
        guard sent.indices.contains(idx) else { XCTFail("Missing payload at \(idx)", file: file, line: line); return }
        let payload = sent[idx]
        for (key, value) in expected {
            if let value = value { XCTAssertEqual(payload[key], value, "key \(key)", file: file, line: line) }
            else { XCTAssertNil(payload[key], "key \(key)", file: file, line: line) }
        }
        for key in absent { XCTAssertNil(payload[key], "unexpected key \(key)", file: file, line: line) }
        if let expectedSteps = expectedSteps { XCTAssertEqual(stepNames(payload), expectedSteps, file: file, line: line) }
    }
}
