import XCTest
import AppKit
import SwiftSignalKit

private final class AvatarEditorHooks {
    static let shared = AvatarEditorHooks()
    var input: Signal<[URL], NoError> = .single([URL(fileURLWithPath: "/image")])
    func pasteboardUrls(_ pasteboard: NSPasteboard, _ context: Int) -> Signal<[URL], NoError> { input }
}

private final class PasteController {
    let pasteDisposable = MetaDisposable()
    let decoded = ValuePipe<[(URL, NSImage)]>()
    let context = 0
    var hasClosed = false
    var results: [URL] = []
    deinit { pasteDisposable.dispose() }
    func addPastedImages(_ images: [(URL, NSImage)]) { results.append(contentsOf: images.map(\.0)) }
__PASTE__
}

final class AvatarImportPasteTests: XCTestCase {
    override func setUp() {
        AvatarEditorHooks.shared.input = .single([URL(fileURLWithPath: "/image")])
    }

    func testSynchronousPasteboardDeliveryKeepsPendingImageDecode() {
        let controller = PasteController()
        controller.paste()
        let url = URL(fileURLWithPath: "/image")
        controller.decoded.putNext([(url, NSImage(size: CGSize(width: 1, height: 1)))])
        XCTAssertEqual(controller.results, [url])
    }

    func testClosedEditorDoesNotAcceptDecodedPaste() {
        let controller = PasteController()
        controller.paste()
        controller.hasClosed = true
        controller.decoded.putNext([(URL(fileURLWithPath: "/image"), NSImage(size: CGSize(width: 1, height: 1)))])
        XCTAssertTrue(controller.results.isEmpty)
    }
}
