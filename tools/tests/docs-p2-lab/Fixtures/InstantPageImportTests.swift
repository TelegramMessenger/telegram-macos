import Foundation
import SwiftSignalKit
import XCTest

struct EngineMedia { init(_ value: String) {} }
extension InstantPage {
    init(blocks: [String], media: [Int: EngineMedia], isComplete: Bool, rtl: Bool, url: String, views: Int?) { self.init(text: blocks.joined()) }
}
struct MarkdownLimits {}
let markdownSafetyLimits = MarkdownLimits()
func markdownPassesPreflight(data: Data, limits: MarkdownLimits) -> Bool { !data.isEmpty }
func markdownPreparedSource(text: String, limits: MarkdownLimits) -> (text: String, formulasByPlaceholder: [String: String]) { (text, [:]) }
final class MarkdownConversionBudget {
    init(limits: MarkdownLimits) {}
    func validateFinalBlocks(_ blocks: [String]) -> Bool { true }
}
struct MarkdownConversionContext {
    let documentURL: URL
    let link: ((String) -> String?)?
    let resolvedImages: [String: Int]
    init(context: any AccountContextProtocol, documentURL: URL, formulasByPlaceholder: [String: String], budget: MarkdownConversionBudget, link: ((String) -> String?)? = nil, resolvedImages: [String: Int] = [:]) {
        self.documentURL = documentURL
        self.link = link
        self.resolvedImages = resolvedImages
    }
}
func markdownPrepareDataImages(_ string: NSAttributedString, limits: MarkdownLimits) -> Signal<[String: Int]?, NoError> { .single(["prepared": 1]) }
func markdownPageResult(from string: NSAttributedString, context: MarkdownConversionContext) -> (blocks: [String], media: [Int: String])? {
    guard context.resolvedImages["prepared"] == 1 else { return nil }
    return ([string.string + (context.link?("test") ?? "") + context.documentURL.lastPathComponent], [:])
}
func markdownBlocksWithGeneratedAnchors(_ blocks: [String]) -> [String] { blocks }
struct ImportedMarkdown {
    let text: String
    func makeAttributedString(baseURL: URL) -> NSAttributedString? { NSAttributedString(string: text + baseURL.lastPathComponent) }
}
final class ImportRequest { func cancel() {} }
final class DocumentClient {
    static let fast = DocumentClient()
    func importMarkdown(data: Data, completion: @escaping (ImportedMarkdown?) -> Void) -> ImportRequest {
        XCTAssertFalse(Thread.isMainThread)
        completion(ImportedMarkdown(text: String(data: data, encoding: .utf8)!))
        return ImportRequest()
    }
}

__IMPORT__

final class InstantPageImportTests: XCTestCase {
    func testAssistantUsesImportAndPreparedImagesAndPreservesLinksAndBaseURL() {
        let done = expectation(description: "isolated page")
        let task = markdownInstantPage(context: Context(), text: "received", documentURL: URL(fileURLWithPath: "/base/received.md"), link: { _ in "linked" }).start(next: { page in
            XCTAssertEqual(page?.text, "receivedbaselinkedreceived.md")
            done.fulfill()
        })
        wait(for: [done], timeout: 2)
        task.dispose()
    }
    func testPreflightFailureCompletesWithPlaceholder() {
        let done = expectation(description: "placeholder")
        let task = markdownInstantPage(context: Context(), text: "", documentURL: URL(fileURLWithPath: "/base/received.md")).start(next: { page in
            XCTAssertNil(page)
            done.fulfill()
        })
        wait(for: [done], timeout: 2)
        task.dispose()
    }
}
