import AccountTestSupport
import Colors
import DocumentXPC
import Foundation
import FoundationUtils
import GalleryRecognition
import InputDataUI
import LoomApp
import LoomTelegram
@_spi(LoomTools) import LoomUI
import OnDeviceSpeech
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import UITestSupport
import XCTest
#if os(macOS)
import AppKit
import MacPixels
#endif

@available(macOS 14.0, *)
final class GalleryRecognitionTests: XCTestCase {
    private let photo = Promise<GalleryRecognition.Photo>((nil, nil))
    private let magnify = ValuePromise<CGFloat>(1), isVisible = ValuePromise(true), loaded = Promise<Void>()
    private let helpers = Helpers(), pasteboard = StandInPasteboard(), mouse = HeadlessInputHost()
    private var toasts: [String] = [], links: [String] = [], menu: (rows: [Value], pick: (String) -> Void)?
    private var asked: [(text: String, language: String, entities: [MessageTextEntity])] = [], checked: [String] = []
    private var translation: Signal<GalleryRecognition.Translation?, TranslationError> = .single(nil)
    private var restore: [() -> Void] = [], engine: TelegramEngine?
    private let libraries = LoomTelegramLibraries.registry()
    private let window = TestWindow.make(CGSize(width: 400, height: 400), deferred: true)

    override func setUp() {
        super.setUp()
        _ = TestTheme.systemGlassOnce
        let platform = Platform.current, toast = LoomToast.presentProvider, main = InputDataUIHooks.mainWindow, menus = InputDataUIHooks.loomEnvironment
        restore = [{ Platform.install(platform) }, { LoomToast.presentProvider = toast }, { InputDataUIHooks.install(mainWindow: main, loomEnvironment: menus) }]
        Platform.install(Platform.headless(isolatedHelpers: helpers.backend, pasteboard: pasteboard, input: DesktopInput(host: mouse)))
        LoomToast.presentProvider = { [unowned self] request, _ in toasts.append(request.text); return nil }
        InputDataUIHooks.install(mainWindow: main, loomEnvironment: { [environment] _ in environment })
        libraries.implementAction("ui.copy") { [unowned self] text, _ in pasteboard.copy(text[0].text); toasts.append(text[1].text) }
        libraries.implementAction("ui.menu") { [unowned self] menu, call in self.menu = (menu[1].asList ?? [], { call.send(menu[0].text, [.string($0)]); settle() }) }
    }

    override func tearDown() {
        restore.forEach { $0() }
        super.tearDown()
    }

    private lazy var environment = LoomUIEnvironment { [libraries] in
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        return context
    }

    private func press(_ id: String, in page: GalleryRecognition, _ kinds: [PlatformEventKind] = [.mouseDown, .mouseUp]) throws {
        page.view.updateNow()
        let area = try XCTUnwrap(page.view.pageRect(id: id)), point = CGPoint(x: area.midX, y: area.midY)
        guard kinds == [.rightMouseDown] else { return kinds.forEach { window.press($0, at: point, of: page.view) } }
        let event = window.mouseEvent(.rightMouseDown, at: page.view.convert(point, to: nil))
        #if os(macOS)
        if let event = event as? NSEvent { page.view.rightMouseDown(with: event) }
        #endif
        page.view.deliver(event)
    }

    private func page(allowsTranslation: Bool = true) throws -> GalleryRecognition {
        let page = try XCTUnwrap(GalleryRecognition(environment: environment, engine: engine, photo: photo.get(), magnify: magnify.get(), isVisible: isVisible.get(), loaded: loaded.get(),
                                                    allowsTranslation: { [unowned self] in checked.append($0); return allowsTranslation },
                                                    translate: { [unowned self] in asked.append(($0, $1, $2)); return translation |> delay(0.05, queue: .mainQueue()) }))
        page.openLink = { [unowned self] in links.append($0) }
        page.view.frame = CGRect(x: 0, y: 0, width: 400, height: 400)
        window.contentHost?.attachSlot(page.view, below: nil)
        return page
    }

    private func show(id: EngineMedia.Id? = nil, isLoaded: Bool = true) throws {
        let pixels = try XCTUnwrap(PlatformImage(width: 16, height: 16, pixels: PlatformPixels(premultipliedRGBA: Data(repeating: 255, count: 16 * 16 * 4)))?.cgImage)
        photo.set(.single((LoomImage(pixels, size: CGSize(width: 16, height: 16)), id)))
        if isLoaded { loaded.set(.single(Void())) }
    }

    private func wait(_ what: String, until done: @escaping () -> Bool, line: UInt = #line) {
        let deadline = Date(timeIntervalSinceNow: 10)
        while !done(), deadline > Date() { settle(0.01) }
        XCTAssertTrue(done(), what, line: line)
    }

    private func settle(_ seconds: TimeInterval = 0.3) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    private func recognized(_ page: GalleryRecognition) -> LoomRecord? {
        guard case let .record(value) = page.view.value(of: "recognition"), value["blocks"] != nil else { return nil }
        return value
    }

    private func recognizedPage(_ found: [DocumentRecognition], allowsTranslation: Bool = true) throws -> GalleryRecognition {
        helpers.found = found
        let page = try page(allowsTranslation: allowsTranslation)
        try show()
        wait("recognized") { self.recognized(page) != nil }
        return page
    }

    func testTheDocumentGetsTheTextAndTheCodesWithTheirCorners() throws {
        let page = try recognizedPage([.sample(.text, "hello"), .sample(.qr, "https://t.me/durov"), .sample(.qr, "WIFI:S:Home"), .sample(.text, "world")])
        let corners: [String: Value] = ["tl": .list([.double(0.25), .double(0.75)]), "tr": .list([.double(0.5), .double(0.75)]),
                                        "br": .list([.double(0.5), .double(0.5)]), "bl": .list([.double(0.25), .double(0.5)])]
        let record = { (values: [String: Value]) in Value.record(LoomRecord(corners.merging(values) { $1 })) }
        XCTAssertEqual(recognized(page)?["blocks"], .list([record(["text": .string("hello")]), record(["text": .string("world")])]))
        XCTAssertEqual(recognized(page)?["barcodes"], .list([record(["payload": .string("https://t.me/durov"), "link": .string("https://t.me/durov")]),
                                                             record(["payload": .string("WIFI:S:Home"), "link": .null])]))
        XCTAssertTrue(page.hasRecognition)
        XCTAssertEqual(helpers.recognized, 1)
    }

    func testOnlyALoadedVisiblePhotoInItsOwnSizeIsRead() throws {
        let page = try page()
        magnify.set(2)
        try show()
        settle()
        XCTAssertEqual(helpers.recognized, 0)
        isVisible.set(false)
        magnify.set(1)
        settle()
        XCTAssertEqual(helpers.recognized, 0)
        isVisible.set(true)
        wait("read") { self.recognized(page) != nil }
        XCTAssertEqual(helpers.recognized, 1)
        magnify.set(2)
        wait("forgotten") { !page.hasRecognition }
    }

    func testAPhotoIsReadOnceItsFileIsLoadedAndNotAgain() throws {
        let page = try page()
        try show(isLoaded: false)
        settle()
        XCTAssertEqual(helpers.recognized, 0)
        XCTAssertFalse(page.canLiftSubject)
        loaded.set(.single(Void()))
        wait("read") { page.canLiftSubject && self.helpers.recognized == 1 }
        loaded.set(.single(Void()))
        settle()
        XCTAssertEqual(helpers.recognized, 1)
    }

    func testAnAnswerIsStoredForThePhotoAndNotForARotatedOne() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gallery-recognition-" + UUID().uuidString)
        defer { OfflineAccount.removeAccountDirectory(folder) }
        engine = TelegramEngine(account: try OfflineAccount.open(at: folder.path).account)
        defer { engine = nil }
        helpers.found = [.sample(.text, "hello")]
        let id = EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 1)
        for (shown, asked) in [(id, 1), (id, 1), (nil, 2), (nil, 3)] as [(EngineMedia.Id?, Int)] {
            try show(id: shown)
            let page = try page()
            wait("recognized") { self.recognized(page) != nil }
            XCTAssertEqual(helpers.recognized, asked)
        }
    }

    func testPressingACodeOpensItsLinkAndCopiesAnythingElse() throws {
        let page = try recognizedPage([.sample(.qr, "tg://resolve?domain=durov"), .sample(.qr, "WIFI:S:Home", at: 0.625)])
        try press("codeArea-0", in: page)
        XCTAssertEqual(links, ["tg://resolve?domain=durov"])
        XCTAssertNil(pasteboard.string(forType: .string))
        XCTAssertEqual(toasts, [])
        try press("codeArea-1", in: page)
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(pasteboard.string(forType: .string), "WIFI:S:Home")
        XCTAssertEqual(toasts.count, 1)
        XCTAssertNil(page.view.pageRect(id: "codeArea-2"))
    }

    func testTheMenuOfACodeOpensAndCopies() throws {
        let page = try recognizedPage([.sample(.qr, "tg://resolve?domain=durov"), .sample(.qr, "WIFI:S:Home", at: 0.625)])
        try press("codeArea-0", in: page, [.rightMouseDown])
        XCTAssertNil(menu)
        mouse.currentEvent = DesktopInputEvent(typeMask: PlatformEventKind.rightMouseDown.mask, kind: .rightMouseDown, hostWindow: window, location: .zero)
        try press("codeArea-0", in: page, [.rightMouseDown])
        XCTAssertEqual(menu?.rows.count, 2)
        menu?.pick("openLink")
        XCTAssertEqual(links, ["tg://resolve?domain=durov"])
        menu?.pick("copy")
        XCTAssertEqual(pasteboard.string(forType: .string), "tg://resolve?domain=durov")
        try press("codeArea-1", in: page, [.rightMouseDown])
        XCTAssertEqual(menu?.rows.count, 1)
        menu?.pick("copy")
        XCTAssertEqual(pasteboard.string(forType: .string), "WIFI:S:Home")
        XCTAssertEqual([links.count, toasts.count], [1, 2])
    }

    func testSelectedTextIsCopied() throws {
        let page = try recognizedPage([.sample(.text, "hello")])
        XCTAssertFalse(page.copySelectedText())
        for (began, ended, at) in [(true, false, 90), (false, true, 210)] as [(Bool, Bool, Double)] {
            page.view.dispatch("selectionDrag", [.bool(began), .bool(ended), .double(at), .double(at)])
        }
        XCTAssertTrue(page.hasSelectedText)
        XCTAssertTrue(page.copySelectedText())
        XCTAssertEqual(pasteboard.string(forType: .string), "hello")
    }

    func testAnObjectThatIsNotFoundSaysSoAndLeavesTheClipboard() throws {
        let page = try recognizedPage([])
        pasteboard.copy("before")
        page.copySubject(at: nil)
        wait("answered") { !self.toasts.isEmpty }
        XCTAssertEqual(helpers.lifted.map(\.width), [16])
        XCTAssertEqual(pasteboard.string(forType: .string), "before")
        XCTAssertTrue(pasteboard.pictures.isEmpty)
        XCTAssertEqual(page.view.value(of: "subject"), .null)
        XCTAssertEqual(toasts.count, 1)
    }

    func testACutObjectIsShownAndThenCopied() throws {
        helpers.subject = CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25)
        let page = try recognizedPage([])
        page.copySubject(at: page.view.convert(CGPoint(x: 100, y: 100), to: nil))
        wait("shown") { page.view.value(of: "subject") != .null }
        guard case let .record(subject) = page.view.value(of: "subject") else { return XCTFail() }
        XCTAssertEqual(subject["rect"], .list([.double(0.25), .double(0.5), .double(0.5), .double(0.25)]))
        XCTAssertEqual(helpers.lifted.map(\.point), [CGPoint(x: 0.25, y: 0.75)])
        XCTAssertTrue(pasteboard.pictures.isEmpty)
        wait("copied") { !self.pasteboard.pictures.isEmpty }
        XCTAssertEqual(pasteboard.pictures.map(\.width), [8])
        XCTAssertEqual(toasts.count, 1)
    }

    func testACutObjectBecomesAStickerFile() throws {
        helpers.subject = CGRect(x: 0, y: 0, width: 1, height: 1)
        let page = try recognizedPage([])
        var path: String?
        page.sendSubjectAsSticker(at: nil) { path = $0 }
        wait("shown") { page.view.value(of: "subject") != .null }
        wait("sent") { path != nil }
        let file = URL(fileURLWithPath: try XCTUnwrap(path))
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try Data(contentsOf: file).dropFirst(8).prefix(4), Data("WEBP".utf8))
        XCTAssertTrue(pasteboard.pictures.isEmpty)
    }

    private func quote(_ range: Range<Int>) -> MessageTextEntity { MessageTextEntity(range: range, type: .BlockQuote(isCollapsed: false)) }

    func testTheTranslationReplacesTheTextAndASecondPressPutsItBack() throws {
        translation = .single(("hallo\nwelt", [MessageTextEntity(range: 0 ..< 10, type: .Bold), quote(0 ..< 5), quote(6 ..< 10)]))
        let page = try recognizedPage([.sample(.text, "hello"), .sample(.text, "world")])
        XCTAssertTrue(page.canTranslate())
        XCTAssertEqual(checked, ["hello\nworld"])
        page.toggleTranslate()
        XCTAssertTrue(page.hasTranslation())
        XCTAssertEqual(asked.map(\.text), ["helloworld"])
        XCTAssertEqual(asked.map(\.language), [Translate.normalizeLanguageCode(appAppearance.languageCode)])
        XCTAssertEqual(asked.first?.entities, [quote(0 ..< 5), quote(5 ..< 10)])
        let texts = { () -> Value? in
            guard case let .record(value) = page.view.value(of: "translation") else { return nil }
            return value["texts"]
        }
        wait("translated") { texts() != nil }
        XCTAssertEqual(texts(), .list([.string("hallo"), .string("welt")]))
        page.toggleTranslate()
        XCTAssertFalse(page.hasTranslation())
        XCTAssertEqual(page.view.value(of: "translation"), .null)
        XCTAssertEqual(asked.count, 1)
    }

    func testAFailedTranslationLeavesTheText() throws {
        translation = .fail(.generic)
        let page = try recognizedPage([.sample(.text, "hello")], allowsTranslation: false)
        XCTAssertFalse(page.canTranslate())
        page.toggleTranslate()
        wait("put back") { !page.hasTranslation() }
        XCTAssertNotNil(recognized(page))
    }

    func testAClosedPageGetsNoAnswer() throws {
        for lifts in [false, true] {
            helpers.subject = CGRect(x: 0, y: 0, width: 1, height: 1)
            helpers.found = [.sample(.text, "hello")]
            var page: GalleryRecognition? = lifts ? try recognizedPage(helpers.found) : try self.page()
            let view = try XCTUnwrap(page?.view), asked = helpers.asked, answered = helpers.answered
            weak var closed = page
            helpers.hold()
            if lifts { page?.copySubject(at: nil) } else { try show() }
            wait("asked") { self.helpers.asked == asked + 1 }
            page = nil
            XCTAssertNil(closed)
            helpers.release()
            wait("answered") { self.helpers.answered == answered + 1 }
            settle()
            XCTAssertNil(view.pageRect(id: lifts ? "subjectDim" : "block-0"))
            XCTAssertEqual(toasts, [])
            XCTAssertTrue(pasteboard.pictures.isEmpty)
        }
    }
}

private extension DocumentRecognition {
    static func sample(_ kind: Kind, _ text: String, at x: CGFloat = 0.25) -> DocumentRecognition {
        DocumentRecognition(kind: kind, text: text, topLeft: CGPoint(x: x, y: 0.75), topRight: CGPoint(x: x + 0.25, y: 0.75), bottomLeft: CGPoint(x: x, y: 0.5),
                            bottomRight: CGPoint(x: x + 0.25, y: 0.5), boundingBox: CGRect(x: x, y: 0.5, width: 0.25, height: 0.25))
    }
}

private final class Helpers {
    struct Lift { let width: Int, point: CGPoint? }
    private struct State { var found: [DocumentRecognition] = [], subject: CGRect?, recognized = 0, lifted: [Lift] = [], answered = 0, gate: DispatchSemaphore? }
    private let state = Atomic(value: State())
    let backend = HeadlessIsolatedHelpers()

    var found: [DocumentRecognition] { get { state.with { $0.found } } set { change { $0.found = newValue } } }
    var subject: CGRect? { get { state.with { $0.subject } } set { change { $0.subject = newValue } } }
    var recognized: Int { state.with { $0.recognized } }
    var lifted: [Lift] { state.with { $0.lifted } }
    var asked: Int { state.with { $0.recognized + $0.lifted.count } }
    var answered: Int { state.with { $0.answered } }

    private func change(_ body: (inout State) -> Void) { _ = state.modify { var next = $0; body(&next); return next } }
    func hold() { change { $0.gate = DispatchSemaphore(value: 0) } }
    func release() { state.with { $0.gate }?.signal(); change { $0.gate = nil } }

    init() {
        backend.handle(IsolatedHelper.documentRecognition.name) { [unowned self] request, answer in
            guard let sent = DocumentRequest(request.message, as: request.operation) else { return answer(.reply(Data())) }
            let reply: HeadlessIsolatedHelpers.Answer
            switch sent.kind {
            case .recognize:
                change { $0.recognized += 1 }
                reply = .reply((try? JSONEncoder().encode(found)) ?? Data())
            case let .liftSubject(point):
                change { $0.lifted.append(Lift(width: sent.surface?.width ?? 0, point: point)) }
                reply = subject.flatMap(Self.cut).map { .message($0) } ?? .reply(Data())
            default:
                return answer(.reply(Data()))
            }
            let gate = state.with { $0.gate }
            DispatchQueue.global().async { [self] in
                gate?.wait()
                answer(reply)
                change { $0.answered += 1 }
            }
        }
    }

    private static func cut(_ rect: CGRect) -> IsolatedMessage? {
        #if os(macOS)
        let surface = DocumentLimits.makeSurface(width: 8, height: 4)
        #else
        let surface = DocumentSurface(width: 8, height: 4, bytesPerRow: 32, pixelFormat: DocumentSurface.rgbaFormat, pixels: Data(count: 128))
        #endif
        guard let surface, let metadata = try? JSONEncoder().encode(DocumentSubject(width: 8, height: 4, rect: rect)) else { return nil }
        return DocumentReply.picture(metadata, surface: surface)
    }
}
