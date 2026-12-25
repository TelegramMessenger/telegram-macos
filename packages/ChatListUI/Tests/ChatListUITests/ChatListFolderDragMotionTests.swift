import Colors
import XCTest
import LoomCore
import LoomCompiler
import LoomUI
@testable import ChatListUI

final class DragMotionTests: XCTestCase {
    #if canImport(AppKit)
    func testNativePresentationLiftAndInvalidationOnlyRemoveOwnedOpacity() throws {
        let document = try LoomCompiler.compile("HStack { Rect().frame(width: 50, height: 50).background(.accent).id(\"avatar\"); Rect().frame(width: 10, height: 10).background(.accent).id(\"mark\") }")
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 100, height: 60))
        view.updateNow()
        let avatarElement = try XCTUnwrap(view.element(id: "avatar"))
        let markElement = try XCTUnwrap(view.element(id: "mark"))
        let avatar = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: avatarElement))
        let mark = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: markElement))
        let presentation = try XCTUnwrap(ChatListFolderDragPresentation(origin: avatar, decorations: [mark], ink: PlatformColor.black.cgColor))
        XCTAssertEqual(presentation.imageSize, CGSize(width: 66, height: 66))
        let layers = try [avatarElement, markElement].map { try XCTUnwrap($0.renderObject as? CALayer) }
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
    #endif

    func testAcceptedMotionEquationsAndCompletionOrdering() {
        let from = CGRect(x: 600, y: 400, width: 66, height: 66)
        let to = CGRect(x: 10, y: 40, width: 12, height: 12)
        let avatar = ChatListFolderDragMotion(frame: from, alpha: 1)
        let middle = avatar.value(to: to, progress: 0.5, phase: .landing, reducedMotion: false, settling: false)
        XCTAssertGreaterThan(middle.frame.width, to.width)
        XCTAssertLessThan(middle.frame.width, from.width)
        XCTAssertNotEqual(middle.transform.m12, 0)
        XCTAssertEqual(avatar.value(to: to, progress: 1, phase: .landing, reducedMotion: false, settling: false).alpha, 0)
        let reduced = avatar.value(to: to, progress: 0.5, phase: .landing, reducedMotion: true, settling: false)
        XCTAssertEqual(reduced.frame, from)
        var completion = ChatListFolderDragCompletion()
        completion.accept()
        completion.end()
        XCTAssertNil(completion.finish())
        completion.complete(added: true)
        XCTAssertEqual(completion.finish(), true)
        XCTAssertNil(completion.finish())
    }
}
