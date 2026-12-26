import Foundation
import LoomCore
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import SettingsRules

final class ProxyChecksTests: XCTestCase {
    private static let key = Data(0 ..< 16)
    private let socks = ProxyServerSettings(host: "socks.example.com", port: 1080, connection: .socks5(username: "user", password: "word"))
    private let plain = ProxyServerSettings(host: "192.0.2.7", port: 1081, connection: .socks5(username: nil, password: nil))
    private let relay = ProxyServerSettings(host: "relay.example.com", port: 443, connection: .web(secret: key, path: ""))
    private let office = ProxyServerSettings(host: "relay.example.com", port: 443, connection: .web(secret: key, path: "office"))
    private let online = ConnectionStatus.online(proxyAddress: nil), updating = ConnectionStatus.updating(proxyAddress: nil)
    private let waits = ConnectionStatus.connecting(proxyAddress: nil, proxyHasConnectionIssues: true)

    private func settings(_ servers: [ProxyServerSettings], active: ProxyServerSettings? = nil) -> ProxySettings {
        ProxySettings(enabled: active != nil, servers: servers, activeServer: active, useForCalls: false)
    }

    func testEveryServerIsCheckedOnceAndLateAnswersChangeNothing() {
        var plan = ProxyCheckPlan()
        XCTAssertEqual(plan.update(settings([socks, relay]), online), [socks, relay])
        XCTAssertEqual(plan.update(settings([socks, relay]), updating), [])
        plan.finish(socks, .works(0.1))
        plan.finish(socks, .fails(.silent))
        XCTAssertEqual(plan.results, [socks: .works(0.1)], "a second answer to one question")
        XCTAssertEqual(plan.update(settings([socks, office]), online), [office], "an edited server is a new one")
        plan.finish(relay, .works(0.2))
        XCTAssertEqual(plan.results, [socks: .works(0.1)], "the answer for the server before the edit")
        plan.finish(office, .fails(.secret))
        XCTAssertEqual(plan.update(settings([socks, office, relay]), online), [relay])
        XCTAssertEqual(plan.update(settings([]), online), [])
        XCTAssertTrue(plan.results.isEmpty)
    }

    func testAServerInUseIsCheckedEvenWhenItIsNotSaved() {
        var plan = ProxyCheckPlan()
        XCTAssertEqual(plan.update(settings([socks], active: relay), waits), [socks, relay])
        plan.finish(relay, .fails(.login))
        XCTAssertEqual(plan.failure(of: relay), .login)
    }

    func testAServerThatFailedIsCheckedAgainWhenItIsChosenAndWhenItConnects() {
        var plan = ProxyCheckPlan()
        _ = plan.update(settings([socks, relay]), online)
        plan.finish(socks, .works(0.1))
        plan.finish(relay, .fails(.unreachable))
        XCTAssertEqual(plan.update(settings([socks, relay], active: socks), waits), [])
        XCTAssertEqual(plan.update(settings([socks, relay], active: relay), waits), [relay])
        XCTAssertEqual(plan.failure(of: relay), .unreachable, "the last answer stays until the next one")
        plan.finish(relay, .fails(.silent))
        XCTAssertEqual(plan.update(settings([socks, relay], active: relay), waits), [])
        XCTAssertEqual(plan.update(settings([socks, relay], active: relay), online), [relay])
        XCTAssertEqual(plan.update(settings([socks, relay], active: relay), updating), [])
    }

    func testTheServerInUseIsAskedAgainUntilItConnects() {
        var plan = ProxyCheckPlan()
        XCTAssertEqual(plan.retry(), [], "nothing is in use")
        _ = plan.update(settings([socks, relay], active: relay), waits)
        XCTAssertEqual(plan.retry(), [], "the first answer is still on its way")
        plan.finish(relay, .fails(.silent))
        XCTAssertEqual(plan.retry(), [relay])
        XCTAssertEqual(plan.retry(), [])
        plan.finish(relay, .fails(.certificate))
        plan.finish(socks, .fails(.login))
        XCTAssertEqual([relay, socks, plain].map(plan.failure), [.certificate, .login, nil])
        _ = plan.update(settings([socks, relay], active: relay), online)
        XCTAssertEqual([relay, socks].map(plan.failure), [nil, .login], "a connection says more than an old answer")
        XCTAssertEqual(plan.retry(), [])
    }

    func testAnAnswerBecomesATimeOrAReason() {
        XCTAssertEqual(ProxyCheckResult(answer: 0), .works(0))
        XCTAssertEqual(ProxyCheckResult(answer: 250), .works(0.25))
        for failure in ProxyFailure.allCases { XCTAssertEqual(ProxyCheckResult(answer: -failure.rawValue), .fails(failure)) }
        for unknown in [-11, .min] as [Int32] { XCTAssertEqual(ProxyCheckResult(answer: unknown), .fails(.lost)) }
    }

    func testTheRecordCarriesTheStatusAndTheReason() {
        var plan = ProxyCheckPlan()
        _ = plan.update(settings([socks, relay, plain]), online)
        plan.finish(socks, .works(0.2))
        plan.finish(relay, .fails(.certificate))
        func record(_ server: ProxyServerSettings) -> LoomRecord? {
            proxyServerRecord(server, id: "a", settings: plan.settings, network: "online", status: plan.status(of: server), failure: plan.failure(of: server)).record
        }
        XCTAssertEqual([socks, relay, plain].map { record($0)?["availability"] }, ["available", "unavailable", "checking"])
        XCTAssertEqual([socks, relay, plain].map { record($0)?["failure"] }, [.null, "ProxySettings.Error.Certificate", .null])
        _ = plan.update(settings([socks], active: relay), waits)
        let page = proxyServersRecord(plan.settings, plan.connection, id: \.host, status: plan.status, failure: plan.failure).record
        XCTAssertEqual(page?["saved"]?.asList?.map { $0.record?["id"] }, ["socks.example.com"])
        XCTAssertEqual(page?["active"]?.record?["failure"], "ProxySettings.Error.Certificate")
        XCTAssertEqual(page?["active"]?.record?["network"], "connecting")
    }

    func testEveryReasonHasItsOwnTextThatNamesTheServer() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Telegram-Mac/en.lproj/Localizable.strings").standardized
        let lines = try String(contentsOf: file, encoding: .utf16).components(separatedBy: "\n")
        let texts = ProxyFailure.allCases.compactMap { failure in lines.first { $0.hasPrefix("\"\(failure.textKey)\" = ") } }
        XCTAssertEqual(texts.count, 10)
        XCTAssertEqual(Set(texts).count, 10)
        XCTAssertTrue(texts.allSatisfy { $0.components(separatedBy: "%@").count == 2 })
    }

    func testTheWatchStopsAskingForServersThatAreGoneAndWhenItEnds() throws {
        var asked: [ProxyServerSettings] = [], stopped: [ProxyServerSettings] = [], answers: [ProxyServerSettings: ValuePipe<ProxyCheckResult>] = [:], last = ProxyCheckPlan()
        let stored = ValuePromise(settings([socks, relay]))
        var watch: ProxyCheckWatch? = ProxyCheckWatch(stored.get(), .single(waits), check: { server in
            let pipe = ValuePipe<ProxyCheckResult>()
            answers[server] = pipe
            return pipe.signal() |> beforeStarted { asked.append(server) } |> afterDisposed { stopped.append(server) }
        }, changed: { last = $0 })
        XCTAssertNil(try XCTUnwrap(watch).pulse)
        XCTAssertEqual(Set(asked), [socks, relay])
        answers[socks]?.putNext(.works(0.25))
        XCTAssertEqual(last.results, [socks: .works(0.25)])
        stored.set(settings([socks, office]))
        XCTAssertEqual(asked.last, office)
        XCTAssertEqual(stopped, [relay])
        watch = nil
        XCTAssertEqual(Set(stopped), [socks, relay, office])
        answers[office]?.putNext(.works(0.5))
        XCTAssertEqual(last.results, [socks: .works(0.25)])
    }

    func testTheWatchAsksAgainUntilTheConnectionIsThere() throws {
        let connection = ValuePromise(waits), again = expectation(description: "asked again")
        var count = 0
        let watch = ProxyCheckWatch(.single(settings([relay], active: relay)), connection.get(), every: 0.02, check: { _ in
            count += 1
            if count == 3 { again.fulfill() }
            return .single(.fails(.silent))
        }, changed: { _ in })
        wait(for: [again], timeout: 20)
        let pulse = ObjectIdentifier(try XCTUnwrap(watch.pulse))
        connection.set(.waitingForNetwork)
        XCTAssertEqual(watch.pulse.map(ObjectIdentifier.init), pulse)
        connection.set(online)
        XCTAssertNil(watch.pulse)
        let last = count
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(count, last, "a connection ends the questions")
        connection.set(waits)
        XCTAssertNotNil(watch.pulse)
        connection.set(updating)
        XCTAssertNil(watch.pulse)
    }
}
