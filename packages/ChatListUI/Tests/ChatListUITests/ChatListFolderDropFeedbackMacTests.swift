import AppKit
import InAppSettings
import LoomCompiler
import LoomCore
import LoomUI
import TelegramCore
import XCTest
@testable import ChatListUI

private final class ChatDrag: NSObject, NSDraggingInfo, LoomAppDragSource {
    let appDragToken: String, draggingPasteboard = NSPasteboard.withUniqueName()
    let draggingSourceOperationMask = NSDragOperation.copy, draggedImage: NSImage? = nil, draggingSequenceNumber = 1, springLoadingHighlight = NSSpringLoadingHighlight.none
    var draggingLocation = NSPoint.zero, animatesToDestination = false, numberOfValidItemsForDrop = 1, draggingFormation = NSDraggingFormation.default
    weak var draggingDestinationWindow: NSWindow?
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggingSource: Any? { self }

    init(_ token: String, in window: NSWindow?) { (appDragToken, draggingDestinationWindow) = (token, window) }
    deinit { draggingPasteboard.releaseGlobally() }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}

final class FolderStripDropTests: ChatListTestCase {
    func testAChatIsFollowedOverTheStripAndLandsOnlyInAFolderThatTakesIt() throws {
        let context = DownloadsContext(), friend = context.chats.open.id.peerId, peer = EnginePeer(try XCTUnwrap(context.chats.open.peers[friend]))
        let tabs = [ChatListFilter.allChats, folder(7), folder(8, included: [friend])], strip = ChatListLoomFolders()
        defer { context.chats.close() }
        _ = try context.chats.value(context.engine.account.postbox.transaction { $0.updatePeerChatListInclusion(friend, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 1)) })
        _ = try context.chats.value(context.engine.peers.updateChatListFiltersInteractively { _ in tabs })
        strip.set(item: ChatListRevealItem(context: context, tabs: tabs, selected: .allChats, counters: ChatListFilterBadges(total: 0, filters: []), storyReveal: nil))
        let screen = try XCTUnwrap(strip.screen), view = try XCTUnwrap(screen.platformView), window = TestWindow.make(CGSize(width: 320, height: 40))
        screen.view.frame = CGRect(x: 0, y: 0, width: 320, height: 40)
        window.show(screen.view)
        window.orderFront(nil)
        defer { window.close() }
        view.updateNow()
        let origin = LoomView(document: try LoomCompiler.compile("Rect().frame(width: 50, height: 50).background(.accent).id(\"avatar\")"), frame: CGRect(x: 0, y: 0, width: 50, height: 50), trust: .app)
        origin.updateNow()
        let presentation = try XCTUnwrap(ChatListFolderDragPresentation(origin: try XCTUnwrap(ChatListFolderLoomSurface(view: origin, id: "avatar")), decorations: [], ink: NSColor.black.cgColor))
        let source = ChatListFolderDragSource(context: context, peer: peer, presentation: presentation, validSurface: { true }), drag = ChatDrag(source.token, in: window)
        func move(_ id: String) throws -> NSDragOperation {
            let frame = try XCTUnwrap(view.pageRect(id: id))
            drag.draggingLocation = view.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
            source.point = window.convertPoint(toScreen: drag.draggingLocation)
            source.follower?.update(source)
            return view.draggingUpdated(drag)
        }
        XCTAssertTrue(view.registeredDraggedTypes.contains(.loomAppDrag))
        _ = view.draggingEntered(drag)
        _ = try move("folder.8")
        XCTAssertNotNil(source.follower)
        let loaded = Date(timeIntervalSinceNow: 5)
        while screen.slotValue("dropFolders") != .list([.string("7")]), Date() < loaded { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertEqual(screen.slotValue("dropFolders"), .list([.string("7")]))
        XCTAssertEqual(try move("folder.8"), [])
        XCTAssertEqual(try move("folder.-1"), [])
        XCTAssertEqual(try move("folder.7"), .copy)
        XCTAssertTrue(view.subviews.contains { $0 is LoomView })
        view.draggingExited(drag)
        XCTAssertEqual(screen.slotValue("dropFolders"), .list([]))
        XCTAssertNil(source.follower)
        XCTAssertEqual(view.draggingEntered(drag), [])
        XCTAssertEqual(try move("folder.7"), .copy)
        XCTAssertTrue(view.prepareForDragOperation(drag) && view.performDragOperation(drag))
        (view as NSDraggingDestination).draggingEnded?(drag)
        XCTAssertFalse(source.isActive)
        var filters: [ChatListFilter] = []
        let disposable = context.engine.peers.updatedChatListFilters().start(next: { filters = $0 })
        defer { disposable.dispose() }
        while filters.first(where: { $0.folderId == 7 })?.data?.includePeers.peers != [friend], Date() < loaded { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertEqual(filters.first { $0.folderId == 7 }?.data?.includePeers.peers, [friend])
        source.consume()
    }
}

final class DragFeedbackMacTests: XCTestCase {
    func testATargetIsSnapshottedAndHiddenUntilTheWaveIsRemoved() throws {
        let source = """
        VStack(spacing: 0) {
            HStack {
                Rect().frame(width: 32, height: 32).background(.accent).id("icon")
                Text("9").font(size: 10).frame(width: 12, height: 12).background(.text).id("badge")
                Text("Folder").font(size: 10).id("title")
            }.frame(height: 60).id("row")
        }
        """
        let document = try LoomCompiler.compile(source), frame = CGRect(x: 0, y: 0, width: 140, height: 140)
        let page = LoomApplicationPage(id: "drop.feedback", document: document, context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:], frame: frame, trust: .app)
        XCTAssertFalse(page.platformView is LoomView)
        for view: any LoomPageView in [LoomView(document: document, frame: frame), page.platformView] { try hidesUntilRemoved(view) }
    }

    private func hidesUntilRemoved(_ view: any LoomPageView) throws {
        let window = TestWindow.make(view.frame.size)
        window.show(view)
        defer { window.close() }
        view.updateNow()
        let targets = ChatListFolderLoomTargets(view: view)
        targets.update([("row", ["icon", "badge", "title"])])
        let row = try XCTUnwrap(targets.row("row")), contents = try XCTUnwrap(targets.contents("row"))
        let overlay = ChatListFolderDropOverlay(frame: view.bounds, theme: .light)
        view.addSubview(overlay.view)
        let highlight = ChatListFolderDropHighlight(overlay: overlay), images = try contents.map { try XCTUnwrap($0.snapshot(scale: 2)) }
        let feedback = ChatListFolderDropFeedback(filterId: 1, row: row, contents: contents, overlay: overlay,
                                                 appearance: (NSObject(), true, { [(images[0], images[1], images[2]), (images[1], images[1], images[1]), (images[2], images[0], images[2])] }), highlight: highlight)
        feedback.update(scale: 1.5, selected: true, offset: 5)
        let layers = ["icon", "badge", "title"].flatMap { id in
            let parts = view.attachmentLayers(id: id)
            XCTAssertFalse(parts.isEmpty)
            return parts
        }
        XCTAssertTrue(layers.allSatisfy { $0.animationKeys()?.contains(where: { $0.hasPrefix("loom.elementBacking.") }) == true })
        feedback.remove()
        XCTAssertTrue(layers.allSatisfy { $0.animationKeys()?.contains(where: { $0.hasPrefix("loom.elementBacking.") }) != true })
        highlight.remove()
        overlay.detach()
    }
}
