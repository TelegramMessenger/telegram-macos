import Foundation
import XCTest

import SwiftSignalKit

final class NSPasteboard {
    struct PasteboardType: Hashable {
        let rawValue: String
        static let png = PasteboardType(rawValue: "public.png")
        static let pdf = PasteboardType(rawValue: "com.adobe.pdf")
    }
    struct Item {
        let path: String?
        var types: [PasteboardType] = []
        func string(forType: PasteboardType) -> String? { path }
    }
    var pasteboardItems: [Item]?
    var image: NSImage?
    var encoded = Data([1, 2, 3])
    var nativeReads = 0
    init(paths: [String] = [], image: NSImage? = nil) {
        pasteboardItems = paths.isEmpty ? [Item(path: nil)] : paths.map { Item(path: URL(fileURLWithPath: $0).absoluteString) }
        self.image = image
    }
    func readObjects(forClasses: [AnyClass], options: Any?) -> [Any]? { nativeReads += 1; return image.map { [$0] } }
}
final class NSImage { var representations: [Any] = [] }
final class NSPDFImageRep { let pdfRepresentation = Data() }
final class Window {}
let mainWindow = Window()
struct Peer {}
struct PeerId { let namespace = 0 }
enum Namespaces { enum Peer { static let SecretChat = 1 } }
enum Permission { case banSendMedia }
enum Entry { case clipboard }
enum Mode { case media }
enum Blocker: Equatable { case sizeLimit, fileUnavailable, permission, preparation }
final class PresentationLease { func end() {} }
final class Context {
    func beginPresentation() -> PresentationLease { PresentationLease() }
    func preservingPresentation<T>(_ value: T) -> T { value }
}
final class Journey {
    var blockers: [Blocker] = []
    var failure: Blocker?
    var prepared = false
    func blocked(_ reason: Blocker) { blockers.append(reason) }
    func fail(_ reason: Blocker) { failure = reason }
    func preparing() { prepared = true }
}
struct MediaSenderContainer { let path: String; let isFile: Bool }
typealias Media = Int
enum Sender {
    static func generateMedia(for container: MediaSenderContainer, account: Int, isSecretRelated: Bool) -> Signal<(Int, String), NoError> { .single((1, "")) }
}
struct EditState { var canEditMedia = true }
struct InterfaceState { var editState: EditState? }
struct Presentation {
    var interfaceState = InterfaceState()
    var peer: Peer? = Peer()
}
protocol AccountContextProtocol {}
struct InteractionContext: AccountContextProtocol { let account = 0 }
final class ChatInteraction {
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
var fileSizes: [String: Int64] = [:]
var permissionDenied = false
var limitAlerts = 0
var permissionAlerts = 0
var importAlerts = 0
func fileSize(_ path: String) -> Int64? { fileSizes[path] ?? (try? Data(contentsOf: URL(fileURLWithPath: path))).map { Int64($0.count) } }
func fileSizeLimitExceed(context: any AccountContextProtocol, fileSize: Int64) -> Bool { fileSize <= 100 }
func permissionText(from: Peer, for: Permission) -> String? { permissionDenied ? "denied" : nil }
func showFileLimit(context: InteractionContext, fileSize: Int64?) { limitAlerts += 1 }
func alert(for: Window, info: String) {
    if info == strings().unknownError { importAlerts += 1 } else { permissionAlerts += 1 }
}
func strings() -> (unknownError: String, unused: String) { ("import failed", "") }
func bestWindow(_ context: any AccountContextProtocol, _ controller: Any?) -> Window { mainWindow }
func putToTemp(image: NSImage, compress: Bool = true) -> Signal<String, NoError> { .single("/prepared-image") }
var isolatedImports: [Data] = []
var outputTypes: [String?] = []
var delayImageImport = false
var pendingImageImport: (() -> Void)?
func isolatedImagePasteboardHasImage(_ pasteboard: NSPasteboard) -> Bool { pasteboard.image != nil }
func isolatedImagePasteboardData(_ pasteboard: NSPasteboard) -> (type: NSPasteboard.PasteboardType, data: Data)? {
    pasteboard.image.map { (type: $0.representations.first is NSPDFImageRep ? .pdf : .png, data: pasteboard.encoded) }
}
func putToTemp(imageData: Data, compress: Bool = true, typeIdentifier: String? = nil) -> Signal<String, NoError> {
    Signal { subscriber in
        isolatedImports.append(imageData)
        outputTypes.append(typeIdentifier)
        let finish = {
            if !imageData.isEmpty { subscriber.putNext("/prepared-image") }
            subscriber.putCompletion()
        }
        if delayImageImport { pendingImageImport = finish } else { finish() }
        return EmptyDisposable
    }
}
final class InputPasteboardParser {
__PROCESS__
}

final class PasteTests: XCTestCase {
    override func setUp() {
        fileSizes = ["/small": 10, "/large": 101, "/other": 20]
        permissionDenied = false
        limitAlerts = 0
        permissionAlerts = 0
        importAlerts = 0
        isolatedImports = []
        outputTypes = []
        delayImageImport = false
        pendingImageImport = nil
    }
    @discardableResult private func paste(_ board: NSPasteboard, into chat: ChatInteraction) -> Bool {
        InputPasteboardParser.proccess(pasteboard: board, chatInteraction: chat, window: mainWindow)
    }
    func testClipboardRasterFormatReachesPixelEncoder() {
        for avatar in [false, true] {
            outputTypes = []
            let board = NSPasteboard(image: NSImage())
            if avatar {
                InputPasteboardParser.getPasteboardUrls(board, context: InteractionContext()).start { _ in }
            } else {
                paste(board, into: ChatInteraction())
            }
            XCTAssertEqual(outputTypes.compactMap { $0 }, [NSPasteboard.PasteboardType.png.rawValue])
        }
    }
    func testChatPasteRoutesOpaqueBytesBeforePreview() {
        let board = NSPasteboard(image: NSImage())
        let chat = ChatInteraction()
        delayImageImport = true
        XCTAssertFalse(paste(board, into: chat))
        XCTAssertEqual(board.nativeReads, 0)
        XCTAssertEqual(isolatedImports, [board.encoded])
        XCTAssertNil(chat.preview)
        pendingImageImport?()
        XCTAssertEqual(chat.preview?.map(\.path), ["/prepared-image"])
    }
    func testAvatarPasteUrlsRouteSnapshotThroughService() {
        let board = NSPasteboard(image: NSImage())
        let snapshot = board.encoded
        let signal = InputPasteboardParser.getPasteboardUrls(board, context: InteractionContext())
        board.encoded = Data([9])
        var files: [URL] = []
        signal.start { files = $0 }
        XCTAssertEqual(board.nativeReads, 0)
        XCTAssertEqual(isolatedImports, [snapshot])
        XCTAssertEqual(files.map(\.path), ["/prepared-image"])
    }
    func testAvailabilityDoesNotInstantiatePasteboardImages() {
        let board = NSPasteboard(image: NSImage())
        XCTAssertFalse(InputPasteboardParser.canProccessPasteboard(board, context: InteractionContext()))
        XCTAssertEqual(board.nativeReads, 0)
        XCTAssertTrue(isolatedImports.isEmpty)
    }
    func testInvalidImageProducesNoPreview() {
        let board = NSPasteboard(image: NSImage())
        board.encoded = Data()
        let chat = ChatInteraction()
        XCTAssertFalse(paste(board, into: chat))
        XCTAssertEqual(board.nativeReads, 0)
        XCTAssertNil(chat.preview)
    }
    func testRejectedClipboardImportShowsAnErrorWithoutPublishingMedia() {
        for replacement in [false, true] {
            let board = NSPasteboard(image: NSImage())
            board.encoded = Data()
            let chat = ChatInteraction()
            if replacement { chat.presentation.interfaceState.editState = EditState() }
            delayImageImport = true
            XCTAssertFalse(paste(board, into: chat))
            let alertsBefore = importAlerts
            pendingImageImport?()
            XCTAssertEqual(importAlerts, alertsBefore + 1)
            XCTAssertNil(chat.preview)
            XCTAssertEqual(chat.replacements, 0)
            if replacement { XCTAssertEqual(chat.replacementRejections, [.preparation]) }
            else { XCTAssertEqual(chat.created.first?.failure, .preparation) }
        }
    }
    func testSuccessfulClipboardImportDoesNotShowAnErrorOnCompletion() {
        let chat = ChatInteraction()
        XCTAssertFalse(paste(NSPasteboard(image: NSImage()), into: chat))
        XCTAssertNotNil(chat.preview)
        XCTAssertEqual(importAlerts, 0)
    }
    func testCancelledAvatarImportDoesNotShowALateError() {
        let board = NSPasteboard(image: NSImage())
        board.encoded = Data()
        delayImageImport = true
        let disposable = InputPasteboardParser.getPasteboardUrls(board, context: InteractionContext()).start(next: { _ in
            XCTFail("cancelled import published")
        })
        disposable.dispose()
        pendingImageImport?()
        XCTAssertEqual(importAlerts, 0)
    }
    func testClipboardImageReplacementWaitsForIsolatedDecode() {
        let board = NSPasteboard(image: NSImage())
        let chat = ChatInteraction()
        chat.presentation.interfaceState.editState = EditState()
        delayImageImport = true
        XCTAssertFalse(paste(board, into: chat))
        XCTAssertEqual(chat.replacements, 0)
        XCTAssertEqual(board.nativeReads, 0)
        pendingImageImport?()
        XCTAssertEqual(chat.replacements, 1)
    }
    func testPDFChatPastePreservesOriginalFileBytes() throws {
        let image = NSImage()
        image.representations = [NSPDFImageRep()]
        let board = NSPasteboard(image: image)
        board.encoded = Data("%PDF opaque scan".utf8)
        let chat = ChatInteraction()
        XCTAssertFalse(paste(board, into: chat))
        let url = try XCTUnwrap(chat.preview?.first)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(url.pathExtension, "pdf")
        XCTAssertEqual(try Data(contentsOf: url), board.encoded)
        XCTAssertEqual(board.nativeReads, 0)
        XCTAssertTrue(isolatedImports.isEmpty)
    }
    func testAllOversizedFilesFailBeforePreview() {
        let chat = ChatInteraction()
        XCTAssertFalse(paste(NSPasteboard(paths: ["/large"]), into: chat))
        XCTAssertEqual(chat.created.count, 1)
        XCTAssertEqual(chat.created.first?.failure, .sizeLimit)
        XCTAssertEqual(chat.created.first?.blockers, [])
        XCTAssertNil(chat.preview)
        XCTAssertEqual(limitAlerts, 1)
    }
    func testUnavailableMetadataDoesNotClaimMissingFile() {
        let chat = ChatInteraction()
        paste(NSPasteboard(paths: ["/unreadable"]), into: chat)
        XCTAssertEqual(chat.created.first?.failure, .fileUnavailable)
        XCTAssertNil(chat.preview)
    }
    func testPartialSelectionPreservesSameJourneyAndAcceptedFiles() {
        let chat = ChatInteraction()
        paste(NSPasteboard(paths: ["/large", "/small", "/other"]), into: chat)
        XCTAssertEqual(chat.created.count, 1)
        XCTAssertTrue(chat.previewJourney === chat.created.first)
        XCTAssertEqual(chat.preview?.map(\.path), ["/small", "/other"])
        XCTAssertEqual(chat.previewJourney?.blockers, [.sizeLimit])
        XCTAssertNil(chat.previewJourney?.failure)
        XCTAssertEqual(limitAlerts, 0)
    }
    func testPartialUnavailableMetadataAndMixedGatePriority() {
        for rejected in [["/unreadable"], ["/unreadable", "/large"]] {
            let chat = ChatInteraction()
            paste(NSPasteboard(paths: rejected + ["/small"]), into: chat)
            XCTAssertEqual(chat.previewJourney?.blockers, rejected.count == 1 ? [.fileUnavailable] : [.sizeLimit])
        }
    }
    func testPermissionRejectsFilesAndImagesWithoutPreview() {
        permissionDenied = true
        for board in [NSPasteboard(paths: ["/small"]), NSPasteboard(image: NSImage())] {
            let chat = ChatInteraction()
            paste(board, into: chat)
            XCTAssertEqual(chat.created.first?.failure, .permission)
            XCTAssertNil(chat.preview)
        }
        XCTAssertEqual(permissionAlerts, 2)
    }
    func testPermissionAfterPartialFilteringRetainsEarlierBlocker() {
        permissionDenied = true
        let chat = ChatInteraction()
        paste(NSPasteboard(paths: ["/small", "/large"]), into: chat)
        XCTAssertEqual(chat.created.first?.blockers, [.sizeLimit])
        XCTAssertEqual(chat.created.first?.failure, .permission)
    }
    func testAcceptedImageKeepsJourneyAcrossPreparation() {
        let chat = ChatInteraction()
        paste(NSPasteboard(image: NSImage()), into: chat)
        XCTAssertEqual(chat.created.count, 1)
        XCTAssertTrue(chat.previewJourney === chat.created.first)
        XCTAssertEqual(chat.previewJourney?.prepared, true)
        XCTAssertEqual(chat.preview?.map(\.path), ["/prepared-image"])
    }
    func testTextEmptyAndIgnoredApplicationPasteCreateNoJourney() {
        let empty = NSPasteboard()
        empty.pasteboardItems = []
        let ignored = NSPasteboard(paths: ["/small"])
        ignored.pasteboardItems?[0].types = [.init(rawValue: "com.microsoft.appbundleid")]
        for board in [NSPasteboard(), empty, ignored] {
            let chat = ChatInteraction()
            XCTAssertTrue(paste(board, into: chat))
            XCTAssertTrue(chat.created.isEmpty)
            XCTAssertNil(chat.preview)
        }
    }
    func testEditingDoesNotBecomeCompositionJourney() {
        for path in ["/small", "/large"] {
            let chat = ChatInteraction()
            chat.presentation.interfaceState.editState = EditState()
            paste(NSPasteboard(paths: [path]), into: chat)
            XCTAssertTrue(chat.created.isEmpty)
            XCTAssertNil(chat.preview)
            XCTAssertEqual(chat.replacements, path == "/small" ? 1 : 0)
            XCTAssertEqual(chat.replacementRejections, path == "/large" ? [.sizeLimit] : [])
        }
    }
    func testIneligibleContextLeavesFunctionalPasteUnchanged() {
        let chat = ChatInteraction()
        chat.admitted = false
        paste(NSPasteboard(paths: ["/small", "/large"]), into: chat)
        XCTAssertTrue(chat.created.isEmpty)
        XCTAssertNil(chat.previewJourney)
        XCTAssertEqual(chat.preview?.map(\.path), ["/small"])
    }
}
