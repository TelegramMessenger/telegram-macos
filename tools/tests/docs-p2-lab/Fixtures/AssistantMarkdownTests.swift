import Foundation
import SwiftSignalKit
import XCTest

struct InstantPage: Equatable { let text: String }
protocol AccountContextProtocol {}
struct Context: AccountContextProtocol {}
final class AIAssistantChats {
    let context = Context()
    static var markdownPage: __HOOK__
}
struct AIAssistantRecord {
    struct Attachment { var name: String; var mimeType: String; var size: Int64 }
}
struct History {
    var url = URL(fileURLWithPath: "/unused")
    func attachmentURL(_ attachment: AIAssistantRecord.Attachment) -> URL { url }
}
final class AIAssistantChatContents {
    __PROPERTIES__
    var chats: AIAssistantChats? = AIAssistantChats()
    var history = History()
    var updates: [Int32] = []
    func bump(_ id: Int32) { updates.append(id) }
    func publish() {}
    static let inlineMarkdownLimit: Int64 = 256 * 1024
    __METHODS__
    deinit { markdownPageDisposable.dispose() }
}
final class AssistantMarkdownTests: XCTestCase {
    final class Request {
        let source: String
        let url: URL
        let subscriber: Subscriber<InstantPage?, NoError>
        var cancelled = false
        init(_ source: String, _ url: URL, _ subscriber: Subscriber<InstantPage?, NoError>) {
            self.source = source
            self.url = url
            self.subscriber = subscriber
        }
        func complete(_ page: InstantPage?) { subscriber.putNext(page); subscriber.putCompletion() }
    }
    var requests: [Request] = []
    override func setUp() {
        AIAssistantChats.markdownPage = { [weak self] _, source, url in
            Signal { subscriber in
                let request = Request(source, url, subscriber)
                self?.requests.append(request)
                return ActionDisposable { request.cancelled = true }
            }
        }
    }
    override func tearDown() { AIAssistantChats.markdownPage = nil }
    func drain() {
        let done = expectation(description: "callbacks")
        DispatchQueue.main.async { DispatchQueue.main.async { done.fulfill() } }
        wait(for: [done], timeout: 2)
    }
    func testReplyPublishesAndCachesWithoutBlocking() {
        let owner = AIAssistantChatContents()
        XCTAssertNil(owner.markdownPage(1, "# received"))
        XCTAssertEqual(requests.count, 1)
        requests[0].complete(InstantPage(text: "received"))
        drain()
        XCTAssertEqual(owner.markdownPage(1, "# received")?.text, "received")
        XCTAssertEqual(owner.updates, [1])
        XCTAssertEqual(requests.count, 1)
    }
    func testReplacementRejectsStaleReplyAndKeepsBaseURL() {
        let owner = AIAssistantChatContents()
        let a = URL(fileURLWithPath: "/a/received.md")
        let b = URL(fileURLWithPath: "/b/received.md")
        XCTAssertNil(owner.markdownPage(1, "[link](file)", documentURL: a))
        XCTAssertNil(owner.markdownPage(1, "[link](file)", documentURL: b))
        XCTAssertTrue(requests[0].cancelled)
        requests[0].complete(InstantPage(text: "stale"))
        requests[1].complete(InstantPage(text: "new"))
        drain()
        XCTAssertEqual(owner.markdownPage(1, "[link](file)", documentURL: b)?.text, "new")
        XCTAssertEqual(requests[1].url, b)
    }
    func testMoreThanAdmissionLimitRunsSequentially() {
        let owner = AIAssistantChatContents()
        for id in 0..<32 { XCTAssertNil(owner.markdownPage(Int32(id), "# \(id)")) }
        XCTAssertEqual(requests.count, 1)
        for index in 0..<32 {
            XCTAssertEqual(requests.count, index + 1)
            requests[index].complete(InstantPage(text: requests[index].source))
            drain()
        }
        XCTAssertEqual(owner.updates.count, 32)
    }
    func testFailureStaysPlaceholderAndNextPayloadRecovers() {
        let owner = AIAssistantChatContents()
        XCTAssertNil(owner.markdownPage(1, "bad"))
        requests[0].complete(nil)
        drain()
        XCTAssertNil(owner.markdownPage(1, "bad"))
        XCTAssertEqual(requests.count, 1)
        XCTAssertNil(owner.markdownPage(2, "good"))
        requests[1].complete(InstantPage(text: "good"))
        drain()
        XCTAssertEqual(owner.markdownPage(2, "good")?.text, "good")
    }
    func testMarkdownAttachmentAndCaptionDoNotCancelEachOther() throws {
        let owner = AIAssistantChatContents()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        try Data("# attachment".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        owner.history.url = file
        let attachment = AIAssistantRecord.Attachment(name: "received.md", mimeType: "text/markdown", size: 12)
        XCTAssertNil(owner.markdownAttachmentPage(1, attachment))
        XCTAssertNil(owner.markdownPage(1, "# caption"))
        XCTAssertFalse(requests[0].cancelled)
        requests[0].complete(InstantPage(text: "attachment"))
        drain()
        XCTAssertEqual(owner.markdownAttachmentPage(1, attachment)?.text, "attachment")
        requests[1].complete(InstantPage(text: "caption"))
        drain()
        XCTAssertEqual(owner.markdownPage(1, "# caption")?.text, "caption")
        XCTAssertEqual(owner.markdownAttachmentPage(1, attachment)?.text, "attachment")
        XCTAssertEqual(requests.count, 2)
    }

    func testRemovingRecordCancelsBothSourcesAndAdvancesQueue() {
        let owner = AIAssistantChatContents()
        XCTAssertNil(owner.markdownPage(1, "reply"))
        XCTAssertNil(owner.markdownPage(1, "attachment", attachment: true))
        XCTAssertNil(owner.markdownPage(2, "next"))
        owner.removeMarkdownPage(1)
        owner.pumpMarkdownPages()
        XCTAssertTrue(requests[0].cancelled)
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[1].source, "next")
        requests[0].complete(InstantPage(text: "stale"))
        requests[1].complete(InstantPage(text: "next"))
        drain()
        XCTAssertEqual(owner.updates, [2])
        XCTAssertEqual(owner.markdownPage(2, "next")?.text, "next")
    }

    func testOwnerReleaseCancelsAndDoesNotRetainOwner() {
        var owner: AIAssistantChatContents? = AIAssistantChatContents()
        weak var weakOwner = owner
        XCTAssertNil(owner?.markdownPage(1, "# received"))
        owner = nil
        XCTAssertNil(weakOwner)
        XCTAssertTrue(requests[0].cancelled)
    }
}
