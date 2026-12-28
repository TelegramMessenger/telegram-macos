import Foundation; import InputDataUI; import TelegramContext
import ChatCore
import FeatureNavigation
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import Colors
import XCTest
@testable import ChatInputPanel
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testFileAndMediaPickersKeepTheirWiring() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, _ in
            let page = LoomScreens.controller("chat.screen", environment: context.chatEnvironment, account: context, state: ["peerId": .int(Int(peer.id.toInt64()))]) as! LoomScreenController
            let controller = try XCTUnwrap(ChatController<MediaModeTestContext>.binding(page))
            defer { withExtendedLifetime(page) {} }
            let window = UITestBootstrap.window(size: CGSize(width: 200, height: 200))
            (page.storedWindow, context.playbackWindow) = (window, window)
            let present = FeatureFilePanelsHooks.presentFilePanel
            defer {
                (FeatureFilePanelsHooks.presentFilePanel, context.playbackWindow) = (present, nil)
                window.close()
            }
            let interaction = controller.chatInteraction
            interaction.update { $0.updatingHeader { $0.peer = peer } }
            controller.installAttachmentsActions()
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0]).write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            var previews: [Bool] = [], expected = 0
            interaction.presentPreviewSenderWithJourney = { urls, asMedia, _, _, _ in
                XCTAssertEqual(urls, [file])
                previews.append(asMedia)
            }

            var selection: (extensions: [String]?, cancel: (() -> Void)?, complete: ([String]?) -> Void)?
            FeatureFilePanelsHooks.presentFilePanel = { types, multiple, directories, owner, _, analytics, onCancel, onComplete in
                selection = (types, onCancel, onComplete)
                XCTAssertTrue(multiple && directories && owner === window)
                XCTAssertNotNil(analytics)
            }
            let routes: [([String]?, Bool, ChatAttachmentPicker)] = [
                (nil, false, .files), ([], false, .folders), (nil, true, .media), (nil, true, .photosAndVideos),
                (FeatureFilePanelsHooks.photoExts, true, .photos), (MediaFileKinds.filmExtensions, true, .videos),
            ]
            for (types, asMedia, picker) in routes {
                selection = nil
                interaction.attachFiles(picker)
                XCTAssertEqual(selection?.extensions, types)
                let finish = try XCTUnwrap(selection).complete
                finish([file.path])
                expected += 1
                runMain { previews.count == expected }
                XCTAssertEqual(previews.last, asMedia)
                finish([file.path])
            }
            interaction.attachFiles(.files)
            try XCTUnwrap(selection?.cancel)()
            try XCTUnwrap(selection).complete([file.path])
            interaction.attachFiles(.videos)
            interaction.invalidateDeferredSendActions()
            try XCTUnwrap(selection).complete([file.path])
            XCTAssertEqual(previews, routes.map { $0.1 })
            let large = file.appendingPathExtension("large"); var limits: [Int64?] = []
            try Data([0, 0]).write(to: large)
            AppActions.register(.featureFileSizeLimitExceed) { _, size in size < 2 }; AppActions.register(.featureShowFileLimit) { limits.append($1) }
            defer { AppActions.unregister(.featureFileSizeLimitExceed); AppActions.unregister(.featureShowFileLimit); try? FileManager.default.removeItem(at: large) }
            interaction.showPreviewSender([file, large], false, nil)
            runMain { !limits.isEmpty }
            XCTAssertEqual(limits, [2]); XCTAssertEqual(previews.count, routes.count + 1)

            let platform = Platform.current
            defer { Platform.install(platform) }
            let onlyOneKind = DesktopFilePanels(startOpen: { _, _, _ in })
            onlyOneKind.prefersMediaPicker = true
            for (panels, titles) in [(nil, ["File"]), (onlyOneKind, ["File", "Folder"])] {
                Platform.install(Platform.headless(filePanels: panels))
                let rows = ChatInputAttachMenu.make(chatInteraction: interaction, document: nil, morphRegion: { nil })?.items.filter { ["File", "Folder"].contains($0.title) } ?? []
                XCTAssertEqual(rows.map(\.title), titles)
                rows.last?.handler?()
                XCTAssertEqual(selection?.extensions, titles.count == 1 ? nil : [])
                interaction.attachFiles(.photosAndVideos)
                XCTAssertEqual(selection?.extensions, panels == nil ? nil : FeatureFilePanelsHooks.mediaExts)
            }
        }
    }

    func testPickingAPersonChangesTheInputOnce() throws {
        try cardContext { context, peer, _ in
            let page = LoomScreens.controller("chat.screen", environment: context.chatEnvironment, account: context, state: ["peerId": .int(Int(peer.id.toInt64()))]) as! LoomScreenController
            let controller = try XCTUnwrap(ChatController<MediaModeTestContext>.binding(page)), chat = controller.chatInteraction
            controller.installNavigationActions()
            let typed = ChatTextInputState(inputText: "Hi @re today", selectionRange: 6 ..< 6, attributes: [])
            chat.update { $0.withUpdatedEffectiveInputState(typed).withSelectionState() }
            var inputs = [ChatTextInputState]()
            let updates = chat.effectiveInputUpdates.start(next: { inputs.append($0.value) })
            defer { withExtendedLifetime(page) { updates.dispose() } }
            chat.movePeerToInput(peer)
            XCTAssertEqual(inputs, [typed])
            chat.update { $0.withoutSelectionState() }
            chat.movePeerToInput(peer)
            XCTAssertEqual(inputs, [typed, ChatTextInputState(inputText: "Hi Recipient  today", selectionRange: 13 ..< 13, attributes: [.uid(3 ..< 12, 2)])])
        }
    }
}
