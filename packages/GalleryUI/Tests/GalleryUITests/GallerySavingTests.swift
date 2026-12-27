import AccountTestSupport
import InputDataUI
import LoomUI
import PlatformServices
import PlatformTestSupport
import Postbox
import SwiftSignalKit
import TelegramCore
import UITestSupport
import XCTest
@testable import GalleryUI

final class GallerySavingTests: XCTestCase {
    private final class Chat: TestAccountContext, LoomUIContextProviding {
        let chats = try! PrivateChats(), loomUI = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        override var account: Account { chats.engine.account }
        override var engine: TelegramEngine { chats.engine }
    }

    private let picture = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR4nGM4oaGBFTEMLQkAgl1GAWqNFmsAAAAASUVORK5CYII=")!
    private let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), panels = StandInPanels(), pasteboard = MemoryPasteboard()
    private var notices: [String] = [], downloads: [Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>] = []
    private var saved: Data? { try? Data(contentsOf: place) }
    private var copy: URL? { pasteboard.filePaths?.first.map(URL.init(fileURLWithPath:)) }

    private func open(_ name: String, isLoaded: Bool) throws -> GalleryViewer {
        let platform = Platform.current, toast = LoomToast.presentProvider, window = Hosts.current.popupWindow(CGRect(x: 0, y: 0, width: 900, height: 600))
        Platform.install(Platform.headless(pasteboard: pasteboard, filePanels: panels))
        TestTheme.install()
        GalleryHooks.install()
        InputDataUIHooks.install(mainWindow: { window })
        LoomToast.presentProvider = { [unowned self] request, _ in
            notices.append(request.text)
            return nil
        }
        let context = Chat(window: window)
        panels.answer = place
        addTeardownBlock { [place] in
            closeGalleryViewer(false)
            LoomToast.presentProvider = toast
            Platform.install(platform)
            context.chats.close()
            try? FileManager.default.removeItem(at: place)
        }
        let box = context.account.postbox.mediaBox, resource = LocalFileMediaResource(fileId: 2, size: Int64(picture.count))
        if isLoaded { box.storeResourceData(resource.id, data: picture, synchronous: true) }
        box.fetchResource = { [unowned self] _, _, _ in
            Signal { subscriber in
                DispatchQueue.main.async { self.downloads.append(subscriber) }
                return EmptyDisposable
            }
        }
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 2), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/png", size: resource.size, attributes: [.FileName(fileName: name), .ImageSize(size: PixelDimensions(width: 8, height: 8))], alternativeRepresentations: [])
        openGallery(context: context, .media([file], parent: context.chats.open.withUpdatedMedia([file])), from: nil, nil)
        XCTAssertTrue(waits { viewer?.pager.selectedItem != nil })
        return try XCTUnwrap(viewer)
    }

    private func waits(_ seconds: TimeInterval = 5, until isDone: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        while !isDone(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        return isDone()
    }

    func testAPictureIsSavedAndCopiedUnderItsOwnNameAndTheCopyIsAnnounced() throws {
        let viewer = try open("plan.png", isLoaded: true)
        viewer.copy()
        viewer.saveAs()
        XCTAssertTrue(waits { saved != nil && copy != nil && !notices.isEmpty })
        XCTAssertEqual(panels.saved, ["plan.png"])
        XCTAssertEqual(copy?.lastPathComponent, "plan.png")
        XCTAssertEqual(notices, ["Context.Alert.Copied"])
    }

    func testAPictureThatIsNotLoadedIsDownloadedAndThenSavedOrCopied() throws {
        for isCopied in [false, true] {
            (notices, downloads) = ([], [])
            let viewer = try open("plan.png", isLoaded: false)
            isCopied ? viewer.copy() : viewer.saveAs()
            XCTAssertTrue(waits { notices == ["AppUpdate.Downloading"] && !downloads.isEmpty }, "\(notices)")
            downloads.forEach { $0.putNext(.dataPart(resourceOffset: 0, data: picture, range: 0 ..< Int64(picture.count), complete: true)) }
            XCTAssertTrue(waits { (isCopied ? copy.flatMap { try? Data(contentsOf: $0) } : saved) == picture })
            closeGalleryViewer(false)
        }
    }
}
