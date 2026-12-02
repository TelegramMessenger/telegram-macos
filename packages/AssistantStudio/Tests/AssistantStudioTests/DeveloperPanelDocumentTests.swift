import XCTest
@testable import AssistantStudio

final class DeveloperPanelDocumentTests: XCTestCase {
    func testPanelDocumentsAreBundledAndDecode() throws {
        for id in [StudioPanelDocuments.pluginPanel, StudioPanelDocuments.floatingBubble, StudioPanelDocuments.stage] {
            XCTAssertNoThrow(try StudioPanelDocuments.document(id), id)
        }
    }
}
