import AppKit
import Colors
import LoomCompiler
import LoomCore
import LoomUI
import XCTest
@testable import ChatListUI

final class DragMotionMacTests: XCTestCase {
    func testNativePresentationLiftAndInvalidationOnlyRemoveOwnedOpacity() throws {
        let document = try LoomCompiler.compile("HStack { Rect().frame(width: 50, height: 50).background(.accent).id(\"avatar\"); Rect().frame(width: 10, height: 10).background(.accent).id(\"mark\") }")
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 100, height: 60))
        view.updateNow()
        let avatarElement = try XCTUnwrap(view.element(id: "avatar"))
        let markElement = try XCTUnwrap(view.element(id: "mark"))
        let avatar = try XCTUnwrap(ChatListFolderLoomSurface(view: view, id: avatarElement.style.id))
        let mark = try XCTUnwrap(ChatListFolderLoomSurface(view: view, id: markElement.style.id))
        let presentation = try XCTUnwrap(ChatListFolderDragPresentation(origin: avatar, decorations: [mark], ink: PlatformColor.black.cgColor))
        XCTAssertEqual(presentation.imageSize, NSSize(width: 66, height: 66))
        let layers = try [avatarElement, markElement].map { try XCTUnwrap(view.attachmentLayer(id: $0.style.id)) }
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
