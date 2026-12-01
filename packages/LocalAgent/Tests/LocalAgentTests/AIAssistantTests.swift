import XCTest
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import LocalAgent

final class AIAssistantMarkdownTests: XCTestCase {
    func testLongChatsOpenWithTheLatestPageAndLoadOlderPages() {
        let records = (1 ... 130).map { AIAssistantRecord(id: Int32($0), outgoing: $0 % 2 == 0, text: "m\($0)", date: Int32($0)) }
        XCTAssertEqual(AIAssistantHistory.firstShown(records, page: 50, unread: 0), 81, "opens with the newest 50")
        XCTAssertEqual(AIAssistantHistory.firstShown(records, page: 50, unread: 70), 51, "keeps every unread message plus some context")
        XCTAssertEqual(AIAssistantHistory.firstShown(Array(records.prefix(20)), page: 50, unread: 0), 1)
        XCTAssertNil(AIAssistantHistory.firstShown([], page: 50, unread: 0))
        XCTAssertEqual(AIAssistantHistory.earlierPage(records, oldestShown: 81, page: 50), 31)
        XCTAssertEqual(AIAssistantHistory.earlierPage(records, oldestShown: 31, page: 50), 1)
        XCTAssertNil(AIAssistantHistory.earlierPage(records, oldestShown: 1, page: 50), "nothing older to load")
        XCTAssertNil(AIAssistantHistory.earlierPage(records, oldestShown: nil, page: 50))
    }

    func testCompactionConcealsEarlierMessagesOnlyAfterItsAnimation() {
        var records = (1 ... 24).map { AIAssistantRecord(id: Int32($0), outgoing: $0 % 2 == 0, text: "m\($0)", date: Int32($0)) }
        records.append(AIAssistantRecord(id: 25, outgoing: false, text: "", date: 25, widget: AIAssistantRecord.Widget(html: "compact", width: 0, height: 0, data: "running")))
        records.append(AIAssistantRecord(id: 26, outgoing: true, text: "after", date: 26))
        let isCompact: (AIAssistantRecord) -> Bool = { $0.widget?.html == "compact" }
        let isDone: (AIAssistantRecord) -> Bool = { $0.widget?.data == "done" }
        XCTAssertNil(AIAssistantHistory.concealPoint(records, isCompact: isCompact, isDone: isDone), "nothing is hidden while compacting")
        records[24].widget?.data = "done"
        let point = AIAssistantHistory.concealPoint(records, isCompact: isCompact, isDone: isDone)
        XCTAssertEqual(point, 24, "the 24 earlier messages go behind the compaction")
        XCTAssertEqual(AIAssistantHistory.shownStart(records, oldestShown: 1, concealPoint: point, showsEarlier: false, concealing: true), 0, "earlier messages stay while they dissolve")
        XCTAssertEqual(AIAssistantHistory.shownStart(records, oldestShown: 1, concealPoint: point, showsEarlier: false, concealing: false), 24, "then the compaction row is the first shown")
        XCTAssertEqual(AIAssistantHistory.shownStart(records, oldestShown: 1, concealPoint: point, showsEarlier: true, concealing: false), 0, "Show earlier brings them back")
        XCTAssertEqual(AIAssistantHistory.shownStart(records, oldestShown: 26, concealPoint: point, showsEarlier: true, concealing: false), 25, "paging still applies")
        XCTAssertNil(AIAssistantHistory.concealPoint(Array(records[24...]), isCompact: isCompact, isDone: isDone), "nothing earlier to hide")
        records.append(AIAssistantRecord(id: 27, outgoing: false, text: "", date: 27, widget: AIAssistantRecord.Widget(html: "compact", width: 0, height: 0, data: "running")))
        XCTAssertNil(AIAssistantHistory.concealPoint(records, isCompact: isCompact, isDone: isDone), "a newer compaction in progress keeps everything shown")
    }

    func testItalicStrikeSpoilerAndQuotes() {
        let parsed = AIAssistantMarkdown.parse("__soft__ ~~old~~ ||secret|| snake_case_name\n> quoted line\nnot a > quote")
        XCTAssertEqual(parsed.text, "soft old secret snake_case_name\nquoted line\nnot a > quote")
        let types = parsed.entities.map { "\($0.type)" }
        XCTAssertEqual(types, ["Italic", "Strikethrough", "Spoiler", "BlockQuote(isCollapsed: false)"])
        XCTAssertEqual(parsed.entities.last?.range, 32 ..< 43)
    }

    func testBoldCodeAndLinks() {
        let parsed = AIAssistantMarkdown.parse("Use **bold**, `code` and [docs](https://example.com).")
        XCTAssertEqual(parsed.text, "Use bold, code and docs.")
        XCTAssertEqual(parsed.entities.map(\.range), [4 ..< 8, 10 ..< 14, 19 ..< 23])
        XCTAssertEqual(parsed.entities.map(\.type), [.Bold, .Code, .TextUrl(url: "https://example.com")])
    }

    func testReplyContextQuotesTheRepliedMessage() {
        let own = AIAssistantRecord(id: 3, outgoing: true, text: "make a voxel dog", date: 1, attachment: AIAssistantRecord.Attachment(fileName: "a", name: "dog.jpg", mimeType: "image/jpeg", size: 10))
        let context = AIAssistantHistory.replyContext(own)
        XCTAssertTrue(context.contains("their own earlier message"))
        XCTAssertTrue(context.contains("make a voxel dog; attached file dog.jpg"))
        let reply = AIAssistantHistory.replyContext(AIAssistantRecord(id: 4, outgoing: false, text: String(repeating: "x", count: 900), date: 2))
        XCTAssertTrue(reply.contains("your earlier reply"))
        XCTAssertTrue(reply.contains(String(repeating: "x", count: 800) + "…"))
        let old = try? JSONDecoder().decode(AIAssistantRecord.self, from: Data(#"{"id":1,"outgoing":true,"text":"hi","date":1,"kind":"text"}"#.utf8))
        XCTAssertNotNil(old, "history saved before replies still loads")
        XCTAssertNil(old?.replyTo)
    }

    func testPersonLinksBecomeMentions() {
        let parsed = AIAssistantMarkdown.parse("[Roman](tg://user?id=42) and [chat](tg://user?id=-5) said hi")
        XCTAssertEqual(parsed.text, "Roman and [chat](tg://user?id=-5) said hi")
        XCTAssertEqual(parsed.entities.first?.type, .TextMention(peerId: PeerId(42)))
        XCTAssertEqual(parsed.entities.first?.range, 0 ..< 5)
    }

    func testACodeBlockWrittenWithWindowsLineEndsKeepsItsLanguage() {
        for display in [false, true] {
            let parsed = AIAssistantMarkdown.parse("Run:\r\n```bash\r\necho hi\r\n```\r\nDone", display: display)
            XCTAssertEqual(parsed.entities.first?.type, .Pre(language: "bash"), "display \(display)")
            for input in ["```\r\ncode\r\n```", "```two words\r\ncode\r\n```", "```. \r\ncode\r\n```", "```swift \r\nlet a = 1\r\n```\r\n**b**"] {
                let unix = input.replacingOccurrences(of: "\r\n", with: "\n")
                XCTAssertEqual(AIAssistantMarkdown.parse(input, display: display).entities.map(\.type), AIAssistantMarkdown.parse(unix, display: display).entities.map(\.type), "\(input.debugDescription) reads like the same text with Unix line ends, display \(display)")
            }
        }
    }

    func testFencedCodeKeepsLanguage() {
        let parsed = AIAssistantMarkdown.parse("Run:\n```bash\necho hi\n```\nDone")
        XCTAssertEqual(parsed.text, "Run:\necho hi\nDone")
        XCTAssertEqual(parsed.entities.first?.type, .Pre(language: "bash"))
        XCTAssertEqual(parsed.entities.first?.range, 5 ..< 12)
    }

    func testHeadingsBecomeBold() {
        let parsed = AIAssistantMarkdown.parse("## Summary\nAll good")
        XCTAssertEqual(parsed.text, "Summary\nAll good")
        XCTAssertEqual(parsed.entities.first?.type, .Bold)
        XCTAssertEqual(parsed.entities.first?.range, 0 ..< 7)
    }

    func testReplyToAWidgetCarriesItsContent() {
        var record = AIAssistantRecord(id: 1, outgoing: false, text: "", date: 1)
        record.widget = .init(html: "<html><style>td{color:red}</style><script>var x=1</script><table><tr><td>PR #12 Fix login</td><td>open</td></tr></table></html>", width: 0, height: 0, name: "prs")
        let fromHTML = AIAssistantHistory.replyContext(record)
        XCTAssertTrue(fromHTML.contains("widget prs; its content: PR #12 Fix login open"), fromHTML)
        XCTAssertFalse(fromHTML.contains("var x"))
        XCTAssertFalse(fromHTML.contains("color:red"))
        record.widget = .init(html: "<div id=app></div>", width: 0, height: 0, name: "prs", data: "{\"items\":[\"PR #12\"]}")
        XCTAssertTrue(AIAssistantHistory.replyContext(record).contains("its content: {\"items\":[\"PR #12\"]}"))
        record.widget = .init(html: String(repeating: "<p>row</p>", count: 2000), width: 0, height: 0)
        XCTAssertTrue(AIAssistantHistory.replyContext(record).contains("…»"))
    }

    func testFormulasWantPage() {
        for text in ["\\(\\displaystyle e^{i\\pi} + 1 = 0\\)", "Euler: $e^{i\\pi}+1=0$", "where $\\alpha$ is small", "\\[\nx^2\n\\]", "$$a^2$$"] {
            XCTAssertTrue(AIAssistantMarkdown.wantsPage(text), text)
        }
        for text in ["costs $5 and $10", "`$x^2$` in code", "echo $PATH_X and $HOME", "plain (x)", "```\n\\(x\\)\n```"] {
            XCTAssertFalse(AIAssistantMarkdown.wantsPage(text), text)
        }
    }

    func testBareLinksAreDetectedAndUnclosedMarkersStay() {
        let parsed = AIAssistantMarkdown.parse("See https://telegram.org and 2 ** 3")
        XCTAssertEqual(parsed.text, "See https://telegram.org and 2 ** 3")
        XCTAssertEqual(parsed.entities.map(\.type), [.Url])
    }

    func testUrlInCodeSpanBecomesALink() {
        let parsed = AIAssistantMarkdown.parse("Live at `https://app1.tgcloud.ai/` via `npx tgcloud push`")
        XCTAssertEqual(parsed.text, "Live at https://app1.tgcloud.ai/ via npx tgcloud push")
        XCTAssertEqual(parsed.entities.map(\.type), [.Url, .Code])
        XCTAssertEqual(parsed.entities.first?.range, 8 ..< 32)
    }

    func testEmojiOffsetsAreUTF16() {
        let parsed = AIAssistantMarkdown.parse("👋 **hi**")
        XCTAssertEqual(parsed.text, "👋 hi")
        XCTAssertEqual(parsed.entities.first?.range, 3 ..< 5)
    }
}

final class AIAssistantHistoryTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ai-assistant-tests-\(UUID().uuidString)")
        AIAssistantTestStorage.configure(directory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    func testARecordNumberIsNotGivenAgainWhileTheChatIsOpen() {
        let history = AIAssistantHistory(directory: directory)
        let first = history.append(outgoing: true, text: "question")
        let second = history.append(outgoing: false, text: "answer")
        history.remove(ids: [second.id])
        let third = history.append(outgoing: false, text: "another answer")
        XCTAssertGreaterThan(third.id, second.id, "whatever still refers to the removed answer by its number must not find this one")
        history.clear()
        let fourth = history.append(outgoing: true, text: "after clearing")
        XCTAssertGreaterThan(fourth.id, third.id)
        XCTAssertGreaterThan(first.id, 0)
        let reopened = AIAssistantHistory(directory: directory)
        XCTAssertEqual(reopened.append(outgoing: false, text: "next").id, fourth.id + 1)
    }

    func testARecordWithTheLargestNumberDoesNotStopTheChat() {
        let history = AIAssistantHistory(directory: directory)
        history.append(outgoing: true, text: "one")
        history.update(id: 1) { $0 = AIAssistantRecord(id: Int32.max, outgoing: $0.outgoing, text: $0.text, date: $0.date, kind: $0.kind) }
        XCTAssertEqual(history.append(outgoing: false, text: "two").id, Int32.max, "a damaged file must not be able to crash the app at the next message")
    }

    func testARecordNumberIsNotGivenAgainInAChatOpenedFromItsFile() {
        let written = AIAssistantHistory(directory: directory)
        written.append(outgoing: true, text: "question")
        written.append(outgoing: false, text: "answer")
        let last = written.append(outgoing: false, text: "a card")
        AIAssistantHistory.flushAll()

        let history = AIAssistantHistory(directory: directory)
        XCTAssertEqual(history.records.map(\.id), written.records.map(\.id))
        history.remove(ids: [last.id])
        let next = history.append(outgoing: false, text: "another")
        XCTAssertGreaterThan(next.id, last.id, "a job that still updates the removed card by its number must not find this record")
        history.clear()
        XCTAssertGreaterThan(history.append(outgoing: true, text: "after clearing").id, next.id)
    }

    func testNumbersAHealthyFileCannotHaveAreGivenAgainInOrder() {
        let written = AIAssistantHistory(directory: directory)
        for text in ["one", "two", "three", "four"] {
            written.append(outgoing: text == "one", text: text)
        }
        written.update(id: 2) { $0.id = 3 }
        written.update(id: 4) { $0.id = Int32.max; $0.replyTo = 3 }
        written.update(id: 1) { $0.replyTo = 77 }
        AIAssistantHistory.flushAll()

        let history = AIAssistantHistory(directory: directory)
        XCTAssertEqual(history.records.map(\.text), ["one", "two", "three", "four"])
        XCTAssertEqual(history.records.map(\.id), [1, 2, 3, 4], "two records with one number, or a number no chat can reach, would be mixed up by everything that goes by the number")
        XCTAssertEqual(history.records[3].replyTo, 2, "a reply keeps pointing at the record it pointed at: the first one with that number")
        XCTAssertNil(history.records[0].replyTo, "a reply to a record that isn't there points at nothing")
        XCTAssertEqual(history.append(outgoing: false, text: "five").id, 5)
        XCTAssertLessThan(history.nextId, AIAssistantHistory.idCeiling)

        let far = AIAssistantHistory(directory: directory.appendingPathComponent("far"))
        far.append(outgoing: true, text: "a")
        far.append(outgoing: false, text: "b")
        far.update(id: 2) { $0.id = AIAssistantHistory.idCeiling + 5 }
        AIAssistantHistory.flushAll()
        XCTAssertEqual(AIAssistantHistory(directory: directory.appendingPathComponent("far")).records.map(\.id), [1, 2], "a number past the ceiling runs into the numbers of the next chat")

        let healthy = AIAssistantHistory(directory: directory.appendingPathComponent("healthy"))
        healthy.append(outgoing: true, text: "a")
        let kept = healthy.append(outgoing: false, text: "b")
        healthy.append(outgoing: false, text: "c")
        healthy.remove(ids: [1])
        AIAssistantHistory.flushAll()
        XCTAssertEqual(AIAssistantHistory(directory: directory.appendingPathComponent("healthy")).records.map(\.id), [kept.id, kept.id + 1], "numbers that only have gaps are left alone")
    }

    func testRecordsPersistAndIdsGrow() {
        let history = AIAssistantHistory(directory: directory)
        let first = history.append(outgoing: true, text: "hello")
        let second = history.append(outgoing: false, text: "hi")
        XCTAssertEqual(second.id, first.id + 1)
        XCTAssertGreaterThan(second.date, first.date)

        let reloaded = AIAssistantHistory(directory: directory)
        XCTAssertEqual(reloaded.records, history.records)
        reloaded.remove(ids: [first.id])
        XCTAssertEqual(AIAssistantHistory(directory: directory).records.map(\.text), ["hi"])
    }

    func testVoiceFilesAreRemovedWithTheirRecords() throws {
        let history = AIAssistantHistory(directory: directory)
        let name = try XCTUnwrap(history.storeVoice(Data([1, 2, 3])))
        let voice = AIAssistantRecord.Voice(fileName: name, duration: 2, waveform: nil, size: 3)
        let record = history.append(outgoing: true, text: "", voice: voice)
        XCTAssertTrue(FileManager.default.fileExists(atPath: history.voiceURL(voice).path))
        history.remove(ids: [record.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: history.voiceURL(voice).path))
    }

    func testAttachmentFilesPersistAndAreRemovedWithTheirRecords() throws {
        let history = AIAssistantHistory(directory: directory)
        let name = try XCTUnwrap(history.storeAttachment(Data([4, 5]), name: "../Report.final.PDF"))
        XCTAssertTrue(name.hasSuffix(".PDF"))
        let attachment = AIAssistantRecord.Attachment(fileName: name, name: "Report.final.PDF", mimeType: "application/pdf", size: 2)
        let record = history.append(outgoing: true, text: "summarise", attachment: attachment)
        XCTAssertEqual(AIAssistantHistory(directory: directory).records.last?.attachment, attachment)
        XCTAssertEqual(try Data(contentsOf: history.attachmentURL(attachment)), Data([4, 5]))
        history.remove(ids: [record.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: history.attachmentURL(attachment).path))
    }

    func testHistoryIsCapped() {
        let history = AIAssistantHistory(directory: directory)
        for index in 0 ..< AIAssistantHistory.limit + 5 {
            history.append(outgoing: index % 2 == 0, text: "\(index)")
        }
        XCTAssertEqual(history.records.count, AIAssistantHistory.limit)
        XCTAssertEqual(history.records.first?.text, "5")
    }

    func testPreviewDescribesVoiceAndStripsMarkdown() {
        XCTAssertEqual(AIAssistantPreview(records: [AIAssistantRecord(id: 1, outgoing: true, text: "", date: 1, voice: .init(fileName: "a", duration: 1, waveform: nil, size: 1))]).text, "Voice message")
        XCTAssertEqual(AIAssistantPreview(records: [AIAssistantRecord(id: 1, outgoing: false, text: "**Done**\nnext", date: 1)], parsedText: "Done\nnext").text, "Done next")
        XCTAssertEqual(AIAssistantPreview(records: [AIAssistantRecord(id: 1, outgoing: false, text: "Two backticks open inline code:\n``", date: 1)]).text, "Two backticks open inline code: ``", "a saved reply is finished, so the marks it ends with are its own")
        XCTAssertEqual(AIAssistantPreview(records: [AIAssistantRecord(id: 1, outgoing: true, text: "", date: 1, attachment: .init(fileName: "f", name: "report.pdf", mimeType: "application/pdf", size: 1))]).text, "report.pdf")
        func widget(_ html: String, data: String? = nil, name: String? = nil) -> String {
            return AIAssistantPreview(records: [AIAssistantRecord(id: 1, outgoing: false, text: "", date: 1, widget: .init(html: html, width: 0, height: 0, name: name, data: data))]).text
        }
        XCTAssertEqual(widget("<div></div>", data: #"{"v":1,"state":"done","total":6,"steps":[]}"#), "✅ Done · 6 steps")
        XCTAssertEqual(widget("<div></div>", data: #"{"v":1,"state":"running","total":1,"steps":[],"ti":"Checking facts"}"#), "⏳ Checking facts · 1 step")
        XCTAssertEqual(widget("<div></div>", data: #"{"title":"Send to “Mom”?","text":"x","action":"Send","state":"pending"}"#), "❓ Send to “Mom”?")
        XCTAssertEqual(widget("<html><head><title>Weather in Dubai</title></head></html>"), "Weather in Dubai")
        XCTAssertEqual(widget("<body><h2>Top &amp; trending</h2></body>"), "Top & trending")
        XCTAssertEqual(widget("<div></div>", name: "crypto_prices"), "crypto prices")
        XCTAssertEqual(widget("<div></div>"), "Widget")
        XCTAssertEqual(AIAssistantPreview(records: [AIAssistantRecord(id: 1, outgoing: true, text: "", date: 1, attachment: .init(fileName: "f", name: "photo.jpg", mimeType: "image/jpeg", size: 1, width: 10, height: 10))]).text, "Photo")
    }
}

final class AIAssistantConnectionTests: XCTestCase {
    func testUnavailableAssistantStaysOffWithoutClearingSavedPreference() {
        let suite = "ai-assistant-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let available = AIAssistantService(defaults: defaults)
        available.isEnabled = true

        let unavailable = AIAssistantService(defaults: defaults, isAvailable: false)
        XCTAssertFalse(unavailable.isEnabled)
        let reportsOff = expectation(description: "Assistant reports off")
        let disposable = unavailable.enabled.start(next: { enabled in
            XCTAssertFalse(enabled)
            reportsOff.fulfill()
        })
        wait(for: [reportsOff], timeout: 2)
        disposable.dispose()

        unavailable.isEnabled = false
        XCTAssertTrue(available.isEnabled)
    }

    func testStatusTextFollowsHarnessPhase() {
        XCTAssertEqual(AIAssistantConnection.notRunning.statusText, "Dictator isn't running")
        XCTAssertEqual(AIAssistantConnection.connected(LocalAgentStatus(paired: false, pairingRequested: true)).statusText, "waiting for approval")
        XCTAssertEqual(AIAssistantConnection.connected(LocalAgentStatus(phase: .ready, ready: true, paired: true)).statusText, "choose a model in Dictator")
        XCTAssertEqual(AIAssistantConnection.connected(LocalAgentStatus(phase: .provisioning, detail: "Downloading Debian", paired: true, hasKey: true)).statusText, "setting up · downloading debian")
        XCTAssertEqual(AIAssistantConnection.connected(LocalAgentStatus(phase: .ready, ready: false, paired: true, hasKey: true)).statusText, "connecting…")
        let online = AIAssistantConnection.connected(LocalAgentStatus(phase: .ready, ready: true, paired: true, hasKey: true))
        XCTAssertEqual(online.statusText, "online")
        XCTAssertTrue(online.isOnline)
        XCTAssertEqual(online.settingsText, "Online")
    }

    func testStatusDecodesHarnessJSON() {
        let status = LocalAgentStatus(["phase": "ready", "ready": true, "paired": true, "provider": "openrouter", "providerTitle": "OpenRouter", "model": "m", "voice": true, "plugins": ["whisper"]])
        XCTAssertEqual(status.phase, .ready)
        XCTAssertTrue(status.voice)
        XCTAssertEqual(status.plugins, ["whisper"])
        XCTAssertEqual(LocalAgentStatus(["phase": "bogus"]).phase, .stopped)
    }

    func testACrashedHarnessIsRelaunchedAtMostOnceAMinuteAndOnlyWhenTheAssistantIsOn() {
        let defaults = UserDefaults(suiteName: "ai-assistant-tests-\(UUID().uuidString)")!
        let service = AIAssistantService(defaults: defaults)
        var launches = 0
        service.relaunchHarness = { launches += 1 }
        let start = Date()
        service.relaunchAfterCrash(now: start)
        drainMain()
        XCTAssertEqual(launches, 0, "an assistant the user never turned on stays off")
        service.isEnabled = true
        service.relaunchAfterCrash(now: start)
        service.relaunchAfterCrash(now: start.addingTimeInterval(10))
        drainMain()
        XCTAssertEqual(launches, 1)
        service.relaunchAfterCrash(now: start.addingTimeInterval(AIAssistantService.relaunchInterval + 1))
        drainMain()
        XCTAssertEqual(launches, 2)
    }

    func testUnlinkingInTheHarnessTurnsTheAssistantOffSoItIsNotRelaunched() {
        let defaults = UserDefaults(suiteName: "ai-assistant-tests-\(UUID().uuidString)")!
        let service = AIAssistantService(defaults: defaults)
        service.isEnabled = true
        var launches = 0
        service.relaunchHarness = { launches += 1 }
        service.apply(.connected(LocalAgentStatus(["phase": "ready", "ready": true, "paired": false, "pairingRequested": true])))
        drainMain()
        XCTAssertTrue(service.isEnabled, "a harness asking to pair again keeps the assistant on")
        service.apply(.connected(LocalAgentStatus(["phase": "ready", "ready": true, "paired": true])))
        drainMain()
        XCTAssertTrue(service.isEnabled)
        service.apply(.connected(LocalAgentStatus(["phase": "ready", "ready": true, "paired": false])))
        drainMain()
        XCTAssertFalse(service.isEnabled)
        service.relaunchAfterCrash()
        drainMain()
        XCTAssertEqual(launches, 0, "an unlinked harness that quits stays quit")
        service.apply(.notRunning)
        drainMain()
        XCTAssertFalse(service.isEnabled)
    }

    func testAHarnessThatStayedHealthyAfterARelaunchIsRelaunchedAgainAtOnceButACrashLoopWaits() {
        let defaults = UserDefaults(suiteName: "ai-assistant-tests-\(UUID().uuidString)")!
        let service = AIAssistantService(defaults: defaults)
        service.isEnabled = true
        var launches = 0
        service.relaunchHarness = { launches += 1 }
        let start = Date()
        service.relaunchAfterCrash(now: start)
        service.noteHealthy(now: start.addingTimeInterval(5))
        service.relaunchAfterCrash(now: start.addingTimeInterval(6))
        drainMain()
        XCTAssertEqual(launches, 1, "a harness that dies again before running healthy is a crash loop")
        service.noteHealthy(now: start.addingTimeInterval(AIAssistantService.healthyUptime + 1))
        service.relaunchAfterCrash(now: start.addingTimeInterval(AIAssistantService.healthyUptime + 2))
        drainMain()
        XCTAssertEqual(launches, 2, "a harness that ran healthy after the relaunch comes back without the minute wait")
        service.relaunchAfterCrash(now: start.addingTimeInterval(AIAssistantService.healthyUptime + 4))
        drainMain()
        XCTAssertEqual(launches, 2, "dying again right after that relaunch waits again")
    }

    func testTheSwitchSurvivesAnUnverifiedPairing() {
        let unverified = LocalAgentStatus(["phase": "ready", "paired": false, "pairing": "unverified"])
        XCTAssertTrue(unverified.assistantEnabled(current: true))
        XCTAssertFalse(unverified.assistantEnabled(current: false))
        XCTAssertTrue(LocalAgentStatus(["paired": true, "pairing": "unverified"]).assistantEnabled(current: true))
        XCTAssertFalse(LocalAgentStatus(["paired": true, "pairing": "unverified"]).paired, "unverified is not paired for chatting or actions")
        XCTAssertFalse(LocalAgentStatus(["paired": false, "pairing": "unpaired"]).assistantEnabled(current: true))
        XCTAssertFalse(LocalAgentStatus(["paired": false]).assistantEnabled(current: true), "an older Dictator without the field")
        XCTAssertTrue(LocalAgentStatus(["paired": false, "pairingRequested": true]).assistantEnabled(current: true))
        XCTAssertTrue(LocalAgentStatus(["paired": true, "pairing": "paired"]).assistantEnabled(current: false))
        let defaults = UserDefaults(suiteName: "ai-assistant-tests-\(UUID().uuidString)")!
        let service = AIAssistantService(defaults: defaults)
        service.apply(.connected(LocalAgentStatus(["phase": "ready", "ready": true, "paired": true, "pairing": "paired"])))
        drainMain()
        XCTAssertTrue(service.isEnabled)
        service.apply(.connected(unverified))
        drainMain()
        XCTAssertTrue(service.isEnabled, "a locked Keychain in Dictator isn't a disconnect")
        service.apply(.notRunning)
        drainMain()
        XCTAssertTrue(service.isEnabled, "no status while Dictator restarts")
        service.apply(.connected(LocalAgentStatus(["paired": false, "pairing": "unpaired"])))
        drainMain()
        XCTAssertFalse(service.isEnabled)
    }

    func testPairingRequestFiresOncePerRequest() {
        let defaults = UserDefaults(suiteName: "ai-assistant-tests-\(UUID().uuidString)")!
        let service = AIAssistantService(defaults: defaults)
        var requests = 0
        service.onPairingRequested = { requests += 1 }
        let waiting = AIAssistantConnection.connected(LocalAgentStatus(paired: false, pairingRequested: true))
        service.apply(waiting)
        service.apply(waiting)
        drainMain()
        XCTAssertEqual(requests, 1)
        service.apply(.connected(LocalAgentStatus(paired: false)))
        service.apply(waiting)
        drainMain()
        XCTAssertEqual(requests, 2)
        XCTAssertFalse(service.isEnabled)
        service.apply(.connected(LocalAgentStatus(phase: .ready, ready: true, paired: true)))
        drainMain()
        XCTAssertTrue(service.isEnabled)
    }

    private func drainMain() {
        let done = expectation(description: "main")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 2)
    }
}

final class AIAssistantWidgetTests: XCTestCase {
    func testWidgetsAreParsedAndKeptInHistory() throws {
        XCTAssertNil(AIAssistantRecord.Widget(nil))
        XCTAssertNil(AIAssistantRecord.Widget(["html": ""]))
        let widget = try XCTUnwrap(AIAssistantRecord.Widget(["html": "<b>31°C</b>", "width": 900, "height": NSNumber(value: 120)]))
        XCTAssertEqual(widget, AIAssistantRecord.Widget(html: "<b>31°C</b>", width: 600, height: 120))

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ai-widgets-\(UUID().uuidString)")
        AIAssistantTestStorage.configure(directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = AIAssistantHistory(directory: directory)
        history.append(outgoing: false, text: "", widget: widget)
        XCTAssertEqual(AIAssistantHistory(directory: directory).records.last?.widget, widget)
        XCTAssertEqual(AIAssistantPreview(records: history.records).text, "Widget")
    }

    func testSelectedMessagesBecomeOneOrderedContextForTheAgent() throws {
        let utc = TimeZone(identifier: "UTC")!
        let selected = [
            AIAssistantRecord.Quote.Selected(id: 12, date: 1_793_436_300, author: "Fela", text: "So there's no flashing in the screen"),
            AIAssistantRecord.Quote.Selected(id: 10, date: 1_793_436_120, author: "Fela", text: "By the way, you're supposed to run the highlight on a worker thread"),
            AIAssistantRecord.Quote.Selected(id: 11, date: 1_793_436_200, author: "Mike", text: ""),
        ]
        let transcript = AIAssistantRecord.Quote.selectionTranscript(selected, timeZone: utc)
        let lines = transcript.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[0].contains("message id 10] Fela: By the way"), "messages are in chat order")
        XCTAssertTrue(lines[1].contains("message id 11] Mike: [message without text]"))
        XCTAssertTrue(lines[2].hasSuffix("Fela: So there's no flashing in the screen"))

        let quote = AIAssistantRecord.Quote(peer: 42, namespace: AIAssistantRecord.Quote.selectionNamespace, id: 1, chat: "Fela", author: "3 Selected Messages", text: "Fela: By the way…", messages: transcript)
        XCTAssertTrue(quote.isSynthetic)
        XCTAssertTrue(quote.context.hasPrefix("[The user selected these messages in the Telegram chat Fela (chat id 42)"))
        XCTAssertTrue(quote.context.contains(transcript))
        let restored = try JSONDecoder().decode(AIAssistantRecord.Quote.self, from: JSONEncoder().encode(quote))
        XCTAssertEqual(restored, quote)
        let old = try JSONDecoder().decode(AIAssistantRecord.Quote.self, from: Data(#"{"peer":1,"namespace":0,"id":5,"chat":"A","author":"B","text":"hi"}"#.utf8))
        XCTAssertNil(old.messages, "quotes saved before selections still load")
        XCTAssertFalse(old.isSynthetic)
    }

    func testAHugeSelectionIsClippedAndSaysHowManyMessagesDidNotFit() {
        let long = String(repeating: "a", count: 5_000)
        let selected = (1 ... 40).map { AIAssistantRecord.Quote.Selected(id: Int32($0), date: 0, author: "A", text: long) }
        let transcript = AIAssistantRecord.Quote.selectionTranscript(selected)
        XCTAssertLessThanOrEqual(transcript.count, AIAssistantRecord.Quote.selectionLimit + 200)
        XCTAssertTrue(transcript.components(separatedBy: "\n").first?.hasSuffix("…") == true, "each message is clipped")
        XCTAssertTrue(transcript.hasSuffix("more selected messages that did not fit"))
    }
}

final class AIAssistantServiceNoteTests: XCTestCase {
    func testTheReviewerLineBecomesItsOwnNote() {
        let improved = AIAssistantServiceNote.split("**Background task done:** Report\n\nAll good.\n\n_✓ Improved after a reviewer agent's check_")
        XCTAssertEqual(improved.body, "**Background task done:** Report\n\nAll good.")
        XCTAssertEqual(improved.note, "✓ Improved after a reviewer agent's check")
        let checked = AIAssistantServiceNote.split("Done.\n\n_✓ Checked by a reviewer agent_\n")
        XCTAssertEqual(checked.body, "Done.")
        XCTAssertEqual(checked.note, "✓ Checked by a reviewer agent")
    }

    func testOtherTextIsLeftAlone() {
        for text in ["_✓ Checked by a reviewer agent_", "Use _italic_ here", "Line\n\n_not a note_", "✓ done"] {
            let split = AIAssistantServiceNote.split(text)
            XCTAssertEqual(split.body, text)
            XCTAssertNil(split.note)
        }
    }
}

final class AIAssistantWidgetPagesTests: XCTestCase {
    private func directory() -> URL {
        return AIAssistantTestStorage.configure(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("widget-pages-\(UUID().uuidString)", isDirectory: true))
    }

    func testRepeatedWidgetPagesAreStoredOnceOutsideTheHistory() throws {
        let directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let big = "<!doctype html><div id=\"card\">" + String(repeating: "x", count: 4000) + "</div>"
        let history = AIAssistantHistory(directory: directory)
        history.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: big, width: 0, height: 0, data: "{}"))
        history.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: big, width: 0, height: 0, data: "{\"a\":1}"))
        history.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: "<b>small</b>", width: 0, height: 0, data: nil))
        AIAssistantHistory.flushAll()
        let stored = try String(assistantContentsOf: directory.appendingPathComponent("history.json"), encoding: .utf8)
        XCTAssertFalse(stored.contains(String(repeating: "x", count: 100)), "big pages leave the history file")
        XCTAssertTrue(stored.contains("small"), "small pages stay inline")
        let pages = try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("widget-pages").path)
        XCTAssertEqual(pages.count, 1, "the same page is stored once")
        let reloaded = AIAssistantHistory(directory: directory)
        XCTAssertEqual(reloaded.records.compactMap { $0.widget?.html }, [big, big, "<b>small</b>"])
        XCTAssertEqual(reloaded.records.map { $0.widget?.data ?? "" }, ["{}", "{\"a\":1}", ""])
    }

    func testAPageNoRecordUsesIsRemoved() throws {
        let directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = AIAssistantHistory(directory: directory)
        let record = history.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: String(repeating: "y", count: 3000), width: 0, height: 0, data: nil))
        AIAssistantHistory.flushAll()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("widget-pages").path).count, 1)
        history.remove(ids: [record.id])
        AIAssistantHistory.flushAll()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("widget-pages").path).count, 0)
        XCTAssertTrue(AIAssistantHistory(directory: directory).records.isEmpty)
    }

    func testSavesAreWrittenInTheBackgroundAndReadBackAtOnce() {
        let directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = AIAssistantHistory(directory: directory)
        history.append(outgoing: true, text: "hello")
        XCTAssertEqual(AIAssistantHistory(directory: directory).records.map(\.text), ["hello"], "a new reader waits for the pending write")
    }
}
