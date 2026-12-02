import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomCompiler
import LoomTelegram

final class DropTestDraggingInfo: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    var draggingLocation: NSPoint
    weak var window: NSWindow?

    init(files: [String] = [], text: String? = nil, image: Bool = false, location: NSPoint, window: NSWindow?) {
        draggingPasteboard = NSPasteboard(name: NSPasteboard.Name("loom.test.drop.\(UUID().uuidString)"))
        draggingPasteboard.clearContents()
        var objects: [NSPasteboardWriting] = files.map { URL(fileURLWithPath: $0) as NSURL }
        if let text = text { objects.append(text as NSString) }
        if !objects.isEmpty { draggingPasteboard.writeObjects(objects) }
        if image { draggingPasteboard.setData(NSImage(size: NSSize(width: 2, height: 2)).tiffRepresentation ?? Data([0]), forType: .tiff) }
        draggingLocation = location
        self.window = window
    }

    deinit { draggingPasteboard.releaseGlobally() }

    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

final class DropTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, size: NSSize = NSSize(width: 300, height: 200), trust: LoomTrust = .app) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(origin: .zero, size: size), trust: trust)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func info(_ view: LoomView, _ p: CGPoint, files: [String] = ["/tmp/a.jpg", "/tmp/b.txt"], text: String? = nil, image: Bool = false) -> DropTestDraggingInfo {
        DropTestDraggingInfo(files: files, text: text, image: image, location: view.convert(p, to: nil), window: view.window)
    }

    private let zones = """
    state dragging = false
    state over = -1
    state outer = 0
    state card = 0
    state gotKinds = []
    state gotFiles = []
    state dropped = -1
    state droppedFiles = []
    state board = ""
    ZStack(alignment: .topLeading) {
        if dragging {
            DropZones {
                DropCard(title: "Drop files here", desc: "to send them without compression", targeted: over == 0).onDropHover { card += 1; if hovering { over = 0 } else { if over == 0 { over = -1 } } }.onDrop { dropped = 0; droppedFiles = files; board = pasteboard }
                DropCard(title: "Drop files here", desc: "to send them in a quick way", targeted: over == 1).onDropHover { card += 1; if hovering { over = 1 } else { if over == 1 { over = -1 } } }.onDrop { dropped = 1; droppedFiles = files; board = pasteboard }
            }
        }
    }.frame(width: 300, height: 200).dropKinds("files,image").onDropHover { outer += 1; dragging = hovering; gotKinds = kinds; gotFiles = files }
    """

    private let top = CGPoint(x: 150, y: 40)
    private let bottom = CGPoint(x: 150, y: 160)
    private let margin = CGPoint(x: 3, y: 100)

    func testDropPropsSurviveTheBinaryRoundTrip() throws {
        let doc = try LoomCompiler.compile("Rect().dropKinds(\"text\").onDropHover { emit(\"h\", hovering, kinds, files, text) }.onDrop { emit(\"d\", kinds, files, text, pasteboard) }")
        let decoded = try Document(data: doc.encoded())
        let keys = Set(decoded.nodes.flatMap { $0.props.map(\.key) })
        XCTAssertTrue(keys.isSuperset(of: [.dropKinds, .onDropHover, .onDrop]))
    }

    func testDropKindsParse() {
        XCTAssertEqual(DropKinds.parse(.string("files,image")), DropKinds.files | DropKinds.image)
        XCTAssertEqual(DropKinds.parse(.list([.string("text")])), DropKinds.text)
        XCTAssertEqual(DropKinds.parse(.string("nonsense")), DropKinds.all)
        XCTAssertEqual(DropKinds.list(DropKinds.files | DropKinds.text), .list([.string("files"), .string("text")]))
    }

    func testOnlyDocumentsWithADropViewRegisterForDrags() throws {
        let plain = try makeView("Rect().frame(width: 100, height: 100).onHover { }")
        XCTAssertFalse(plain.runtime.dropTargets)
        XCTAssertTrue(plain.registeredDraggedTypes.isEmpty)
        let target = try makeView("Rect().frame(width: 100, height: 100).onDrop { }")
        XCTAssertTrue(target.runtime.dropTargets)
        XCTAssertTrue(target.registeredDraggedTypes.contains(.fileURL))
        XCTAssertTrue(target.registeredDraggedTypes.contains(.string))
    }

    func testADropViewThatAppearsLaterRegisters() throws {
        let view = try makeView("state on = false\nVStack { if on { Rect().frame(width: 100, height: 100).onDropHover { } } }")
        XCTAssertTrue(view.registeredDraggedTypes.isEmpty)
        view.runtime.set("on", .bool(true))
        view.updateNow()
        XCTAssertTrue(view.registeredDraggedTypes.contains(.fileURL))
    }

    func testEnterShowsTheCardsAndTargetsTheCardUnderThePointerInTheSameEvent() throws {
        let view = try makeView(zones)
        let op = view.draggingEntered(info(view, top))
        XCTAssertEqual(op, .copy)
        XCTAssertEqual(view.runtime.value(of: "dragging"), .bool(true))
        XCTAssertEqual(view.runtime.value(of: "over"), .int(0))
        XCTAssertEqual(view.runtime.value(of: "outer"), .int(1))
        XCTAssertEqual(view.runtime.value(of: "card"), .int(1))
        XCTAssertEqual(view.runtime.value(of: "gotKinds"), .list([.string("files")]))
        XCTAssertEqual(view.runtime.value(of: "gotFiles"), .list([.string("/tmp/a.jpg"), .string("/tmp/b.txt")]))
    }

    func testUntrustedDocumentsSeeOnlyKindsUntilTheDrop() throws {
        let view = try makeView(zones, trust: .untrusted)
        let drag = info(view, top)
        _ = view.draggingEntered(drag)
        XCTAssertEqual(view.runtime.value(of: "gotKinds"), .list([.string("files")]))
        XCTAssertEqual(view.runtime.value(of: "gotFiles"), .list([]))
        XCTAssertTrue(view.performDragOperation(drag))
        XCTAssertEqual(view.runtime.value(of: "droppedFiles"), .list([.string("/tmp/a.jpg"), .string("/tmp/b.txt")]))
    }

    func testMovingBetweenCardsRetargetsOnceAndKeepsTheOuterTarget() throws {
        let view = try makeView(zones)
        _ = view.draggingEntered(info(view, top))
        _ = view.draggingUpdated(info(view, top))
        XCTAssertEqual(view.runtime.value(of: "card"), .int(1))
        _ = view.draggingUpdated(info(view, bottom))
        XCTAssertEqual(view.runtime.value(of: "over"), .int(1))
        XCTAssertEqual(view.runtime.value(of: "card"), .int(3))
        _ = view.draggingUpdated(info(view, margin))
        XCTAssertEqual(view.runtime.value(of: "over"), .int(-1))
        XCTAssertEqual(view.runtime.value(of: "outer"), .int(1))
        XCTAssertEqual(view.runtime.value(of: "dragging"), .bool(true))
    }

    func testExitAndEndClearEveryTargetOnce() throws {
        let view = try makeView(zones)
        _ = view.draggingEntered(info(view, top))
        view.draggingExited(nil)
        view.draggingEnded(info(view, top))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "dragging"), .bool(false))
        XCTAssertEqual(view.runtime.value(of: "over"), .int(-1))
        XCTAssertEqual(view.runtime.value(of: "outer"), .int(2))
        XCTAssertEqual(view.runtime.value(of: "card"), .int(2))
    }

    func testDropRunsTheCardUnderThePointerWithTheFiles() throws {
        let view = try makeView(zones)
        let drag = info(view, bottom)
        _ = view.draggingEntered(drag)
        XCTAssertTrue(view.prepareForDragOperation(drag))
        XCTAssertTrue(view.performDragOperation(drag))
        view.draggingEnded(drag)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "dropped"), .int(1))
        XCTAssertEqual(view.runtime.value(of: "droppedFiles"), .list([.string("/tmp/a.jpg"), .string("/tmp/b.txt")]))
        XCTAssertEqual(view.runtime.value(of: "board"), .string(drag.draggingPasteboard.name.rawValue))
        XCTAssertEqual(view.runtime.value(of: "dragging"), .bool(false))
        XCTAssertEqual(view.runtime.value(of: "outer"), .int(2))
    }

    func testDropOutsideEveryCardIsRefused() throws {
        let view = try makeView(zones)
        let drag = info(view, margin)
        _ = view.draggingEntered(drag)
        XCTAssertFalse(view.performDragOperation(drag))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "dropped"), .int(-1))
        XCTAssertEqual(view.runtime.value(of: "dragging"), .bool(false))
    }

    func testKindsFilterTheTargets() throws {
        let source = """
        state hits = 0
        state gotText = ""
        state got = []
        ZStack { Rect().frame(width: 300, height: 200).dropKinds("text").onDropHover { hits += 1 }.onDrop { gotText = text; got = kinds } }
        """
        let view = try makeView(source)
        XCTAssertEqual(view.draggingEntered(info(view, top)), [])
        XCTAssertEqual(view.runtime.value(of: "hits"), .int(0))
        view.draggingExited(nil)
        let drag = info(view, top, files: [], text: "hello")
        XCTAssertEqual(view.draggingEntered(drag), .copy)
        XCTAssertEqual(view.runtime.value(of: "hits"), .int(1))
        XCTAssertTrue(view.performDragOperation(drag))
        XCTAssertEqual(view.runtime.value(of: "gotText"), .string("hello"))
        XCTAssertEqual(view.runtime.value(of: "got"), .list([.string("text")]))
    }

    func testImageDataIsAKindAndTheLibraryReadsItFromThePasteboard() throws {
        let view = try makeView("state got = []\nstate board = \"\"\nRect().frame(width: 300, height: 200).dropKinds(\"image\").onDrop { got = kinds; board = pasteboard }")
        let drag = info(view, top, files: [], image: true)
        XCTAssertEqual(view.draggingEntered(drag), .copy)
        XCTAssertTrue(view.performDragOperation(drag))
        XCTAssertEqual(view.runtime.value(of: "got"), .list([.string("image")]))
        guard case let .string(name) = view.runtime.value(of: "board") else { return XCTFail() }
        XCTAssertNotNil(NSPasteboard(name: NSPasteboard.Name(name)).data(forType: .tiff))
    }

    func testDisabledTargetsAreSkipped() throws {
        let view = try makeView("state hits = 0\nRect().frame(width: 300, height: 200).disabled(true).onDropHover { hits += 1 }")
        XCTAssertEqual(view.draggingEntered(info(view, top)), [])
        XCTAssertEqual(view.runtime.value(of: "hits"), .int(0))
    }

    func testCeilSharesGivesEveryFlexibleChildTheRoundedUpShare() throws {
        let view = try makeView("VStack(spacing: 8) { Rect().grow(); Rect().grow(); Rect().grow() }.ceilShares().frame(width: 100, height: 285)", size: NSSize(width: 100, height: 285))
        var rects: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == .rect { rects.append($0) } }
        XCTAssertEqual(rects.map(\.frame.height), [90, 90, 90])
        XCTAssertEqual(rects.map(\.frame.minY), [0, 98, 196])
        let plain = try makeView("VStack(spacing: 8) { Rect().grow(); Rect().grow(); Rect().grow() }.frame(width: 100, height: 285)", size: NSSize(width: 100, height: 285))
        var floors: [Element] = []
        plain.runtime.root.forEachDescendant { if $0.kind == .rect { floors.append($0) } }
        XCTAssertEqual(floors.map(\.frame.height), [89, 90, 90])
    }

    func testAFadeWithItsOwnCurveFadesInAndOutWithIt() throws {
        let view = try makeView("state on = false\nZStack { if on { Rect().frame(width: 50, height: 50).background(.accent).transition(.fade).animation(duration: 0.25, curve: \"easeOut\") } }.frame(width: 300, height: 200)")
        view.runtime.set("on", .bool(true))
        view.updateNow()
        var rect: Element?
        view.runtime.root.forEachDescendant { if $0.kind == .rect { rect = $0 } }
        let layer = try XCTUnwrap(rect?.renderObject as? CALayer)
        let appear = try XCTUnwrap(layer.animation(forKey: "appear") as? CABasicAnimation)
        XCTAssertEqual(appear.duration, 0.25, accuracy: 0.0001)
        XCTAssertEqual(appear.timingFunction, CAMediaTimingFunction(name: .easeOut))
        view.runtime.set("on", .bool(false))
        view.updateNow()
        let retire = try XCTUnwrap(layer.animation(forKey: "retire") as? CABasicAnimation)
        XCTAssertEqual(retire.duration, 0.25, accuracy: 0.0001)
        XCTAssertEqual(retire.timingFunction, CAMediaTimingFunction(name: .easeOut))
        XCTAssertEqual(retire.toValue as? Float, 0)
    }

    func testAPlainFadeKeepsItsDefaultTiming() throws {
        let view = try makeView("state on = false\nZStack { if on { Rect().frame(width: 50, height: 50).background(.accent).transition(.fade) } }.frame(width: 300, height: 200)")
        view.runtime.set("on", .bool(true))
        view.updateNow()
        var rect: Element?
        view.runtime.root.forEachDescendant { if $0.kind == .rect { rect = $0 } }
        let layer = try XCTUnwrap(rect?.renderObject as? CALayer)
        let appear = try XCTUnwrap(layer.animation(forKey: "appear") as? CABasicAnimation)
        XCTAssertEqual(appear.duration, 0.2, accuracy: 0.0001)
        XCTAssertNil(appear.timingFunction)
        view.runtime.set("on", .bool(false))
        view.updateNow()
        XCTAssertNil(layer.animation(forKey: "retire"))
    }

    func testDropCardTargetedBorderFollowsThePointer() throws {
        let view = try makeView(zones)
        _ = view.draggingEntered(info(view, top))
        var cards: [Element] = []
        view.runtime.root.forEachDescendant { if $0.style.onDrop != nil { cards.append($0) } }
        XCTAssertEqual(cards.count, 2)
        let accent = view.theme.colors["accent"]
        let separator = view.theme.colors["separator"]
        XCTAssertEqual((cards[0].renderObject as? CALayer)?.borderColor, accent)
        XCTAssertEqual((cards[1].renderObject as? CALayer)?.borderColor, separator)
        XCTAssertEqual((cards[0].renderObject as? CALayer)?.borderWidth, 2)
        XCTAssertEqual(cards[0].frame.minY, 8)
        XCTAssertEqual(cards[0].frame.height, 88)
        XCTAssertEqual(cards[1].frame.height, 88)
        XCTAssertEqual(cards[1].frame.minY, 104)
    }
}
