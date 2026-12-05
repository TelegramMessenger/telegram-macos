import AppKit
import XCTest
import LoomCore
import LoomCompiler
import LoomUI
@testable import ChatListUI

final class DragMotionTests: XCTestCase {
    func testNativePresentationLiftAndInvalidationOnlyRemoveOwnedOpacity() throws {
        let document = try LoomCompiler.compile("HStack { Rect().frame(width: 50, height: 50).background(.accent).id(\"avatar\"); Rect().frame(width: 10, height: 10).background(.accent).id(\"mark\") }")
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 100, height: 60))
        view.updateNow()
        let avatarElement = try XCTUnwrap(view.element(id: "avatar"))
        let markElement = try XCTUnwrap(view.element(id: "mark"))
        let avatar = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: avatarElement))
        let mark = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: markElement))
        let presentation = try XCTUnwrap(ChatListFolderDragPresentation(origin: avatar, decorations: [mark], shadowColor: .clear, backgroundColor: .clear))
        let layers = try [avatarElement, markElement].map { try XCTUnwrap($0.renderObject as? CALayer) }
        let opacity = layers.map(\.opacity)
        presentation.lift()
        XCTAssertTrue(presentation.isPresenting)
        XCTAssertEqual(layers.map(\.opacity), opacity)
        XCTAssertTrue(layers.allSatisfy { $0.animationKeys()?.contains(where: { $0.hasPrefix("chatFolderDragHidden.") }) == true })
        presentation.invalidate()
        XCTAssertFalse(presentation.isPresenting)
        XCTAssertEqual(layers.map(\.opacity), opacity)
        XCTAssertTrue(layers.allSatisfy { $0.animationKeys()?.contains(where: { $0.hasPrefix("chatFolderDragHidden.") }) != true })
    }

    func testAcceptedMotionEquationsAndCompletionOrdering() {
        let from = CGRect(x: 600, y: 400, width: 66, height: 66)
        let to = CGRect(x: 10, y: 40, width: 12, height: 12)
        XCTAssertEqual(ChatListFolderDragMotion.returnDuration(from: from, to: to), 0.8, accuracy: 0.0001)
        let middle = ChatListFolderDragMotion.value(from: from, to: to, progress: 0.5, added: true, reducedMotion: false)
        XCTAssertGreaterThan(middle.frame.width, to.width)
        XCTAssertLessThan(middle.frame.width, from.width)
        XCTAssertNotEqual(middle.transform.m12, 0)
        XCTAssertEqual(ChatListFolderDragMotion.value(from: from, to: to, progress: 1, added: true, reducedMotion: false).alpha, 0)
        let reduced = ChatListFolderDragMotion.value(from: from, to: to, progress: 0.5, added: true, reducedMotion: true)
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
