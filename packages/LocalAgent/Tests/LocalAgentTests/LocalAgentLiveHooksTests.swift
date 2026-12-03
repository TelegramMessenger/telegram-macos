import XCTest
import SwiftSignalKit
@testable import LocalAgent

final class LocalAgentLiveHooksTests: LocalAgentTestCase {
    private let client = LocalAgentClient(requirement: "identifier \"org.telegram.agent-harness\" and anchor apple generic and certificate leaf[subject.OU] = \"6N38VWS5BX\"")
    private let chat: Int64 = 1
    private var hookId: Int?

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOCAL_AGENT_LIVE_HOOKS"] == "1", "set LOCAL_AGENT_LIVE_HOOKS=1 with Dictator running")
        try XCTSkipUnless(client.isAvailable, "Dictator is not running")
    }

    override func tearDown() {
        if let hookId {
            _ = client.command("/hooks remove \(hookId)")
        }
    }

    func testGrammarHookRewritesWhatTelegramSendsInItsChatOnly() throws {
        let arguments = try JSONSerialization.data(withJSONObject: ["event": "before_send", "instructions": "Fix grammar, spelling and punctuation; change nothing else.", "chats": [String(chat)], "title": "Live grammar test"])
        let reply = try XCTUnwrap(try client.command("/tool tasks/create_hook " + String(decoding: arguments, as: UTF8.self)).get())
        let id = try XCTUnwrap(reply.range(of: #""id" : ([0-9]+)"#, options: .regularExpression).flatMap { Int(reply[$0].split(separator: " ").last ?? "") }, reply)
        hookId = id

        let listed = try client.appHooks().get()
        let hook = try XCTUnwrap(listed.hooks.first { $0.id == id })
        XCTAssertEqual(hook.event, .beforeSend)
        XCTAssertTrue(hook.applies(to: chat))
        XCTAssertFalse(hook.applies(to: chat + 1))
        XCTAssertGreaterThan(listed.version, 0)

        let started = Date()
        let fixed = try client.runAppHooks(event: .beforeSend, chat: chat, text: "i has a apple and we goes home tomorow").get()
        let seconds = Date().timeIntervalSince(started)
        print("LIVE before_send \(String(format: "%.2f", seconds)) s: \(fixed.text)")
        XCTAssertTrue(fixed.changed)
        XCTAssertEqual(fixed.hooks, [id])
        XCTAssertTrue(fixed.text.contains("have an apple"), fixed.text)
        XCTAssertTrue(fixed.text.contains("tomorrow"), fixed.text)
        XCTAssertLessThan(seconds, Double(LocalAgentAppHook.timeout))

        let tagged = try client.runAppHooks(event: .beforeSend, chat: chat, text: "<f0>i</f0> has a <f1>apple</f1>").get()
        XCTAssertTrue(tagged.text.contains("<f0>I</f0>") && tagged.text.contains("<f1>apple</f1>"), tagged.text)

        let elsewhere = try client.runAppHooks(event: .beforeSend, chat: chat + 1, text: "i has a apple").get()
        XCTAssertFalse(elsewhere.changed)
        XCTAssertEqual(elsewhere.text, "i has a apple")

        let editing = try client.runAppHooks(event: .beforeEdit, chat: chat, text: "i has a apple").get()
        XCTAssertFalse(editing.changed, "a before_send hook doesn't touch edits")

        XCTAssertNotNil(try client.command("/hooks pause \(id)").get())
        let paused = try client.runAppHooks(event: .beforeSend, chat: chat, text: "i has a apple").get()
        XCTAssertFalse(paused.changed, "a paused hook sends the text as typed")
    }

    private func createHook(_ title: String) throws -> Int {
        let arguments = try JSONSerialization.data(withJSONObject: ["event": "before_send", "instructions": "Fix grammar, spelling and punctuation; change nothing else.", "chats": [String(chat)], "title": title])
        let reply = try XCTUnwrap(try client.command("/tool tasks/create_hook " + String(decoding: arguments, as: UTF8.self)).get())
        return try XCTUnwrap(reply.range(of: #""id" : ([0-9]+)"#, options: .regularExpression).flatMap { Int(reply[$0].split(separator: " ").last ?? "") }, reply)
    }

    private func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() {
                return true
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return condition()
    }

    func testTheAssistantServicePicksUpANewHookAndRunsItTheWayTheSendGateDoes() throws {
        let suite = "LocalAgentLiveHooksTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = self.client
        let service = AIAssistantService(defaults: defaults, passcodeGate: LocalAgentPasscodeGate(locked: false), makeClient: { client })
        service.start()
        defer { service.stop() }
        XCTAssertTrue(waitUntil(6) { service.currentConnection.status?.ready == true }, "the service sees a ready Dictator")
        XCTAssertTrue(service.appHooks(.beforeSend, chat: chat).isEmpty)

        let id = try createHook("Live service test")
        hookId = id
        XCTAssertTrue(waitUntil(6) { service.appHooks(.beforeSend, chat: self.chat).map(\.id) == [id] }, "a new hook reaches the app within a status poll")
        XCTAssertTrue(service.hasAppHooks)
        XCTAssertTrue(service.appHooks(.beforeSend, chat: chat + 1).isEmpty, "the gate skips chats the hook doesn't cover")
        XCTAssertTrue(service.appHooks(.beforeEdit, chat: chat).isEmpty)

        let done = DispatchSemaphore(value: 0)
        var outcome: Result<LocalAgentAppHookResult, LocalAgentError>?
        let disposable = service.runAppHooks(.beforeSend, chat: chat, text: "she dont know where is the station").start(next: { outcome = .success($0) }, error: { outcome = .failure($0); done.signal() }, completed: { done.signal() })
        defer { disposable.dispose() }
        XCTAssertEqual(done.wait(timeout: .now() + .seconds(LocalAgentAppHook.timeout)), .success)
        let result = try XCTUnwrap(outcome).get()
        print("LIVE service before_send: \(result.text)")
        XCTAssertTrue(result.changed)
        XCTAssertTrue(result.text.lowercased().contains("doesn't know") || result.text.lowercased().contains("does not know"), result.text)

        _ = client.command("/hooks remove \(id)")
        hookId = nil
        XCTAssertTrue(waitUntil(6) { service.appHooks(.beforeSend, chat: self.chat).isEmpty }, "a removed hook stops gating sends")
    }
}
