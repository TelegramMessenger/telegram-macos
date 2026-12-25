import ColorPalette
import Colors
import DocumentXPC
import Foundation
import FoundationUtils
import GalleryRecognition
import InputDataUI
import LoomCore
import LoomUI
import OnDeviceSpeech
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import ThemeSettings
import XCTest
#if os(macOS)
import AppKit
import MacPixels
#else
import LoomSignalBridge
#endif

@available(macOS 14.0, *)
final class GalleryRecognitionTests: XCTestCase {
    private let photo = Promise<GalleryRecognition.Photo>((nil, nil))
    private let magnify = ValuePromise<CGFloat>(1), isVisible = ValuePromise(true), loaded = Promise<Void>()
    private let helpers = Helpers(), pasteboard = Pasteboard(), mouse = Mouse()
    private var toasts: [String] = [], links: [String] = [], menu: LoomMenuHost?
    private var asked: [(text: String, language: String, entities: [MessageTextEntity])] = [], checked: [String] = []
    private var translation: Signal<GalleryRecognition.Translation?, TranslationError> = .single(nil)
    private var restore: [() -> Void] = [], postbox: Postbox?
    #if os(macOS)
    private let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 400), styleMask: .borderless, backing: .buffered, defer: true)
    #else
    private let window = PortableWindow(size: CGSize(width: 400, height: 400))
    #endif

    private static let installsTheme: Void = {
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(size: CGSize(width: 16, height: 16)) }, icons: { generateIcons(from: $0, bubbled: $1) }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper()), animated: false)
    }()

    override func setUp() {
        super.setUp()
        Self.installsTheme
        let platform = Platform.current, toast = LoomToast.presentProvider, presenter = LoomAppMenuHooks.customPresenter
        restore = [{ Platform.install(platform) }, { LoomToast.presentProvider = toast }, { LoomAppMenuHooks.customPresenter = presenter }]
        Platform.install(Platform.headless(isolatedHelpers: helpers.backend, pasteboard: pasteboard, input: DesktopInput(host: mouse)))
        LoomToast.presentProvider = { [unowned self] request, _ in toasts.append(request.text); return nil }
        LoomAppMenuHooks.customPresenter = { [unowned self] menu, _ in self.menu = menu; return true }
    }

    override func tearDown() {
        restore.forEach { $0() }
        super.tearDown()
    }

    private func page(allowsTranslation: Bool = true) throws -> GalleryRecognition {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let page = try XCTUnwrap(GalleryRecognition(environment: environment, postbox: postbox, photo: photo.get(), magnify: magnify.get(), isVisible: isVisible.get(), loaded: loaded.get(),
                                                    allowsTranslation: { [unowned self] in checked.append($0); return allowsTranslation },
                                                    translate: { [unowned self] in asked.append(($0, $1, $2)); return translation |> delay(0.05, queue: .mainQueue()) }))
        page.openLink = { [unowned self] in links.append($0) }
        page.view.frame = CGRect(x: 0, y: 0, width: 400, height: 400)
        window.contentHost?.attachSlot(page.view, below: nil)
        return page
    }

    private func show(id: MediaId? = nil, isLoaded: Bool = true) throws {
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
        guard case let .record(value) = page.view.runtime.value(of: "recognition"), value["blocks"] != nil else { return nil }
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

    private func read<T>(_ signal: Signal<T, NoError>) throws -> T {
        var value: T?
        let request = (signal |> take(1) |> deliverOnMainQueue).start(next: { value = $0 })
        defer { request.dispose() }
        wait("a value") { value != nil }
        return try XCTUnwrap(value)
    }

    func testAnAnswerIsStoredForThePhotoAndNotForARotatedOne() throws {
        initializeAccountManagement()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gallery-recognition-" + UUID().uuidString)
        defer { Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: folder) } }
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(repeating: 7, count: 32))), salt: try XCTUnwrap(.init(data: Data(repeating: 9, count: 16))))
        let opened = try read(openPostbox(basePath: folder.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0,
                                          isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { opened -> Signal<Postbox, NoError> in if case let .postbox(postbox) = opened { return .single(postbox) } else { return .complete() } })
        defer { for storage in [opened.mediaBox.storageBox, opened.mediaBox.cacheStorageBox] { _ = try? read(storage.totalSize()) } }
        postbox = opened
        defer { postbox = nil }
        helpers.found = [.sample(.text, "hello")]
        let id = MediaId(namespace: Namespaces.Media.CloudImage, id: 1)
        for (shown, asked) in [(id, 1), (id, 1), (nil, 2), (nil, 3)] as [(MediaId?, Int)] {
            try show(id: shown)
            let page = try page()
            wait("recognized") { self.recognized(page) != nil }
            XCTAssertEqual(helpers.recognized, asked)
        }
    }

    func testPressingACodeOpensItsLinkAndCopiesAnythingElse() throws {
        let page = try recognizedPage([.sample(.qr, "tg://resolve?domain=durov"), .sample(.qr, "WIFI:S:Home")])
        page.view.onEmit?("openBarcode", [.int(0)])
        XCTAssertEqual(links, ["tg://resolve?domain=durov"])
        XCTAssertNil(pasteboard.string(forType: .string))
        XCTAssertEqual(toasts, [])
        page.view.onEmit?("openBarcode", [.int(1)])
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(pasteboard.string(forType: .string), "WIFI:S:Home")
        XCTAssertEqual(toasts.count, 1)
        page.view.onEmit?("openBarcode", [.int(2)])
        XCTAssertEqual([links.count, toasts.count], [1, 1])
    }

    func testTheMenuOfACodeOpensAndCopies() throws {
        let page = try recognizedPage([.sample(.qr, "tg://resolve?domain=durov"), .sample(.qr, "WIFI:S:Home")])
        page.view.onEmit?("barcodeMenu", [.int(0)])
        XCTAssertNil(menu)
        mouse.currentEvent = DesktopInputEvent(typeMask: PlatformEventKind.rightMouseDown.mask, kind: .rightMouseDown, hostWindow: window, location: .zero)
        page.view.onEmit?("barcodeMenu", [.int(0)])
        XCTAssertEqual(menu?.items.count, 2)
        menu?.items.first?.handler?()
        XCTAssertEqual(links, ["tg://resolve?domain=durov"])
        menu?.items.last?.handler?()
        XCTAssertEqual(pasteboard.string(forType: .string), "tg://resolve?domain=durov")
        page.view.onEmit?("barcodeMenu", [.int(1)])
        XCTAssertEqual(menu?.items.count, 1)
        menu?.items.first?.handler?()
        XCTAssertEqual(pasteboard.string(forType: .string), "WIFI:S:Home")
        XCTAssertEqual([links.count, toasts.count], [1, 2])
    }

    func testSelectedTextIsCopied() throws {
        let page = try recognizedPage([.sample(.text, "hello")])
        XCTAssertFalse(page.copySelectedText())
        page.view.onEmit?("selection", [.string("hello")])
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
        XCTAssertNil(pasteboard.image)
        XCTAssertEqual(page.view.runtime.value(of: "subject"), .null)
        XCTAssertEqual(toasts.count, 1)
    }

    func testACutObjectIsShownAndThenCopied() throws {
        helpers.subject = CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25)
        let page = try recognizedPage([])
        page.copySubject(at: page.view.convert(CGPoint(x: 100, y: 100), to: nil))
        wait("shown") { page.view.runtime.value(of: "subject") != .null }
        guard case let .record(subject) = page.view.runtime.value(of: "subject") else { return XCTFail() }
        XCTAssertEqual(subject["rect"], .list([.double(0.25), .double(0.5), .double(0.5), .double(0.25)]))
        XCTAssertEqual(helpers.lifted.map(\.point), [CGPoint(x: 0.25, y: 0.75)])
        XCTAssertNil(pasteboard.image)
        page.view.onEmit?("subjectShown", [])
        XCTAssertEqual(pasteboard.image?.width, 8)
        XCTAssertEqual(toasts.count, 1)
    }

    func testACutObjectBecomesAStickerFile() throws {
        helpers.subject = CGRect(x: 0, y: 0, width: 1, height: 1)
        let page = try recognizedPage([])
        var path: String?
        page.sendSubjectAsSticker(at: nil) { path = $0 }
        wait("shown") { page.view.runtime.value(of: "subject") != .null }
        page.view.onEmit?("subjectShown", [])
        wait("sent") { path != nil }
        let file = URL(fileURLWithPath: try XCTUnwrap(path))
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try Data(contentsOf: file).dropFirst(8).prefix(4), Data("WEBP".utf8))
        XCTAssertNil(pasteboard.image)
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
            guard case let .record(value) = page.view.runtime.value(of: "translation") else { return nil }
            return value["texts"]
        }
        wait("translated") { texts() != nil }
        XCTAssertEqual(texts(), .list([.string("hallo"), .string("welt")]))
        page.toggleTranslate()
        XCTAssertFalse(page.hasTranslation())
        XCTAssertEqual(page.view.runtime.value(of: "translation"), .null)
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
            var page: GalleryRecognition? = lifts ? try recognizedPage([]) : try self.page()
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
            XCTAssertEqual(view.runtime.value(of: lifts ? "subject" : "recognition"), .null)
            XCTAssertEqual(toasts, [])
            XCTAssertNil(pasteboard.image)
        }
    }
}

private extension DocumentRecognition {
    static func sample(_ kind: Kind, _ text: String) -> DocumentRecognition {
        DocumentRecognition(kind: kind, text: text, topLeft: CGPoint(x: 0.25, y: 0.75), topRight: CGPoint(x: 0.5, y: 0.75), bottomLeft: CGPoint(x: 0.25, y: 0.5),
                            bottomRight: CGPoint(x: 0.5, y: 0.5), boundingBox: CGRect(x: 0.25, y: 0.5, width: 0.25, height: 0.25))
    }
}

private final class Mouse: DesktopInputHost {
    var currentEvent: DesktopInputEvent?
    let mouseLocation = CGPoint.zero, pressedMouseButtons = 0, keyboardLanguages: [String] = [], keyboardLanguage: String? = nil, idleTime: TimeInterval = 0
    let keyboardSelectionDidChange = Notification.Name("test.keyboard")
    func postEvent(_ event: DesktopInputEvent, atStart: Bool) {}
}

private final class Pasteboard: PlatformPasteboard {
    private let board = MemoryPasteboard()
    var image: PlatformImage?
    var filePaths: [String]? { board.filePaths }
    var pasteboardItems: [PlatformPasteboardItem] { board.pasteboardItems }
    var canReadImage: Bool { image != nil }
    var changeCount: Int { board.changeCount }
    var types: [PlatformPasteboardType] { board.types }
    var hasString: Bool { board.hasString }
    func string(forType type: PlatformPasteboardType) -> String? { board.string(forType: type) }
    func data(forType type: PlatformPasteboardType) -> Data? { board.data(forType: type) }
    func availableType(from types: [PlatformPasteboardType]) -> PlatformPasteboardType? { board.availableType(from: types) }
    func clearContents() -> Int { board.clearContents() }
    func declareTypes(_ types: [PlatformPasteboardType]) -> Int { board.declareTypes(types) }
    func addTypes(_ types: [PlatformPasteboardType]) -> Int { board.addTypes(types) }
    func setString(_ string: String, forType type: PlatformPasteboardType) -> Bool { board.setString(string, forType: type) }
    func setData(_ data: Data?, forType type: PlatformPasteboardType) -> Bool { board.setData(data, forType: type) }
    func writeFileURLs(_ urls: [URL]) -> Bool { board.writeFileURLs(urls) }
    func write(fileURLs: [URL], images: [PlatformImage]) -> Bool { board.write(fileURLs: fileURLs, images: images) }
    func copyImage(_ image: PlatformImage) -> Bool { self.image = image; return true }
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
