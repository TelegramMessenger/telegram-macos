import XCTest
@testable import LocalAgent

final class AIAssistantActivityFactsTests: LocalAgentTestCase {
    private static let goalPrefix = "◎ Goal · "

    private func card(_ fields: [String: Any], steps: Int = 3) -> String {
        var object = fields
        object["steps"] = (0 ..< steps).map { ["t": "Reading messages", "e": "💬", "d": "Work Team · 20 messages", "s": 1, "k": "telegram.read_messages#\($0)"] as [String: Any] }
        object["total"] = steps
        return String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    private func object(_ data: String) -> [String: Any]? {
        return (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any]
    }

    private func oldFinishedTurn(_ data: String, now: Int32) -> Bool {
        guard let object = object(data), object["state"] as? String == "done", object["task"] == nil, object["keep"] == nil, (object["ti"] as? String)?.hasPrefix(AIAssistantActivityFactsTests.goalPrefix) != true, let end = (object["end"] as? NSNumber)?.int32Value else {
            return false
        }
        return Int64(now) - Int64(end) >= 1
    }

    private var corpus: [String] {
        return [
            card(["state": "running", "start": 1_700_000_000]),
            card(["state": "done", "start": 1_700_000_000, "end": 1_700_000_030, "ti": "Catching up on Work Team"]),
            card(["state": "done", "start": 1_700_000_000, "end": 1_700_000_030, "task": 7]),
            card(["state": "done", "start": 1_700_000_000, "end": 1_700_000_030, "task": NSNull()]),
            card(["state": "done", "start": 1_700_000_000, "end": 1_700_000_030, "keep": 1]),
            card(["state": "done", "start": 1_700_000_000, "end": 1_700_000_030, "ti": AIAssistantActivityFactsTests.goalPrefix + "ship it"]),
            card(["state": "done", "start": 1_700_000_000, "end": "1700000030"]),
            card(["state": "done", "start": 1_700_000_000]),
            card(["state": "stopped", "start": 1_700_000_000, "end": 1_700_000_030, "continue": 12]),
            card(["state": "failed", "start": 1_700_000_000, "end": 1_700_000_030, "ti": "Не получилось 🙈"]),
            card(["state": 1, "ti": 2, "task": "seven", "continue": "x"]),
            "{\"state\":\"runn\\u0069ng\"}",
            "{\"state\": \"running\", \"steps\": []}",
            "{\"state\":\"done\",\"end\":1700000030}",
            "[1, 2, 3]",
            "{\"state\":\"done\"",
            "not json",
            ""
        ]
    }

    func testFactsReadFromMemoryAreTheFactsOfAFreshParse() {
        AIAssistantActivityFacts.forgetAll()
        for data in corpus {
            let parsed = AIAssistantActivityFacts.parse(data)
            for _ in 0 ..< 3 {
                XCTAssertEqual(AIAssistantActivityFacts.read(data), parsed, data)
            }
            let old = object(data)
            let facts = AIAssistantActivityFacts.read(data)
            XCTAssertEqual(facts != nil, old != nil, data)
            XCTAssertEqual(facts?.isRunning == true, old?["state"] as? String == "running", data)
            XCTAssertEqual(AIAssistantActivityRuns.isRunning(data), old?["state"] as? String == "running", data)
            XCTAssertEqual(facts?.title, old?["ti"] as? String, data)
            XCTAssertEqual(facts?.task, old?["task"].flatMap { ($0 as? NSNumber)?.intValue }, data)
            XCTAssertEqual(facts?.hasTask == true, old?["task"] != nil, data)
            XCTAssertEqual(facts?.continueTarget, old?["continue"].flatMap { ($0 as? NSNumber)?.int32Value }, data)
            for now in [Int32(1_700_000_029), 1_700_000_030, 1_700_000_031, 1_700_009_999] {
                XCTAssertEqual(facts?.isFinishedTurn(now: now, settle: 1, goalPrefix: AIAssistantActivityFactsTests.goalPrefix) == true, oldFinishedTurn(data, now: now), "\(data) at \(now)")
            }
        }
        XCTAssertEqual(AIAssistantActivityFacts.read(corpus[0])?.isRunning, true)
        XCTAssertEqual(AIAssistantActivityFacts.read(corpus[11])?.isRunning, true, "an escaped letter is still the same word")
        XCTAssertEqual(AIAssistantActivityFacts.read(corpus[3])?.hasTask, true, "a task that is null is still a task key")
        XCTAssertNil(AIAssistantActivityFacts.read(corpus[3])?.task)
        XCTAssertEqual(AIAssistantActivityFacts.read(corpus[8])?.continueTarget, 12)
    }

    func testAFinishedCardIsParsedOnceAndARunningOneIsNeverKept() {
        AIAssistantActivityFacts.forgetAll()
        let done = card(["state": "done", "start": 1_700_000_000, "end": 1_700_000_030])
        for _ in 0 ..< 5 {
            _ = AIAssistantActivityFacts.read(done)
        }
        XCTAssertEqual(AIAssistantActivityFacts.rememberedCount, 1)
        for second in 0 ..< 50 {
            _ = AIAssistantActivityFacts.read(card(["state": "running", "start": 1_700_000_000 + second]))
        }
        XCTAssertEqual(AIAssistantActivityFacts.rememberedCount, 1, "a running card changes with every step, so keeping each version would only hold dead text")
        _ = AIAssistantActivityFacts.read("not json")
        XCTAssertEqual(AIAssistantActivityFacts.rememberedCount, 2, "text that isn't a card is not parsed again either")
    }

    func testTheMemoryOfCardsIsBounded() {
        AIAssistantActivityFacts.forgetAll()
        for second in 0 ..< AIAssistantActivityFacts.remembered + 40 {
            let data = card(["state": "done", "start": 1_700_000_000, "end": 1_700_000_000 + second], steps: 1)
            XCTAssertEqual(AIAssistantActivityFacts.read(data)?.end, Int32(1_700_000_000 + second))
        }
        XCTAssertLessThanOrEqual(AIAssistantActivityFacts.rememberedCount, AIAssistantActivityFacts.remembered)
        XCTAssertGreaterThan(AIAssistantActivityFacts.rememberedCount, 0)
    }

    func testCardsThatDifferOnlyInTheMiddleAreNotTakenForEachOther() {
        AIAssistantActivityFacts.forgetAll()
        let padding = String(repeating: "x", count: 200)
        let first = "{\"a\":\"\(padding)\",\"state\":\"done\",\"task\":1,\"z\":\"\(padding)\"}"
        let second = "{\"a\":\"\(padding)\",\"state\":\"fail\",\"task\":2,\"z\":\"\(padding)\"}"
        XCTAssertEqual(first.utf8.count, second.utf8.count)
        XCTAssertEqual(first.prefix(48), second.prefix(48))
        XCTAssertEqual(first.suffix(48), second.suffix(48))
        for _ in 0 ..< 3 {
            XCTAssertEqual(AIAssistantActivityFacts.read(first)?.state, "done")
            XCTAssertEqual(AIAssistantActivityFacts.read(first)?.task, 1)
            XCTAssertEqual(AIAssistantActivityFacts.read(second)?.state, "fail")
            XCTAssertEqual(AIAssistantActivityFacts.read(second)?.task, 2)
        }
        XCTAssertEqual(AIAssistantActivityFacts.rememberedCount, 2)
    }

    func testAnAbsurdEndTimeIsNotACrash() {
        let prefix = AIAssistantActivityFactsTests.goalPrefix
        let early = try? XCTUnwrap(AIAssistantActivityFacts.read("{\"state\":\"done\",\"end\":-2147483648}"))
        XCTAssertEqual(early?.isFinishedTurn(now: Int32.max, settle: 1, goalPrefix: prefix), true)
        let late = try? XCTUnwrap(AIAssistantActivityFacts.read("{\"state\":\"done\",\"end\":2147483647}"))
        XCTAssertEqual(late?.isFinishedTurn(now: Int32.min, settle: 1, goalPrefix: prefix), false)
        XCTAssertEqual(AIAssistantActivityFacts.read("{\"state\":\"done\",\"end\":1e40}")?.isFinishedTurn(now: 1_700_000_000, settle: 1, goalPrefix: prefix) != nil, true)
    }

    func testReadsFromSeveralThreadsAgree() {
        AIAssistantActivityFacts.forgetAll()
        let cards = (0 ..< 64).map { card(["state": $0 % 5 == 0 ? "running" : "done", "start": 1_700_000_000, "end": 1_700_000_000 + $0]) }
        let expected = cards.map(AIAssistantActivityFacts.parse)
        let wrong = NSLock()
        var mismatches = 0
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            for round in 0 ..< 40 {
                for (index, data) in cards.enumerated() where (index + round) % 2 == 0 {
                    if AIAssistantActivityFacts.read(data) != expected[index] {
                        wrong.lock()
                        mismatches += 1
                        wrong.unlock()
                    }
                }
            }
        }
        XCTAssertEqual(mismatches, 0)
    }

    func testBenchmarkOnePublishOfALongChat() {
        AIAssistantActivityFacts.forgetAll()
        let cards = (0 ..< 250).map { card(["state": "done", "start": 1_700_000_000, "end": 1_700_000_000 + $0, "ti": "Catching up on Work Team"], steps: 12) }
        let shown = Array(cards.suffix(25))
        let rounds = 20
        func time(_ body: () -> Void) -> TimeInterval {
            let began = Date()
            for _ in 0 ..< rounds {
                body()
            }
            return Date().timeIntervalSince(began) / Double(rounds)
        }
        var running = 0
        let parsing = time {
            for data in cards where AIAssistantActivityFacts.parse(data)?.isRunning == true {
                running += 1
            }
            for data in shown {
                for _ in 0 ..< 2 where AIAssistantActivityFacts.parse(data)?.title?.hasPrefix(AIAssistantActivityFactsTests.goalPrefix) == true {
                    running += 1
                }
                if AIAssistantActivityFacts.parse(data)?.isFinishedTurn(now: 1_700_009_999, settle: 1, goalPrefix: AIAssistantActivityFactsTests.goalPrefix) != true {
                    running += 1
                }
            }
        }
        let remembering = time {
            for data in cards where AIAssistantActivityFacts.read(data)?.isRunning == true {
                running += 1
            }
            for data in shown {
                for _ in 0 ..< 2 where AIAssistantActivityFacts.read(data)?.title?.hasPrefix(AIAssistantActivityFactsTests.goalPrefix) == true {
                    running += 1
                }
                if AIAssistantActivityFacts.read(data)?.isFinishedTurn(now: 1_700_009_999, settle: 1, goalPrefix: AIAssistantActivityFactsTests.goalPrefix) != true {
                    running += 1
                }
            }
        }
        XCTAssertEqual(running, 0)
        print(String(format: "activity facts for one publish of 250 cards (%d bytes each): parsing %.2f ms, remembered %.3f ms", cards[0].utf8.count, parsing * 1000, remembering * 1000))
        XCTAssertLessThan(remembering, parsing / 4, "reading a finished card again must cost far less than parsing it again")
    }
}
