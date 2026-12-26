import DocumentXPC
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import XCTest
@testable import ImageCanvasUI

final class EditImageCutoutTests: XCTestCase {
    func testCutoutLandsInItsPlaceOnAClearCanvas() throws {
        let subject = try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data(1 ... 8))))
        let canvas = try XCTUnwrap(editImageCanvasCutoutImage(subject, in: CGRect(x: 1 / 3.0, y: 0.5, width: 2 / 3.0, height: 0.5)))
        XCTAssertEqual([canvas.width, canvas.height], [3, 2])
        XCTAssertEqual(canvas.pixels?.premultipliedRGBA, Data(count: 4) + Data(1 ... 8) + Data(count: 12))
        let clipped = try XCTUnwrap(editImageCanvasCutoutImage(subject, in: CGRect(x: 0.6, y: 0.5, width: 2 / 3.0, height: 0.5)))
        XCTAssertEqual(clipped.pixels?.premultipliedRGBA, Data(count: 8) + Data(1 ... 4) + Data(count: 12))
        XCTAssertNil(editImageCanvasCutoutImage(subject, in: CGRect(x: .nan, y: 0.5, width: 2 / 3.0, height: 0.5)))
        XCTAssertNil(editImageCanvasCutoutImage(subject, in: CGRect(x: 0, y: 0, width: 1, height: 1e-9)))
    }
}

@available(macOS 14.0, *)
final class EditImageCutoutScreenTests: XCTestCase {
    #if os(macOS)
    private lazy var window: Window = {
        _ = NSApplication.shared
        return Window(contentRect: CGRect(x: 0, y: 0, width: 800, height: 700), styleMask: .borderless, backing: .buffered, defer: true)
    }()
    #else
    private lazy var window = PortableWindow(size: CGSize(width: 800, height: 700))
    #endif
    private let mouse = Mouse(), helpers = HeadlessIsolatedHelpers(), points = Atomic<[CGPoint?]>(value: []), found = Atomic<CGRect?>(value: nil)
    private var toasts: [String] = [], restore: [() -> Void] = [], modal: LoomDocumentModal?

    override func setUpWithError() throws {
        try super.setUpWithError()
        installCanvasHooks(try canvasBitmap(1, 1))
        let platform = Platform.current, toast = LoomToast.presentProvider
        restore = [{ Platform.install(platform) }, { LoomToast.presentProvider = toast }]
        Platform.install(Platform.headless(isolatedHelpers: helpers, input: DesktopInput(host: mouse)))
        LoomToast.presentProvider = { [unowned self] request, _ in toasts.append(request.text); return nil }
        helpers.handle(IsolatedHelper.documentRecognition.name) { [points, found] request, answer in
            guard let sent = DocumentRequest(request.message, as: request.operation), case let .liftSubject(point) = sent.kind else { return answer(.reply(Data())) }
            _ = points.modify { $0 + [point] }
            answer(found.with { $0 }.flatMap(Self.cut).map { .message($0) } ?? .reply(Data()))
        }
    }

    override func tearDown() {
        modal?.dismiss(.noneDelayed(duration: 0))
        restore.forEach { $0() }
        super.tearDown()
    }

    private static func cut(_ rect: CGRect) -> IsolatedMessage? {
        #if os(macOS)
        let surface = DocumentLimits.makeSurface(width: 8, height: 4)
        #else
        let surface = DocumentSurface(width: 8, height: 4, bytesPerRow: 32, pixelFormat: DocumentSurface.rgbaFormat, pixels: Data(repeating: 255, count: 128))
        #endif
        guard let surface, let metadata = try? JSONEncoder().encode(DocumentSubject(width: 8, height: 4, rect: rect)) else { return nil }
        return DocumentReply.picture(metadata, surface: surface)
    }

    private func open(_ completion: @escaping (URL, CGSize) -> Void = { _, _ in }) throws -> LoomView {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let cutout = ImageCutout(try canvasBitmap(80, 40), window: window, completion: completion)
        let source = try XCTUnwrap(LoomScreenRegistry.entry("imagecanvas.cutout")?.source)
        let libraries = LoomTelegramLibraries.registry()
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [window] _ in window }, account: { _ in nil }, menu: { _ in (environment.context, nil) }))
        var config = LoomScreenConfiguration(environment: environment)
        cutout.bind(&config)
        let controller = try XCTUnwrap(LoomScreens.make(source, environment: config.environment ?? environment, account: nil,
                                                       state: config.state, libraries: libraries, images: config.images,
                                                       onResult: cutout.finish, onClose: cutout.close) as? LoomScreenModal)
        cutout.attach(controller.screen)
        let modal = LoomDocumentModal(controller: controller, for: window, animated: false, isOverlay: false, animationType: .bottomToCenter)
        modal.show()
        self.modal = modal
        let view = try XCTUnwrap(controller.screen.loomView)
        view.updateNow()
        return view
    }

    private func press(_ view: LoomView, x: CGFloat = 0.5, y: CGFloat = 0.5, _ kind: PlatformEventKind = .mouseUp) throws {
        let photo = view.rect(of: try XCTUnwrap(view.element(id: "photo")))
        let point = view.convert(CGPoint(x: photo.minX + photo.width * x, y: photo.minY + photo.height * y), to: nil)
        mouse.currentEvent = DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: window, location: point)
        _ = view.runtime.handle("photo", [])
    }

    private func wait(_ what: String, line: UInt = #line, until done: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 10)
        while !done(), deadline > Date() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertTrue(done(), what, line: line)
    }

    func testAPressCutsTheObjectUnderItAndDoneMakesAStickerOfIt() throws {
        _ = found.swap(CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25))
        var sticker: (url: URL, size: CGSize)?
        let view = try open { sticker = ($0, $1) }
        try press(view, x: 0.25, y: 0.75)
        XCTAssertEqual(view.runtime.value(of: "processing"), .bool(true))
        wait("cut") { view.runtime.value(of: "subject") != .null }
        let point = try XCTUnwrap(points.with { $0 }.first ?? nil)
        XCTAssertEqual(point.x, 0.25, accuracy: 0.02)
        XCTAssertEqual(point.y, 0.25, accuracy: 0.02)
        view.updateNow()
        XCTAssertNil(view.element(id: "photo"))
        XCTAssertNotNil(view.element(id: "subject"))
        _ = view.runtime.handle("done", [])
        wait("saved") { sticker != nil }
        let file = try XCTUnwrap(sticker)
        defer { try? FileManager.default.removeItem(at: file.url) }
        XCTAssertEqual(file.size, CGSize(width: 512, height: 256))
        XCTAssertEqual(try Data(contentsOf: file.url).dropFirst(8).prefix(4), Data("WEBP".utf8))
    }

    func testAPhotoWithoutAnObjectSaysSoAndCanBePressedAgain() throws {
        let view = try open()
        for count in 1 ... 2 {
            try press(view)
            wait("answered") { self.toasts.count == count }
            XCTAssertEqual(view.runtime.value(of: "processing"), .bool(false))
            XCTAssertEqual(view.runtime.value(of: "subject"), .null)
        }
        XCTAssertEqual(points.with { $0.count }, 2)
    }

    func testOnlyAReleasedPressInsideThePhotoAsksTheHelper() throws {
        let view = try open()
        try press(view, .mouseDown)
        try press(view, x: 1.2)
        mouse.currentEvent = nil
        _ = view.runtime.handle("photo", [])
        XCTAssertEqual(view.runtime.value(of: "processing"), .bool(false))
        XCTAssertEqual(points.with { $0.count }, 0)
        XCTAssertEqual(toasts, [])
    }
}

private final class Mouse: DesktopInputHost {
    var currentEvent: DesktopInputEvent?
    let mouseLocation = CGPoint.zero, pressedMouseButtons = 0, keyboardLanguages: [String] = [], keyboardLanguage: String? = nil, idleTime: TimeInterval = 0
    let keyboardSelectionDidChange = Notification.Name("test.keyboard")
    func postEvent(_ event: DesktopInputEvent, atStart: Bool) {}
}
