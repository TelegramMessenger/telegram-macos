import AppKit
import Colors
import LoomCore
import LoomUI
import XCTest
@testable import ChatListUI

final class DragMotionMacTests: XCTestCase {
    func testNativePresentationLiftAndInvalidationOnlyRemoveOwnedOpacity() throws {
        let page = try makeFolderDragPage("HStack { Rect().frame(width: 50, height: 50).background(.accent).id(\"avatar\"); Rect().frame(width: 10, height: 10).background(.accent).id(\"mark\") }", size: CGSize(width: 100, height: 60)), view = try XCTUnwrap(page.platformView)
        let avatar = try XCTUnwrap(ChatListFolderLoomSurface(view: view, id: "avatar"))
        let mark = try XCTUnwrap(ChatListFolderLoomSurface(view: view, id: "mark"))
        let presentation = try XCTUnwrap(ChatListFolderDragPresentation(origin: avatar, decorations: [mark], ink: PlatformColor.black.cgColor))
        XCTAssertEqual(presentation.imageSize, NSSize(width: 66, height: 66))
        let layers = try ["avatar", "mark"].map { try XCTUnwrap(view.attachmentLayer(id: $0)) }
        let opacity = layers.map(\.opacity)
        presentation.lift()
        XCTAssertTrue(presentation.isPresenting)
        XCTAssertEqual(layers.map(\.opacity), opacity)
        XCTAssertTrue(layers.allSatisfy { $0.animationKeys()?.contains(where: { $0.hasPrefix("loom.elementBacking.") }) == true })
        presentation.invalidate()
        XCTAssertFalse(presentation.isPresenting)
        XCTAssertEqual(layers.map(\.opacity), opacity)
        XCTAssertTrue(layers.allSatisfy { $0.animationKeys()?.contains(where: { $0.hasPrefix("loom.elementBacking.") }) != true })
    }
}
