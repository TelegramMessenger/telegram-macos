import AppKit; import InputDataUI
import FeatureNavigation
import LoomAppKit; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testFileAndMediaPickersKeepTheirWiring() throws {
        try cardContext { context, peer, _ in
            let page = LoomScreens.controller("chat.screen", environment: context.chatEnvironment, account: context, state: ["peerId": .int(Int(peer.id.toInt64()))]) as! LoomScreenController
            let controller = try XCTUnwrap(ChatController<MediaModeTestContext>.binding(page))
            defer { withExtendedLifetime(page) {} }
            let window = Window(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            page._window = window
            let present = FeatureFilePanelsHooks.presentFilePanel
            defer {
                FeatureFilePanelsHooks.presentFilePanel = present
                window.close()
            }
            let interaction = controller.chatInteraction
            interaction.update { $0.updatingHeader { $0.peer = peer } }
            controller.installAttachmentsActions()
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0]).write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            var previews: [Bool] = []
            interaction.presentPreviewSenderWithJourney = { urls, asMedia, _, _, _ in
                XCTAssertEqual(urls, [file])
                previews.append(asMedia)
            }

            var extensions: [String]?
            var cancel: (() -> Void)?
            var complete: (([String]?) -> Void)?
            FeatureFilePanelsHooks.presentFilePanel = { types, multiple, directories, owner, _, analytics, onCancel, onComplete in
                extensions = types
                cancel = onCancel
                complete = onComplete
                XCTAssertTrue(multiple && directories && owner === window)
                XCTAssertNotNil(analytics)
            }
            let routes: [([String]?, Bool, () -> Void)] = [
                (nil, false, { interaction.attachFile(false) }),
                (nil, true, { interaction.attachFile(true) }),
                (nil, true, { interaction.attachPhotoOrVideo(nil) }),
                (FeatureFilePanelsHooks.photoExts, true, { interaction.attachPhotoOrVideo(.photo) }),
                (FeatureFilePanelsHooks.videoExts, true, { interaction.attachPhotoOrVideo(.video) }),
            ]
            for (types, asMedia, open) in routes {
                complete = nil
                open()
                XCTAssertEqual(extensions, types)
                let finish = try XCTUnwrap(complete)
                finish([file.path])
                XCTAssertEqual(previews.last, asMedia)
                finish([file.path])
            }
            interaction.attachFile(false)
            try XCTUnwrap(cancel)()
            try XCTUnwrap(complete)([file.path])
            interaction.attachPhotoOrVideo(.video)
            interaction.invalidateDeferredSendActions()
            try XCTUnwrap(complete)([file.path])
            XCTAssertEqual(previews, routes.map { $0.1 })
        }
    }
}
