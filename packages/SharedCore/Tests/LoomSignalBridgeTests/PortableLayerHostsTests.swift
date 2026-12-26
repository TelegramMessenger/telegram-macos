#if !os(macOS)
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import PlatformServices
@testable import LoomSignalBridge
import XCTest

final class PortableLayerHostsTests: XCTestCase {
    private func makeWindow() -> PortableWindow {
        let window = PortableWindow(size: CGSize(width: 200, height: 100))
        window.origin = CGPoint(x: 30, y: 40)
        return window
    }

    private func image(_ width: Int, _ height: Int) -> LoomPixelImage {
        LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: (0 ..< width * height * 4).map { UInt8($0 % 4 == 3 ? 255 : $0 & 127) })!
    }

    func testAMountedLayerFillsItsSlot() throws {
        let slot = SimpleLayer(frame: CGRect(x: 7, y: 9, width: 60, height: 30)), layer = SimpleLayer(frame: CGRect(x: 3, y: 4, width: 20, height: 20))
        layer.anchorPoint = CGPoint(x: 0, y: 1)
        let old = SimpleLayer()
        old.addSublayer(layer)
        let container = Hosts.current.mountFilling(layer, in: slot)
        XCTAssertTrue(container.superlayer === slot && layer.superlayer === container)
        XCTAssertEqual(container.frame, CGRect(x: 0, y: 0, width: 60, height: 30))
        XCTAssertEqual(layer.bounds.size, CGSize(width: 20, height: 20))
        XCTAssertEqual(layer.shownFrame, CGRect(x: 0, y: 0, width: 60, height: 30))

        let empty = SimpleLayer()
        XCTAssertTrue(Hosts.current.mountFilling(empty, in: slot).superlayer === slot)
        XCTAssertTrue(empty.affineTransform.isIdentity)
    }

    func testAFrameOnTheScreenFollowsEveryLayerAbove() throws {
        let window = makeWindow(), host = LoomHostView(frame: CGRect(x: 10, y: 5, width: 150, height: 90))
        window.root.addSubview(host)
        let top = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 100, height: 50)), middle = SimpleLayer(frame: CGRect(x: 20, y: 10, width: 40, height: 20)), layer = SimpleLayer(frame: CGRect(x: 4, y: 6, width: 10, height: 8))
        top.addSublayer(middle)
        middle.addSublayer(layer)
        XCTAssertNil(Hosts.current.frameOnScreen(layer, in: host))
        let view = LoomLayerView(top)
        view.frame.origin = CGPoint(x: 3, y: 2)
        host.addSubview(view)
        XCTAssertEqual(Hosts.current.frameOnScreen(layer, in: host), CGRect(x: 30 + 10 + 3 + 20 + 4, y: 40 + 5 + 2 + 10 + 6, width: 10, height: 8))
        middle.anchorPoint = .zero
        middle.frame = CGRect(x: 20, y: 10, width: 40, height: 20)
        middle.setAffineTransform(LoomTransform(a: 2, b: 0, c: 0, d: 0.5, tx: 0, ty: 0))
        XCTAssertEqual(Hosts.current.frameOnScreen(layer, in: host), CGRect(x: 30 + 10 + 3 + 20 + 8, y: 40 + 5 + 2 + 10 + 3, width: 20, height: 4))
        let other = LoomHostView(frame: CGRect(x: 0, y: 0, width: 9, height: 9))
        XCTAssertNil(Hosts.current.frameOnScreen(layer, in: other))
        let second = makeWindow()
        second.root.addSubview(other)
        XCTAssertNil(Hosts.current.frameOnScreen(layer, in: other))
    }

    private final class ForeignLayer: LoomHostLayer {
        var frame = CGRect.zero
        var bounds = CGRect.zero
        var isHidden = false
        func removeFromSuperlayer() {}
    }

    private final class Owned {}

    func testAFlightThatCannotStartStillCompletes() {
        var finished = 0
        XCTAssertNil(makeWindow().fly(ForeignLayer(), from: .zero, to: CGPoint(x: 50, y: 50)) { _ in finished += 1 })
        XCTAssertEqual(finished, 1)
    }

    func testAnAccessoryGoesWithItsHost() throws {
        weak var released: Owned?
        do {
            let view = LoomView(document: try LoomCompiler.compile("Rect().frame(width: 9, height: 9)"), frame: CGRect(x: 0, y: 0, width: 9, height: 9), trust: .app), accessory = Owned()
            released = accessory
            Hosts.current.attach(accessory, to: view)
            XCTAssertTrue(Hosts.current.accessory(of: view) === accessory)
        }
        XCTAssertNil(released)
    }

    private final class CountingPresenter: LoomWindowPresenter {
        var presented = 0
        func present(_ window: LoomPresentedWindow) { presented += 1 }
        func withdraw(_ window: LoomPresentedWindow) {}
        func place(_ window: LoomPresentedWindow, _ frame: CGRect) {}
        func setFullScreen(_ window: LoomPresentedWindow, _ full: Bool) {}
        func setTitle(_ window: LoomPresentedWindow, _ title: String) {}
    }

    func testAnOverlayIsDrawnInTheWindowOfItsHost() throws {
        let presenter = CountingPresenter(), former = LoomPresentedWindow.presenter
        LoomPresentedWindow.presenter = presenter
        defer { LoomPresentedWindow.presenter = former }
        let host = makeWindow(), overlay = try XCTUnwrap(Hosts.current.overlayWindow(over: host, margin: 20))
        let view = LoomView(document: try LoomCompiler.compile("Rect().frame(width: 9, height: 9)"), frame: .zero, trust: .app)
        overlay.show(view)
        XCTAssertFalse(overlay.isAttached)
        overlay.attach()
        XCTAssertTrue(overlay.isAttached && view.hostWindow === host)
        XCTAssertEqual(presenter.presented, 0)
        host.setFrame(CGRect(x: 60, y: 70, width: 300, height: 200), display: false)
        overlay.followHost()
        XCTAssertEqual(overlay.frame, host.frame)
        XCTAssertEqual(view.convert(view.bounds, to: nil), host.root.bounds)
        host.mouseLocationOutsideOfEventStream = CGPoint(x: 250, y: 150)
        XCTAssertEqual(overlay.pointerLocation, CGPoint(x: 250, y: 150))
        XCTAssertTrue(host.root.hitTest(CGPoint(x: 250, y: 150)) === host.root)
        overlay.detach()
        XCTAssertFalse(overlay.isAttached)
        XCTAssertTrue(host.root.subviews.isEmpty)
    }

    func testTheVisibleShareFollowsTheViewsThatClip() {
        let window = makeWindow(), outer = LoomHostView(frame: CGRect(x: 0, y: 0, width: 100, height: 50)), inner = LoomHostView(frame: CGRect(x: 80, y: 0, width: 40, height: 40)), cell = LoomHostView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        inner.addSubview(cell)
        outer.addSubview(inner)
        XCTAssertEqual(cell.visibleFraction, 0)
        window.root.addSubview(outer)
        XCTAssertEqual(cell.visibleFraction, 0.5, accuracy: 1e-6)
        outer.masksToBounds = false
        XCTAssertEqual(cell.visibleFraction, 1, accuracy: 1e-6)
        cell.frame.origin.y = 30
        XCTAssertEqual(cell.visibleFraction, 0.25, accuracy: 1e-6)
        inner.frame.origin.x = 190
        XCTAssertEqual(cell.visibleFraction, 0.0625, accuracy: 1e-6)
    }

    func testAPictureKeepsItsProportions() throws {
        let surface = ImageSurface { _ in }, layer = try XCTUnwrap(surface.mountLayer as? SimpleLayer)
        surface.setImage(image(20, 10), scale: 1)
        layer.bounds.size = CGSize(width: 40, height: 40)
        XCTAssertEqual(layer.pictureFrame, CGRect(x: 0, y: 10, width: 40, height: 20))
    }

    func testAMorphTakesTheLayerAndThePictureOfItsHost() throws {
        let host = LoomHostView(frame: CGRect(x: 0, y: 0, width: 40, height: 20)), layer = try XCTUnwrap(host.layer), control = LoomInteractionView(frame: host.frame)
        layer.cornerRadius = 7
        XCTAssertEqual(host.morphLayer?.appKitLayer?.cornerRadius, 7)
        XCTAssertNil(host.morphImage)
        layer.contents = "text"
        XCTAssertNil(host.morphImage)
        for view in [host, control] { view.layer?.contents = image(6, 4) }
        XCTAssertEqual(host.morphImage?.width, 6)
        XCTAssertNil(control.morphImage)
    }

    func testAScreenKnowsWhenItsOpeningEndsAndCanSkipIt() throws {
        let host = LoomHostView(frame: CGRect(x: 0, y: 0, width: 90, height: 90)), view = LoomView(document: try LoomCompiler.compile("Rect().frame(width: 9, height: 9).id(\"pins\")"), frame: host.bounds, trust: .app), now = LoomHostMotion.now()
        host.addSubview(view)
        XCTAssertEqual(Hosts.current.transitionEnd(of: view, from: now), now)
        view.layer?.animateAlpha(from: 0, to: 1, duration: 3)
        host.layer?.animateAlpha(from: 0, to: 1, duration: 5)
        XCTAssertEqual(Hosts.current.transitionEnd(of: view, from: now), now + 5, accuracy: 0.5)
        host.layer?.removeAllAnimations()
        XCTAssertEqual(Hosts.current.transitionEnd(of: view, from: now), now + 3, accuracy: 0.5)
        Hosts.current.dropAppearAnimations(view)
        XCTAssertEqual(Hosts.current.transitionEnd(of: view, from: now), now)
        for isProtected in [true, false] {
            Hosts.current.protectFromCapture(view, element: "pins", isProtected)
            XCTAssertEqual(view.element(id: "pins")?.style.preventsCapture, isProtected)
        }
    }

    func testAFrameIsObservedUntilItIsStopped() {
        let view = LoomHostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        var changes = 0
        let stop = Hosts.current.observeFrame(of: view) { changes += 1 }
        view.setFrameSize(CGSize(width: 20, height: 10))
        stop()
        view.setFrameSize(CGSize(width: 30, height: 10))
        XCTAssertEqual(changes, 1)
    }

    func testAPointCrossesWindows() {
        let window = makeWindow(), other = makeWindow()
        other.origin = CGPoint(x: 50, y: 10)
        XCTAssertEqual(window.point(CGPoint(x: 7, y: 8), from: window), CGPoint(x: 7, y: 8))
        XCTAssertEqual(window.point(CGPoint(x: 7, y: 8), from: other), CGPoint(x: 27, y: -22))
    }

    private final class Icons: LoomPictureBackend {
        let icon: LoomPixelImage
        init(_ icon: LoomPixelImage) { self.icon = icon }
        func image(of picture: LoomVectorPicture) -> LoomPixelImage? { nil }
        func image(of symbol: LoomSymbolPicture) -> LoomImage? { symbol.name == "xmark" && symbol.weight == .bold ? LoomImage(icon, size: CGSize(width: symbol.size, height: symbol.size)) : nil }
    }

    func testAnIconIsFoundByItsNameAndTinted() throws {
        let previous = LoomPictureBackends.current
        defer { LoomPictureBackends.current = previous }
        LoomPictureBackends.current = Icons(image(4, 4))
        let icon = try XCTUnwrap(Hosts.current.symbol("xmark", color: PlatformColor(red: 1, green: 0, blue: 0, alpha: 1), size: 9, weight: .bold))
        XCTAssertEqual(icon.width, Int(9 * System.backingScale))
        let middle = icon.pixels[(icon.height / 2 * icon.bytesPerRow + icon.width / 2 * 4)...].prefix(4)
        XCTAssertTrue(middle.elementsEqual([255, 0, 0, 255]) || middle.elementsEqual([0, 0, 255, 255]))
        XCTAssertNil(Hosts.current.symbol("nothing", color: .black, size: 9, weight: .bold))
    }

    func testAPictureKeepsItsPixelsAndItsSize() throws {
        let pixels = image(6, 4), picture = PlatformImage(LoomImage(pixels, size: CGSize(width: 3, height: 2)))
        XCTAssertTrue(picture.width == 6 && picture.height == 4 && picture.scale == 2)
        XCTAssertEqual(picture.cgImage.map { Array($0.pixels) }, Array(pixels.pixels))
        XCTAssertEqual(PlatformImage(LoomImage(size: CGSize(width: 5, height: 5))), .empty)
        XCTAssertEqual(PlatformImage(LoomImage(pixels, size: .zero)), .empty)
    }

    func testTheDraggedPictureFollowsThePointer() throws {
        let window = makeWindow(), view = LoomView(document: try LoomCompiler.compile("Rect()"), frame: CGRect(x: 10, y: 5, width: 150, height: 90), trust: .app), size = CGSize(width: 20, height: 16)
        window.root.addSubview(view)
        var ended: CGRect?
        let drag = Hosts.current.dragToken("chat", PlatformPasteboardType("chat"), from: view, owner: view, event: event(.mouseDown, at: CGPoint(x: 20, y: 15), in: window), frame: CGRect(origin: CGPoint(x: 4, y: 6), size: size),
                                           image: image(20, 16), size: size, moved: { _ in }, ended: { ended = $1 })
        let picture = try XCTUnwrap(window.root.subviews.last as? LoomLayerView)
        for (kind, x, y) in [(PlatformEventKind.mouseDragged, 21, 15), (.mouseDragged, 90, 60)] {
            window.sendEvent(event(kind, at: CGPoint(x: x, y: y), in: window))
            XCTAssertEqual(picture.frame, CGRect(origin: CGPoint(x: x - 6, y: y - 4), size: size))
            XCTAssertEqual(picture.hosted.frame, CGRect(origin: .zero, size: size))
        }
        window.sendEvent(event(.mouseUp, at: CGPoint(x: 90, y: 60), in: window))
        XCTAssertNil(picture.superview)
        XCTAssertEqual(ended, CGRect(origin: CGPoint(x: 114, y: 96), size: size))
        XCTAssertNotNil(drag)
    }

    func testOpenMenusReportTheirScreenFrames() throws {
        let window = makeWindow()
        XCTAssertEqual(window.openMenuFrames, [])
        let owner = LoomHostView(frame: CGRect(x: 5, y: 5, width: 40, height: 20)), document = try LoomCompiler.compile("Rect().frame(width: 60, height: 28)")
        window.root.addSubview(owner)
        let menu = LoomMenuPresenter(entries: [LoomMenuEntry(title: "One")], style: .init(backdrop: .veil, dark: false, fill: .white)) { _ in
            LoomView(document: document, context: LoomUIContext(theme: .light, localize: { $0 }), trust: .app, rendersInitially: false)
        }
        menu.show(event: try XCTUnwrap(event(.rightMouseDown, at: CGPoint(x: 10, y: 10), in: window).loomEvent), from: owner)
        let frames = window.openMenuFrames
        XCTAssertEqual(frames.count, 1)
        let hosts = window.root.subviews.flatMap(\.subviews).filter { $0.subviews.first is LoomMenuPanel }
        XCTAssertEqual(hosts.map { $0.convert($0.bounds, to: nil).offsetBy(dx: 30, dy: 40) }, frames)
        LoomMenuPresenter.closeAll()
    }

    func testAPopupShowsItsPanelInTheWholeWindow() {
        let popup = PortableHosts().popupWindow(CGRect(x: 0, y: 0, width: 160, height: 120))
        let panel = LoomMenuPanel(content: LoomHostView(frame: CGRect(x: 0, y: 0, width: 140, height: 100)), backdrop: .veil, fill: .clear, cornerRadius: 8)
        popup.fill(with: panel, named: "picker")
        XCTAssertEqual((popup as? PortableWindow)?.name, "picker")
        XCTAssertEqual(panel.frame, CGRect(x: 0, y: 0, width: 160, height: 120))
        XCTAssertTrue(panel.superview === popup.contentHost as AnyObject?)
    }

    func testPageClipMasksBelowTheHeaderAndClearsWithoutTouchingOtherMasks() throws {
        let host = LoomHostView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        Hosts.current.clip(host, below: (top: 20, cornerRadius: 12))
        let first = try XCTUnwrap(host.layer?.mask)
        XCTAssertEqual(first.frame, CGRect(x: 0, y: 20, width: 200, height: 80))
        XCTAssertEqual(first.cornerRadius, 12)
        XCTAssertEqual(first.maskedCorners, [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        Hosts.current.clip(host, below: (top: 30, cornerRadius: 8))
        XCTAssertTrue(host.layer?.mask === first)
        XCTAssertEqual(first.frame, CGRect(x: 0, y: 30, width: 200, height: 70))
        XCTAssertEqual(first.cornerRadius, 8)
        Hosts.current.clip(host, below: nil)
        XCTAssertNil(host.layer?.mask)
        let other = SimpleLayer()
        host.layer?.mask = other
        Hosts.current.clip(host, below: nil)
        XCTAssertTrue(host.layer?.mask === other)
    }
}
#endif
