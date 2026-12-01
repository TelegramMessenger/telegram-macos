import AppKit
import XCTest

struct DocumentTextPolicy { static let maximumInputBytes = 2_097_152 }

__SCHEMA__
__LOCKDOWN__

enum AIAssistantLockdown {
    static var markdownPolicy: DocumentMarkdownLockdown?
}
struct AIAssistantRecord {
    enum Kind { case text }
    let id: Int32 = 1
    let kind: Kind = .text
    let speaker: String? = nil
    let sender: String? = nil
    let text: String
}
struct AIAssistantPreview {
    let text: String
    init(records: [AIAssistantRecord], parsedText: String? = nil) { text = parsedText ?? records.first?.text ?? "" }
}

enum LocalAgentActionDispatcher {
    static var inspected: [String] = []
    static func blockedAppLink(_ url: String) -> String? {
        inspected.append(url)
        return url.contains("login") || url.contains("proxy") ? "security" : nil
    }
    static func appLinkProblem(_ url: String) -> String? { blockedAppLink(url) }
}
enum AIAssistantMarkdown {
__FILTER__
}

typealias MessageTextEntityType = DocumentInlineMarkdown.Entity.Kind
typealias MessageTextEntity = DocumentInlineMarkdown.Entity
final class DocumentCancellation {
    var cancelled = false
    func cancel() { cancelled = true }
}
final class DocumentClient {
    struct Pending {
        let data: Data
        let lockdown: DocumentMarkdownLockdown?
        let request: DocumentCancellation
        let completion: (DocumentInlineMarkdown?) -> Void
        var completed = false
    }
    static let fast = DocumentClient()
    var pending: [Pending] = []
    func importInlineMarkdown(data: Data, arriving: Bool, lockdown: DocumentMarkdownLockdown? = nil, completion: @escaping (DocumentInlineMarkdown?) -> Void) -> DocumentCancellation {
        let request = DocumentCancellation()
        guard pending.filter({ !$0.completed && !$0.request.cancelled }).count < 16 else {
            DispatchQueue.main.async { completion(nil) }
            return request
        }
        pending.append(Pending(data: data, lockdown: lockdown, request: request, completion: completion))
        return request
    }
    func finish(_ index: Int, text: String) {
        pending[index].completed = true
        pending[index].completion(.init(text: text, entities: [], wantsPage: false))
    }
}
struct DocumentTextPolicyLink {
    static func safeLink(_ value: String) -> String? { value.hasPrefix("https://") ? value : nil }
}
extension DocumentTextPolicy {
    static let maximumTextUnits = 400_000
    static let maximumRuns = 20_000
    static func safeLink(_ value: String) -> String? { DocumentTextPolicyLink.safeLink(value) }
}
final class Owner {
    var parsedMarkdown: [Int32: (source: String, text: String, entities: [MessageTextEntity], wantsPage: Bool, arriving: Bool, lockdown: DocumentMarkdownLockdown?)] = [:]
    var inlineMarkdownRequests: [Int32: (token: UUID, request: DocumentCancellation)] = [:]
    var inlineMarkdownPending = Set<Int32>()
    var published = 0
    enum Update { case UpdateVisible }
    func bump(_ id: Int32) {}
    var record: AIAssistantRecord?
    var streaming: [Int32: String] = [:]
    func render(_ record: AIAssistantRecord) -> String {
        let text = record.text
        let streamingText = streaming[record.id]
__MESSAGE__
        return parsed.text
    }
    func preview(_ record: AIAssistantRecord) -> String { preparedPreview(record).text }
    func publish(_ update: Update) {
        published += 1
        if let record { _ = render(record); _ = preparedPreview(record) }
    }
    func source(_ text: String, id: Int32 = 1) {
        parsedMarkdown[id] = (text, text, [], false, false, AIAssistantLockdown.markdownPolicy)
        requestInlineMarkdown(id, source: text, arriving: false)
    }
    deinit { for value in inlineMarkdownRequests.values { value.request.cancel() } }

__METHOD__
}

final class InlineMarkdownTests: XCTestCase {
    override func setUp() { DocumentClient.fast.pending.removeAll(); AIAssistantLockdown.markdownPolicy = nil }
    func drain() {
        let ready = expectation(description: "main callback")
        DispatchQueue.main.async { ready.fulfill() }
        wait(for: [ready], timeout: 2)
    }
    func testLockdownPublishRendersMessageAndPreviewWithoutResubmission() {
        AIAssistantLockdown.markdownPolicy = .init(imageWithAlt: "{alt} ({host})", image: "({host})")
        let owner = Owner()
        let record = AIAssistantRecord(text: "[Example](https://example.org)")
        owner.record = record
        _ = owner.render(record)
        _ = owner.preview(record)
        XCTAssertEqual(DocumentClient.fast.pending.count, 1)
        XCTAssertEqual(DocumentClient.fast.pending[0].data, Data(record.text.utf8))
        XCTAssertNotNil(DocumentClient.fast.pending[0].lockdown)
        DocumentClient.fast.finish(0, text: "Example (example.org)")
        drain()
        for _ in 0..<10 { owner.publish(.UpdateVisible) }
        XCTAssertEqual(DocumentClient.fast.pending.count, 1)
        XCTAssertEqual(owner.render(record), "Example (example.org)")
        XCTAssertEqual(owner.preview(record), "Example (example.org)")
        AIAssistantLockdown.markdownPolicy = nil
        owner.publish(.UpdateVisible)
        XCTAssertEqual(DocumentClient.fast.pending.count, 2)
        XCTAssertNil(DocumentClient.fast.pending[1].lockdown)
    }
    func testLockdownMainCallerSubmitsBracketStormWithoutPreprocessing() {
        AIAssistantLockdown.markdownPolicy = .init(imageWithAlt: "{alt} ({host})", image: "({host})")
        let owner = Owner()
        let record = AIAssistantRecord(text: String(repeating: "[", count: 10_000))
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertEqual(owner.render(record), record.text)
        XCTAssertEqual(owner.preview(record), record.text)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print("Lockdown main caller, 10000 brackets: \(elapsed * 1000) ms")
        XCTAssertLessThan(elapsed, 0.020)
        XCTAssertEqual(DocumentClient.fast.pending.count, 1)
        DocumentClient.fast.pending[0].completion(nil)
        drain()
        _ = owner.render(record)
        _ = owner.preview(record)
        XCTAssertEqual(DocumentClient.fast.pending.count, 1)
    }

    func testServiceReplyPassesThroughExistingSecurityPolicy() {
        let owner = Owner()
        owner.source("external reply")
        let targets = ["tg://login?code=12345", "https://t.me/proxy?server=example.org&port=443", "https://example.org"]
        let entities = targets.enumerated().map { MessageTextEntity(range: $0.offset..<$0.offset + 1, type: .TextUrl(url: $0.element)) }
        DocumentClient.fast.pending[0].completion(.init(text: "abc", entities: entities, wantsPage: false))
        drain()
        XCTAssertEqual(owner.parsedMarkdown[1]?.entities.map(\.type), [.TextUrl(url: "https://example.org")])
        XCTAssertEqual(Set(LocalAgentActionDispatcher.inspected), Set(targets))
    }

    func testSupersededCompletionCannotReplaceNewerText() {
        let owner = Owner()
        owner.source("old")
        owner.source("new")
        XCTAssertTrue(DocumentClient.fast.pending[0].request.cancelled)
        DocumentClient.fast.pending[0].completion(.init(text: "stale", entities: [], wantsPage: false))
        drain()
        XCTAssertEqual(owner.parsedMarkdown[1]?.text, "new")
        DocumentClient.fast.pending[1].completion(.init(text: "rendered", entities: [], wantsPage: true))
        drain()
        XCTAssertEqual(owner.parsedMarkdown[1]?.text, "rendered")
        XCTAssertEqual(owner.published, 1)
        XCTAssertTrue(owner.inlineMarkdownRequests.isEmpty)
    }
    func testFailureKeepsPlainPlaceholderAndReleasesRequest() {
        let owner = Owner()
        owner.source("**pending**")
        DocumentClient.fast.pending[0].completion(nil)
        drain()
        XCTAssertEqual(owner.parsedMarkdown[1]?.text, "**pending**")
        XCTAssertTrue(owner.inlineMarkdownRequests.isEmpty)
        XCTAssertEqual(owner.published, 0)
    }
    func testOwnerTeardownCancelsAndLateCallbackDoesNotRetainOwner() {
        var owner: Owner? = Owner()
        weak var weakOwner = owner
        owner?.source("waiting")
        owner = nil
        XCTAssertNil(weakOwner)
        XCTAssertTrue(DocumentClient.fast.pending[0].request.cancelled)
        DocumentClient.fast.pending[0].completion(.init(text: "late", entities: [], wantsPage: false))
        drain()
        XCTAssertNil(weakOwner)
    }
    func testHistoryBeyondAdmissionCapacityEventuallyFormatsEveryMessage() {
        let owner = Owner()
        for id in 0..<65 { owner.source("message", id: Int32(id)) }
        XCTAssertEqual(DocumentClient.fast.pending.count, 1)
        guard DocumentClient.fast.pending.count == 1 else { return }
        for id in 0..<65 {
            XCTAssertEqual(DocumentClient.fast.pending.count, id + 1)
            guard DocumentClient.fast.pending.indices.contains(id) else { return }
            DocumentClient.fast.finish(id, text: "rendered \(id)")
            drain()
            XCTAssertEqual(owner.parsedMarkdown[Int32(id)]?.text, "rendered \(id)")
        }
        XCTAssertTrue(owner.inlineMarkdownRequests.isEmpty)
        XCTAssertTrue(owner.inlineMarkdownPending.isEmpty)
    }

    func testFailedMessageDoesNotStallHealthyQueuedMessage() {
        let owner = Owner()
        owner.source("failed", id: 1)
        owner.source("healthy", id: 2)
        DocumentClient.fast.pending[0].completed = true
        DocumentClient.fast.pending[0].completion(nil)
        drain()
        XCTAssertEqual(DocumentClient.fast.pending.count, 2)
        DocumentClient.fast.finish(1, text: "formatted")
        drain()
        XCTAssertEqual(owner.parsedMarkdown[1]?.text, "failed")
        XCTAssertEqual(owner.parsedMarkdown[2]?.text, "formatted")
    }

    func testQueuedReplacementOnlyImportsLatestSource() {
        let owner = Owner()
        owner.source("first", id: 1)
        owner.source("old", id: 2)
        owner.source("latest", id: 2)
        DocumentClient.fast.finish(0, text: "first")
        drain()
        XCTAssertEqual(DocumentClient.fast.pending[1].data, Data("latest".utf8))
    }
}
