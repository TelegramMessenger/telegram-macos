import XCTest

final class DocumentReceivedPDFStageReuseTests: XCTestCase {
    func testStageMeasuresCompatibilitySplitPartsWithoutSurfaceAllocationOrAcceptanceChanges() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLabStages/main.swift"))
        let start = try XCTUnwrap(source.range(of: "(\"received_parts_render_decode\", {"))
        let end = try XCTUnwrap(source.range(of: "\n        })", range: start.upperBound..<source.endIndex))
        let operation = String(source[start.lowerBound..<end.lowerBound])
        XCTAssertTrue(operation.contains("DocumentParser.renderReceivedPDFPreviewParts(data: data)"))
        XCTAssertTrue(operation.contains("DocumentReceivedPDFWire.decode(metadata: metadata, pixels: pixels)?.image"))
        XCTAssertFalse(operation.contains("IOSurface"))
        XCTAssertTrue(source.contains("received_parts_render_decode measures the older split metadata/NSData compatibility parser and reconstruction"))
        XCTAssertTrue(source.contains("mapped_received_render_decode measures the production whole-page VM snapshot"))
        XCTAssertTrue(source.contains("\"excludes_xpc_and_startup\": true"))
        let host = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLab/main.swift"))
        XCTAssertFalse(host.contains("received_parts_render_decode"))
    }

    func testStageComparesFreshAndReusedSurfacesWithoutChangingAcceptance() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLabStages/main.swift"))
        XCTAssertTrue(source.contains("(\"current_received_surface_render_decode\", {"))
        XCTAssertTrue(source.contains("DocumentParser.renderReceivedPDFSurface(data: data)"))
        XCTAssertTrue(source.contains("(\"reused_received_surface_render_decode\", {"))
        XCTAssertTrue(source.contains("DocumentParser.renderReceivedPDFSurface(data: data, reusing: reusableSurface)"))
        XCTAssertTrue(source.contains("reusableSurface = surface"))
        XCTAssertTrue(source.contains("reused_received_surface_render_decode measures the same parser and reconstruction with an idle surface reused after its prior image is released"))
        XCTAssertTrue(source.contains("\"excludes_xpc_and_startup\": true"))
        let host = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLab/main.swift"))
        XCTAssertFalse(host.contains("reused_received_surface_render_decode"))
    }
}
