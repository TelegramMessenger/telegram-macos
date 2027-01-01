import AccountTestSupport
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import UITestSupport
import XCTest
@testable import GalleryUI

final class GalleryAdReportTests: XCTestCase {
    final class Context: TestAccountContext {
        var server = OfflineServer()
        lazy var offline = try! OfflineAccount.open(at: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path, server: server).account
        override var account: Account { offline }
        override var engine: TelegramEngine { TelegramEngine(account: offline) }
    }

    private final class Viewer: HeadlessWindow {
        let playback = GalleryVideoPlayback(context: Context())
    }

    private let ad = EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: OfflineAccount.ownId, namespace: Namespaces.Message.Local, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Ad", attributes: [AdMessageAttribute(opaqueId: Data([5]), messageType: .sponsored, url: "", buttonText: "", sponsorInfo: nil, additionalInfo: nil, canReport: true, hasContentMedia: false, minDisplayDuration: nil, maxDisplayDuration: nil)], media: [], peers: .init(), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])

    func testTheAdGoesOnlyWithAnAcceptedReportAndEndsAWaitingOne() throws {
        let playback = GalleryVideoPlayback(context: Context()), page = try Self.page(), film = HeadlessWindow()
        var window: HeadlessWindow? = HeadlessWindow()
        playback.windowProvider = { window }
        playback.attach(page.platformView)
        var accepted: [() -> Void] = [], finished: [() -> Void] = [], ended = 0, removed: [EngineRawMessage] = []
        AppActions.register(.featureReportAd) { _, report in
            for shown in [film, nil] {
                window = shown
                XCTAssertTrue(report.0() === shown)
            }
            XCTAssertEqual(report.1, Data([5]))
            accepted.append(report.2)
            return Signal { subscriber in
                finished.append(subscriber.putCompletion)
                return ActionDisposable { ended += 1 }
            }
        }
        defer { AppActions.unregister(.featureReportAd) }
        playback.setAd(message: ad, arguments: SVideoAdsArguments(removeAd: { removed.append($0) }, markAsSeen: { _ in }, invoke: { _ in }))
        playback.perform(["reportAd"])
        XCTAssertEqual(page.slotValue("reportingAd"), true)
        finished[0]()
        XCTAssertEqual(page.slotValue("reportingAd"), false)
        XCTAssertTrue(removed.isEmpty)
        accepted[0]()
        XCTAssertEqual(removed, [ad])
        playback.perform(["reportAd"])
        XCTAssertEqual(ended, 1)
        playback.setAd(message: nil, arguments: nil)
        XCTAssertEqual(ended, 2)
        XCTAssertEqual(page.slotValue("reportingAd"), false)
    }

    func testAClosedViewerEndsAWaitingReport() throws {
        var viewer: Viewer? = Viewer(), ended = false
        weak var closed = viewer
        let page = try Self.page()
        viewer?.playback.windowProvider = { [weak viewer] in viewer }
        viewer?.playback.attach(page.platformView)
        AppActions.register(.featureReportAd) { _, report in
            Signal { _ in ActionDisposable { withExtendedLifetime(report) { ended = true } } }
        }
        defer { AppActions.unregister(.featureReportAd) }
        viewer?.playback.setAd(message: ad, arguments: nil)
        viewer?.playback.perform(["reportAd"])
        XCTAssertFalse(ended)
        viewer = nil
        XCTAssertNil(closed)
        XCTAssertTrue(ended)
    }

    func testAGIFPageLetsGoOfItsViewWithItsItem() {
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: 2), partialReference: nil, resource: LocalFileMediaResource(fileId: 2, size: 128), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 128, attributes: [.Animated], alternativeRepresentations: [])
        weak var view: AnyObject?
        autoreleasepool {
            let item = MGalleryGIFItem(Context(), .media(file, 0, ad), CGSize(width: 600, height: 400))
            for page in [item.singleView(), item.singleView()] { item.view.set(.single(page)); view = page }
        }
        XCTAssertNil(view)
    }

    static func page(_ state: [String: Value] = [:], size: CGSize = CGSize(width: 640, height: 360), publish: @escaping (Value) -> Void = { _ in }) throws -> LoomScreenController {
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = LoomTelegramLibraries.registry()
        context.libraries.implementAction("ui.publish") { arguments, _ in publish(arguments[0]) }
        let page = try LoomScreenController(.bundled(id: "gallery.video", bundle: .module), environment: LoomUIEnvironment { context }, state: state)
        page.loadViewIfNeeded(CGRect(origin: .zero, size: size))
        return page
    }
}
