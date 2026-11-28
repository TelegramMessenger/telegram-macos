import XCTest
@testable import LocalAgent

final class LocalAgentTurnsTests: XCTestCase {
    func testTheStreamReportsItsTurnAndQueueAndCountsWhatItGot() {
        var events: [LocalAgentTurnEvent] = []
        var deltas: [String] = []
        var progress = 0
        let sink = LocalAgentTurnSink(clientTurn: "tg-1") { events.append($0) }
        let stream = LocalAgentTurnStream(sink: sink, onTranscript: { _ in }, onProgress: { _ in progress += 1 }, onDelta: { deltas.append($0) })
        let lines = [
            #"{"turn":"t-9","client_turn":"tg-1"}"#,
            #"{"queued":true,"position":2}"#,
            #"{"started":true}"#,
            #"{"progress":{"type":"tool","id":"a","status":"started"}}"#,
            #"{"delta":"Привет"}"#,
            #"{"transcript":"hi"}"#
        ].joined(separator: "\n") + "\n"
        stream.feed(Data(lines.utf8))
        XCTAssertEqual(events, [.turn("t-9"), .queued(2), .started])
        XCTAssertEqual(deltas, ["Привет"])
        XCTAssertEqual(progress, 1)
        XCTAssertNil(stream.final, "no final line yet")
        XCTAssertEqual(stream.attachBody?["turn"] as? String, "t-9")
        XCTAssertEqual(stream.attachBody?["after_text"] as? Int, "Привет".utf8.count)
        XCTAssertEqual(stream.attachBody?["after_events"] as? Int, 2)
        stream.feed(Data(#"{"reply":"Привет!"}"#.utf8 + [10]))
        XCTAssertEqual(stream.final?["reply"] as? String, "Привет!")
    }

    func testOutcomesOfAStreamOrAnAttach() {
        let noTranscript: (String) -> Void = { _ in }
        XCTAssertEqual(LocalAgentClient.outcome(.success((200, [:])), final: ["reply": "ok"], onTranscript: noTranscript), .success("ok"))
        XCTAssertEqual(LocalAgentClient.outcome(.success((200, [:])), final: ["delivered": "message"], onTranscript: noTranscript), .success(""), "a reply already posted to the chat drops the placeholder")
        XCTAssertEqual(LocalAgentClient.outcome(.success((404, ["error": LocalAgentClient.unknownTurn])), final: nil, onTranscript: noTranscript), .failure(.agent(LocalAgentClient.unknownTurn)))
        XCTAssertEqual(LocalAgentClient.outcome(.success((200, [:])), final: ["stopped": true], onTranscript: noTranscript), .failure(.stopped))
        XCTAssertTrue(LocalAgentClient.dropped(.success((200, [:])), final: nil), "a stream that ended without its last line dropped")
        XCTAssertTrue(LocalAgentClient.dropped(.failure(.transport("timed out")), final: nil))
        XCTAssertFalse(LocalAgentClient.dropped(.success((200, [:])), final: ["reply": "ok"]))
        XCTAssertFalse(LocalAgentClient.dropped(.success((503, [:])), final: nil))
        XCTAssertFalse(LocalAgentClient.dropped(.failure(.agent("no")), final: nil))
    }

    func testWhatARelaunchDoesWithATurnItLeftRunning() {
        let running = LocalAgentTurnInfo(id: "a", state: "running")
        let queued = LocalAgentTurnInfo(id: "b", state: "queued")
        let posted = LocalAgentTurnInfo(id: "c", state: "done", delivered: "message")
        let streamed = LocalAgentTurnInfo(id: "d", state: "done", delivered: "stream")
        let listed = [running, queued, posted, streamed]
        XCTAssertEqual(LocalAgentTurnRecovery.decide(turn: "a", listed: listed), .reattach)
        XCTAssertEqual(LocalAgentTurnRecovery.decide(turn: "b", listed: listed), .reattach)
        XCTAssertEqual(LocalAgentTurnRecovery.decide(turn: "c", listed: listed), .settleDone, "its reply is already a message in the chat")
        XCTAssertEqual(LocalAgentTurnRecovery.decide(turn: "d", listed: listed), .reattach, "the reply can be read again in case the app died before saving it")
        XCTAssertEqual(LocalAgentTurnRecovery.decide(turn: "saved-after-restart", listed: listed), .reattach, "Dictator may hold it as a saved message; the attach says so or answers unknown")
        XCTAssertEqual(LocalAgentTurnRecovery.decide(turn: "a", listed: nil), .interrupted, "Dictator can't be reached")
        XCTAssertEqual(LocalAgentTurnRecovery.decide(turn: nil, listed: listed), .interrupted)
        XCTAssertEqual(LocalAgentTurnInfo(["turn": "x", "state": "done", "delivered": "message", "client_turn": "tg"]), LocalAgentTurnInfo(id: "x", clientTurn: "tg", state: "done", delivered: "message"))
        XCTAssertNil(LocalAgentTurnInfo(["state": "done"]))
    }

    private func serve(_ path: String, _ responses: [(check: (String) -> Void, body: String)]) -> (Int32, XCTestExpectation) {
        unlink(path)
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        XCTAssertEqual(withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }, 0)
        XCTAssertEqual(Darwin.listen(server, 4), 0)
        let done = expectation(description: "served")
        DispatchQueue.global().async {
            for response in responses {
                let fd = accept(server, nil, nil)
                var on: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                var buffer = [UInt8](repeating: 0, count: 65536)
                let count = read(fd, &buffer, buffer.count)
                response.check(String(decoding: buffer.prefix(max(0, count)), as: UTF8.self))
                let head = "HTTP/1.1 200 OK\r\nContent-Type: application/x-ndjson\r\nConnection: close\r\n\r\n"
                let reply = head + response.body
                _ = reply.withCString { write(fd, $0, strlen($0)) }
                close(fd)
            }
            done.fulfill()
        }
        return (server, done)
    }

    func testADroppedStreamReattachesAndPicksUpWhereItLeft() {
        let path = NSTemporaryDirectory() + "la-turn-\(getpid()).sock"
        var sentTurn: String?
        var attach: [String: Any]?
        let (server, done) = serve(path, [
            (check: { request in
                sentTurn = request.contains("\"client_turn\":\"tg-5\"") ? "tg-5" : nil
            }, body: #"{"turn":"t-1","client_turn":"tg-5"}"# + "\n" + #"{"progress":{"type":"tool","id":"a","status":"started"}}"# + "\n" + #"{"delta":"Hel"}"# + "\n"),
            (check: { request in
                if let start = request.range(of: "\r\n\r\n") {
                    attach = (try? JSONSerialization.jsonObject(with: Data(request[start.upperBound...].utf8))) as? [String: Any]
                }
            }, body: #"{"turn":"t-1","state":"running"}"# + "\n" + #"{"delta":"lo"}"# + "\n" + #"{"reply":"Hello"}"# + "\n")
        ])
        defer {
            close(server)
            unlink(path)
        }
        var client = LocalAgentClient(socketPath: path, requirement: nil)
        var events: [LocalAgentTurnEvent] = []
        client.turnSink = LocalAgentTurnSink(clientTurn: "tg-5") { events.append($0) }
        var deltas: [String] = []
        var progress = 0
        let result = client.stream(chatKey: "42", text: "hi", onProgress: { _ in progress += 1 }, onDelta: { deltas.append($0) })
        wait(for: [done], timeout: 10)
        XCTAssertEqual(result, .success("Hello"))
        XCTAssertEqual(deltas, ["Hel", "lo"], "nothing shown twice")
        XCTAssertEqual(progress, 1)
        XCTAssertEqual(sentTurn, "tg-5")
        XCTAssertEqual(attach?["turn"] as? String, "t-1")
        XCTAssertEqual(attach?["after_text"] as? Int, 3)
        XCTAssertEqual(attach?["after_events"] as? Int, 1)
        XCTAssertEqual(events.first, .turn("t-1"))
    }

    func testAnOldTeleharnessStreamWithoutTurnsStillEndsAsBefore() {
        let path = NSTemporaryDirectory() + "la-turn-old-\(getpid()).sock"
        let (server, done) = serve(path, [(check: { _ in }, body: #"{"delta":"Hi"}"# + "\n")])
        defer {
            close(server)
            unlink(path)
        }
        let result = LocalAgentClient(socketPath: path, requirement: nil).stream(chatKey: "42", text: "hi", onDelta: { _ in })
        wait(for: [done], timeout: 5)
        XCTAssertEqual(result, .failure(.agent("HTTP 200")), "no turn id, so there is nothing to reattach to")
    }
}
