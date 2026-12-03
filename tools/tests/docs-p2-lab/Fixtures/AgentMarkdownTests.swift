import Foundation
import XCTest
import SwiftSignalKit
import DocumentXPC
import DocumentServer

struct PeerId: Equatable {
    struct Id: Equatable {
        let value: Int64
        static func _internalFromInt64Value(_ value: Int64) -> Id { Id(value: value) }
    }
    let namespace: Int
    let id: Id
}
enum Namespaces { enum Peer { static let CloudUser = 0 } }
enum MessageTextEntityType: Equatable {
    case Bold, Italic, Code, Strikethrough, Spoiler
    case Pre(language: String?)
    case BlockQuote(isCollapsed: Bool)
    case TextUrl(url: String)
    case TextMention(peerId: PeerId)
}
struct MessageTextEntity: Equatable {
    let range: Range<Int>
    let type: MessageTextEntityType
}
struct LocalAgentFile { enum Kind: Equatable { case photo, document } }
struct AIAssistantRecord {
    enum Kind { case text, error }
    struct Quote { let peer: Int64; let namespace: Int32; let id: Int32 }
    let id: Int32
    let outgoing: Bool
    let text: String
    var kind: Kind = .text
    var replyTo: Int32?
    var quote: Quote?
}
enum AIAssistantMarkdown {}
enum LocalAgentActionDispatcher {
    static func blockedAppLink(_ url: String) -> String? { nil }
    static func appLinkProblem(_ url: String) -> String? { nil }
}
final class TelegramAgentEnvironment {
    var waits = 0
    func wait<T>(_ signal: Signal<T, NoError>, timeout: TimeInterval) -> T? { waits += 1; return nil }
}
final class DocumentClient {
    struct Pending {
        let data: Data
        let display: Bool
        let cancellation: DocumentCancellation
        let completion: (DocumentInlineMarkdown?) -> Void
    }
    static let fast = DocumentClient()
    var pending: [Pending] = []
    func importInlineMarkdown(data: Data, display: Bool, completion: @escaping (DocumentInlineMarkdown?) -> Void) -> DocumentCancellation {
        let cancellation = DocumentCancellation()
        pending.append(Pending(data: data, display: display, cancellation: cancellation, completion: completion))
        return cancellation
    }
    func finish(_ index: Int, failure: Bool = false) {
        let item = pending[index]
        if !item.cancellation.isCancelled {
            item.completion(failure ? nil : DocumentInlineMarkdownParser.parse(data: item.data, arriving: false, display: item.display))
        }
    }
}

__IMPORT__

__FORWARD__

final class AgentMarkdownTests: XCTestCase {
    override func setUp() { DocumentClient.fast.pending.removeAll() }

    func testCommandsReceiveFormattingAndTypedMentionsFromService() {
        var value: (text: String, entities: [MessageTextEntity])?
        let disposable = AIAssistantMarkdown.importText("**bold** [person](tg://user?id=42)").start(next: { value = $0 })
        XCTAssertNil(value)
        XCTAssertFalse(DocumentClient.fast.pending[0].display)
        DocumentClient.fast.finish(0)
        XCTAssertEqual(value?.text, "bold person")
        XCTAssertEqual(value?.entities.map(\.type), [.Bold, .TextMention(peerId: PeerId(namespace: 0, id: .init(value: 42)))])
        disposable.dispose()
    }

    func testMainThreadCannotWaitForMarkdownService() {
        let environment = TelegramAgentEnvironment()
        XCTAssertNil(environment.importMarkdown("**message**"))
        XCTAssertEqual(environment.waits, 0)
        XCTAssertTrue(DocumentClient.fast.pending.isEmpty)
    }

    func testCancelledImportSuppressesLateDelivery() {
        var delivered = false
        let disposable = AIAssistantMarkdown.importText("**cancel**").start(next: { _ in delivered = true })
        disposable.dispose()
        DocumentClient.fast.finish(0)
        XCTAssertTrue(DocumentClient.fast.pending[0].cancellation.isCancelled)
        XCTAssertFalse(delivered)
    }

    func testForwardingWaitsForAllImportsAndPreservesReplyIndices() {
        let records = [AIAssistantRecord(id: 1, outgoing: true, text: "question"), AIAssistantRecord(id: 2, outgoing: false, text: "**answer**", replyTo: 1), AIAssistantRecord(id: 3, outgoing: false, text: "**tail**", replyTo: 2)]
        var result: [AIAssistantForwardStep]?
        let disposable = AIAssistantForwardPlan.preparedSteps(records, files: [:]).start(next: { result = $0 })
        XCTAssertEqual(DocumentClient.fast.pending.count, 1)
        DocumentClient.fast.finish(0)
        XCTAssertNil(result)
        XCTAssertEqual(DocumentClient.fast.pending.count, 2)
        DocumentClient.fast.finish(1)
        XCTAssertEqual(result?.map(\.replyTo), [nil, 0, 1])
        XCTAssertEqual(result?[1].content, .text("answer", [.init(range: 0..<6, type: .Bold)]))
        disposable.dispose()
    }

    func testFailedForwardImportNeverProducesSendableSteps() {
        var emitted = false
        var result: [AIAssistantForwardStep]?
        let disposable = AIAssistantForwardPlan.preparedSteps([.init(id: 1, outgoing: false, text: "**failed**"), .init(id: 2, outgoing: false, text: "healthy")], files: [:]).start(next: { emitted = true; result = $0 })
        DocumentClient.fast.finish(0, failure: true)
        XCTAssertTrue(emitted)
        XCTAssertNil(result)
        XCTAssertEqual(DocumentClient.fast.pending.count, 1)
        disposable.dispose()
    }

    func testForwardCancellationStopsPendingServiceRequest() {
        let disposable = AIAssistantForwardPlan.preparedSteps([.init(id: 1, outgoing: false, text: "**waiting**")], files: [:]).start()
        disposable.dispose()
        XCTAssertTrue(DocumentClient.fast.pending[0].cancellation.isCancelled)
    }
}
