import AppKit
import CoreServices
import ImageIO
import IOSurface
import XCTest
import SwiftSignalKit
@testable import ImageDecodeXPC
import ImageDecodeServer

private var clipboardClient: ImageDecodeClient!
private let resourcesQueue = Queue(name: "ClipboardImportFailureTests")
private func compressImageToJPEG(_ image: CGImage, quality: CGFloat) -> Data? {
    NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: quality])
}

__LOCAL_IMPORT__

__POISON_SERVICE__

private final class TestClipboardPasteboard: ImageImportPasteboard {
    typealias PasteboardType = NSPasteboard.PasteboardType
    struct Item {
        let types: [PasteboardType]
        func string(forType: PasteboardType) -> String? { nil }
    }
    let type: PasteboardType
    let data: Data
    var pasteboardItems: [Item]? { [Item(types: [type])] }
    init(data: Data, type: PasteboardType) { self.data = data; self.type = type }
    func availableType(from types: [PasteboardType]) -> PasteboardType? { types.contains(type) ? type : nil }
    func data(forType: PasteboardType) -> Data? { forType == type ? data : nil }
    func string(forType: PasteboardType) -> String? { nil }
    func propertyList(forType: PasteboardType) -> Any? { nil }
}

private final class Window {}
private let mainWindow = Window()
private struct Peer {}
private struct PeerId { let namespace = 0 }
private enum Namespaces { enum Peer { static let SecretChat = 1 } }
private enum Permission { case banSendMedia }
private enum Entry { case clipboard }
private enum Mode { case media }
private enum Blocker: Equatable { case sizeLimit, fileUnavailable, permission, preparation }
private final class PresentationLease { func end() {} }
private final class Context {
    func beginPresentation() -> PresentationLease { PresentationLease() }
    func preservingPresentation<T>(_ value: T) -> T { value }
}
private final class Journey {
    var blockers: [Blocker] = []
    var failure: Blocker?
    var prepared = false
    func blocked(_ reason: Blocker) { blockers.append(reason) }
    func fail(_ reason: Blocker) { failure = reason }
    func preparing() { prepared = true }
}
private struct MediaSenderContainer { let path: String; let isFile: Bool }
private typealias Media = Int
private enum Sender {
    static func generateMedia(for container: MediaSenderContainer, account: Int, isSecretRelated: Bool) -> Signal<(Int, String), NoError> { .single((1, "")) }
}
private struct EditState { var canEditMedia = true }
private struct InterfaceState { var editState: EditState? }
private struct Presentation {
    var interfaceState = InterfaceState()
    var peer: Peer? = Peer()
}
private struct InteractionContext: AccountContextProtocol { let account = 0 }
private final class ChatInteraction {
    let context = Context()
    var presentation = Presentation()
    let interactionContext = InteractionContext()
    let peerId = PeerId()
    var admitted = true
    var created: [Journey] = []
    var preview: [URL]?
    var previewJourney: Journey?
    var replacements = 0
    var replacementRejections: [Blocker] = []
    func captureAnalyticsContext() -> Context { context }
    func makeMediaAnalyticsJourney(context: Context, entry: Entry, mode: Mode) -> Journey? {
        guard admitted, presentation.interfaceState.editState == nil else { return nil }
        let task = Journey()
        created.append(task)
        return task
    }
    func rejectMediaReplacement(entry: Entry, mode: Mode, context: Context, reason: Blocker) { replacementRejections.append(reason) }
    func beginMediaReplacement(entry: Entry, mode: Mode, context: Context) -> Int { 0 }
    func failMediaReplacement(_ request: Int, reason: Blocker) { replacementRejections.append(reason) }
    func applyMediaReplacement(_ media: Int, request: Int) { replacements += 1 }
    func showPreviewSender(_ files: [URL], _ media: Bool, _ caption: String?, analyticsContext: Context, journey: Journey?) {
        preview = files
        previewJourney = journey
    }
}
private var fileSizes: [String: Int64] = [:]
private var permissionDenied = false
private var limitAlerts = 0
private var permissionAlerts = 0
private func fileSize(_ path: String) -> Int64? { fileSizes[path] ?? (try? Data(contentsOf: URL(fileURLWithPath: path))).map { Int64($0.count) } }
private func fileSizeLimitExceed(context: any AccountContextProtocol, fileSize: Int64) -> Bool { fileSize <= 100 }
private func permissionText(from: Peer, for: Permission) -> String? { permissionDenied ? "denied" : nil }
private func showFileLimit(context: InteractionContext, fileSize: Int64?) { limitAlerts += 1 }
private var importAlerts: [Window] = []
private var onImportAlert: (() -> Void)?
private func alert(for window: Window, info: String) {
    XCTAssertTrue(Thread.isMainThread)
    if info == strings().unknownError { importAlerts.append(window); onImportAlert?() }
    else { permissionAlerts += 1 }
}
private func strings() -> (unknownError: String, unused: String) { ("import failed", "") }
private func bestWindow(_ context: any AccountContextProtocol, _ controller: Any?) -> Window { mainWindow }

private final class InputPasteboardParser {
__PROCESS__
}

final class ClipboardImportFailureTests: XCTestCase {
    override func setUp() {
        importAlerts = []
        onImportAlert = nil
        permissionDenied = false
    }

    override func tearDown() {
        clipboardClient = nil
        onImportAlert = nil
    }

    private func pasteboard(_ data: Data, type: NSPasteboard.PasteboardType = .tiff) -> TestClipboardPasteboard {
        TestClipboardPasteboard(data: data, type: type)
    }

    func testPoisonedClipboardImportShowsNormalErrorThroughEachCaller() throws {
        let service = LifecycleService(.poisonFrame(0))
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { service.close(); listener.invalidate() }
        let client = ImageDecodeClient { NSXPCConnection(listenerEndpoint: listener.endpoint) }
        clipboardClient = client
        client.makeBoard = { nil }
        let markerLock = NSLock()
        var culprit: Int32?
        service.attributeSlot = { slot in markerLock.lock(); culprit = slot; markerLock.unlock() }
        client.readBoard = { _, slot in markerLock.lock(); defer { markerLock.unlock() }; return culprit == slot ? 2 : 0 }
        let data = Data("II*\u{0}poison".utf8)
        let board = pasteboard(data)
        for mode in 0 ..< 3 {
            let failed = expectation(description: "visible import error \(mode)")
            onImportAlert = { failed.fulfill() }
            let chat = ChatInteraction()
            let window = Window()
            var disposable: Disposable?
            if mode == 2 {
                let completed = expectation(description: "avatar completion")
                disposable = InputPasteboardParser.getPasteboardUrls(board, context: InteractionContext()).start(next: {
                    XCTAssertTrue($0.isEmpty)
                }, completed: { completed.fulfill() })
                wait(for: [completed, failed], timeout: 3)
            } else {
                if mode == 1 { chat.presentation.interfaceState.editState = EditState() }
                XCTAssertFalse(InputPasteboardParser.proccess(pasteboard: board, chatInteraction: chat, window: window))
                wait(for: [failed], timeout: 3)
                XCTAssertTrue(importAlerts.last === window)
            }
            XCTAssertNil(chat.preview)
            XCTAssertEqual(chat.replacements, 0)
            XCTAssertTrue(client.isPayloadPoisoned(data))
            disposable?.dispose()
        }
        XCTAssertEqual(importAlerts.count, 3)
        XCTAssertEqual(service.callCount, 1)
    }

    func testSuccessfulClipboardAndOrdinaryFallbackStillPublishWithoutError() throws {
        let service = ImageDecodeService()
        service.requiresSandbox = false
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { service.invalidateAll(); listener.invalidate() }
        clipboardClient = ImageDecodeClient { NSXPCConnection(listenerEndpoint: listener.endpoint) }
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 8, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let encoded = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(encoded, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        for (data, type) in [(encoded as Data, NSPasteboard.PasteboardType.png), (Data("II*\u{0}broken".utf8), .tiff)] {
            let board = pasteboard(data, type: type)
            let done = expectation(description: "successful paste")
            let disposable = InputPasteboardParser.getPasteboardUrls(board, context: InteractionContext()).start(next: { urls in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(urls.count, 1)
                for url in urls {
                    XCTAssertEqual(try? Data(contentsOf: url), data)
                    try? FileManager.default.removeItem(at: url)
                }
            }, completed: { done.fulfill() })
            wait(for: [done], timeout: 5)
            disposable.dispose()
        }
        XCTAssertTrue(importAlerts.isEmpty)
    }
}
