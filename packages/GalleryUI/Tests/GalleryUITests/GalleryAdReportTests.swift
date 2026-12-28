import AccountTestSupport
import FeatureNavigation
import InputDataUI
import LoomUI
import PlatformServices
import Postbox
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

    private let ad = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: OfflineAccount.ownId, namespace: Namespaces.Message.Local, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Ad", attributes: [AdMessageAttribute(opaqueId: Data([5]), messageType: .sponsored, url: "", buttonText: "", sponsorInfo: nil, additionalInfo: nil, canReport: true, hasContentMedia: false, minDisplayDuration: nil, maxDisplayDuration: nil)], media: [], peers: .init(), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])

    func testTheAdGoesOnlyWithAnAcceptedReportAndEndsAWaitingOne() throws {
        let playback = GalleryVideoPlayback(context: Context()), view = try page(), film = HeadlessWindow()
        var window: HeadlessWindow? = HeadlessWindow()
        playback.windowProvider = { window }
        playback.attach(view)
        var accepted: [() -> Void] = [], finished: [() -> Void] = [], ended = 0, removed: [Message] = []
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
        playback.setAd(message: ad, arguments: SVideoAdsArguments(removeAd: { message, _, _ in removed.append(message) }, maybeNext: { _ in }, markAsSeen: { _ in }, invoke: { _ in }))
        playback.perform(["reportAd"])
        XCTAssertEqual(view.runtime.value(of: "reportingAd"), true)
        finished[0]()
        XCTAssertEqual(view.runtime.value(of: "reportingAd"), false)
        XCTAssertTrue(removed.isEmpty)
        accepted[0]()
        XCTAssertEqual(removed, [ad])
        playback.perform(["reportAd"])
        XCTAssertEqual(ended, 1)
        playback.setAd(message: nil, arguments: nil)
        XCTAssertEqual(ended, 2)
        XCTAssertEqual(view.runtime.value(of: "reportingAd"), false)
    }

    func testAClosedViewerEndsAWaitingReport() throws {
        var viewer: Viewer? = Viewer(), ended = false
        weak var closed = viewer
        let view = try page()
        viewer?.playback.windowProvider = { [weak viewer] in viewer }
        viewer?.playback.attach(view)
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
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 2), partialReference: nil, resource: LocalFileMediaResource(fileId: 2, size: 128), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 128, attributes: [.Animated], alternativeRepresentations: [])
        weak var view: AnyObject?
        autoreleasepool {
            let item = MGalleryGIFItem(Context(), .media(file, 0, ad), CGSize(width: 600, height: 400))
            for page in [item.singleView(), item.singleView()] { item.view.set(.single(page)); view = page }
        }
        XCTAssertNil(view)
    }

    private func page() throws -> LoomView {
        LoomView(document: try LoomScreenSource.bundled(id: "gallery.video", bundle: .module).bundledDocument(), frame: CGRect(x: 0, y: 0, width: 640, height: 360), trust: .app)
    }
}
