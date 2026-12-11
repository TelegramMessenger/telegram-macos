import XCTest
import Foundation

final class DocumentPhaseOneBetaRoutesTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func assertDeferredRoutes(_ paths: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-c", """
        import json, sys
        from pathlib import Path
        sys.path.insert(0, 'tools/tests')
        from document_phase_one_sources import verify_beta_route
        for path in json.loads(sys.argv[1]):
            url = Path(path)
            verify_beta_route(Path.cwd(), path, url.read_bytes() if url.exists() else None)
        """, String(decoding: try JSONEncoder().encode(paths), as: UTF8.self)]
        process.currentDirectoryURL = root
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: output, as: UTF8.self), file: file, line: line)
    }

    private func assertCalls(_ path: String, _ calls: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        let source = try String(contentsOf: root.appendingPathComponent(path))
        for call in calls {
            XCTAssertTrue(source.contains(call), "Missing \(call) in \(path)", file: file, line: line)
        }
    }

    private func assertNoCalls(_ path: String, _ calls: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        let source = try String(contentsOf: root.appendingPathComponent(path))
        for call in calls {
            XCTAssertFalse(source.contains(call), "\(call) must not run in the app: \(path)", file: file, line: line)
        }
    }

    func testAssistantAndReceivedMarkdownUseDocumentService() throws {
        try assertDeferredRoutes([
            "packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift",
            "packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChats.swift",
            "packages/InstantPageUI/Package.swift",
            "packages/InstantPageUI/Sources/InstantPageUI/MarkdownInstantPage.swift"
        ])
        try assertCalls("packages/InstantPageRendering/Sources/InstantPageRendering/MarkdownInstantPage.swift", ["DocumentClient.fast.importPreparedMarkdown(", "markdownSafetyLimits"])
        try assertNoCalls("packages/InstantPageRendering/Sources/InstantPageRendering/MarkdownInstantPage.swift", ["AttributedString(markdown:"])
        try assertCalls("packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift", ["DocumentClient.fast.importInlineMarkdown("])
        try assertNoCalls("packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift", ["AIAssistantMarkdown.parse(", "AttributedString(markdown:"])
        try assertCalls("packages/ChatUI/Sources/ChatUI/ChatFileContentView.swift", ["DocumentFilePreview.format(", "markdownWebpage(context: context"])
        try assertNoCalls("packages/ChatUI/Sources/ChatUI/ChatFileContentView.swift", ["AttributedString(markdown:"])
    }

    func testFeatureHooksAndPeerFlowsRetainTheirRoutes() throws {
        try assertDeferredRoutes([
            "Telegram-Mac/packages-integration/hooks/ChatListUIHooksInstall.swift",
            "Telegram-Mac/packages-integration/hooks/LocalAgentHooksInstall.swift",
            "Telegram-Mac/packages-integration/hooks/PaymentsHooksInstall.swift",
            "Telegram-Mac/packages-integration/hooks/PeerInfoUIHooksInstall.swift",
            "packages/MonetizationUI/Sources/MonetizationUI/FragmentUsernameController.swift",
            "packages/MonetizationUI/Sources/MonetizationUI/MonetizationLoomScreens.swift",
            "packages/PaymentsUI/Sources/PaymentsUI/PaymentsCheckoutController.swift",
            "packages/PaymentsUI/Sources/PaymentsUI/PaymentsHooks.swift",
            "packages/PaymentsUI/Sources/PaymentsUI/PaymentsReceiptController.swift",
            "packages/PeerInfoUI/Package.swift",
            "packages/PeerInfoUI/Sources/PeerInfoUI/GroupInfoEntries.swift",
            "packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoController.swift",
            "packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoEntries.swift",
            "packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoProfileHeader.swift",
            "packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoUIHooks.swift",
            "packages/PeerInfoUI/Sources/PeerInfoUI/UserInfoEntries.swift"
        ])
        try assertCalls("Telegram-Mac/packages-integration/hooks/LocalAgentHooksInstall.swift", ["TextRecognizing.recognize(cgImage"])
        try assertNoCalls("Telegram-Mac/packages-integration/hooks/LocalAgentHooksInstall.swift", ["recognizeLocal"])
        try assertCalls("packages/PaymentsUI/Sources/PaymentsUI/PaymentsCheckoutLoomLibrary.swift", ["AppActions.perform(.paymentsFormatPhoneNumber,"])
        try assertCalls("packages/PeerInfoUI/Sources/PeerInfoUI/UserInfoEntries.swift", ["AppActions.perform(.peerInfoFormatPhoneNumber,"])
    }

    func testHTMLUpdateDescriptionsRemainOutsideDocumentService() throws {
        try assertDeferredRoutes([
            "Telegram-Mac/updater/AppUpdateViewController.swift"
        ])
        try assertCalls("Telegram-Mac/updater/AppUpdateViewController.swift", ["plainUpdateText(itemDescription ?? \"\")"])
        try assertNoCalls("Telegram-Mac/updater/AppUpdateViewController.swift", ["DocumentClient", "NSAttributedString(data:"])
    }

    func testLocalAvatarAndImageEditorsRemainOutsideDocumentService() throws {
        try assertDeferredRoutes([
            "packages/AvatarEditorUI/Package.swift",
            "packages/ImageCanvasUI/Package.swift",
            "packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageModalController.swift",
            "packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageLoomLibrary.swift",
            "packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasController.swift",
            "packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasView.swift",
            "packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageControls.swift"
        ])
        try assertCalls("packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasController.swift", ["EditImageCanvasLoomLibrary"])
        try assertCalls("packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageLoomLibrary.swift", ["EditImageCanvasController"])
    }

    func testLocalPassportImportsRemainOutsideDocumentService() throws {
        try assertDeferredRoutes([
            "packages/PassportUI/Package.swift",
            "packages/PassportUI/Sources/PassportUI/PassportController.swift",
            "packages/PassportUI/Sources/PassportUI/PassportLoomLibrary.swift",
            "packages/PassportUI/Sources/PassportUI/PassportWindowController.swift"
        ])
        try assertCalls("packages/PassportUI/Sources/PassportUI/PassportLoomLibrary.swift", ["recognizeMRZ(image.precomposed(), nil, model)", "formatPhoneNumber("])
    }

    func testLocalSendPreviewsAndStoryImportsRemainOutsideDocumentService() throws {
        try assertDeferredRoutes([
            "packages/ChatHistoryModel/Package.swift",
            "packages/ChatHistoryModel/Sources/ChatHistoryModel/SenderController.swift",
            "packages/PreviewSenderUI/Package.swift",
            "packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderController.swift",
            "packages/StoriesUI/Sources/StoriesUI/StoryInputComposer.swift",
            "packages/WebAppUI/Sources/WebAppUI/WebpageModalController.swift"
        ])
        try assertCalls("packages/ChatHistoryModel/Sources/ChatHistoryModel/SenderController.swift", ["remoteImageSourceCreateWithData("])
        try assertCalls("packages/StoriesUI/Sources/StoriesUI/StoryInputComposer.swift", ["StoriesHooks.shared.pasteboardAttributedText(pasteboard)"])
        try assertCalls("Telegram-Mac/packages-integration/hooks/StoriesHooksInstall.swift", ["InputPasteboardParser.attributedText(pasteboard)"])
        try assertCalls("packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderLoomLibrary.swift", ["PreviewSenderChatHooks.shared.pasteboardAttributedText(pasteboard)"])
        try assertCalls("Telegram-Mac/packages-integration/hooks/PreviewSenderUIHooksInstall.swift", ["InputPasteboardParser.attributedText(pasteboard)"])
        try assertNoCalls("packages/StoriesUI/Sources/StoriesUI/StoryInputComposer.swift", ["NSAttributedString(data:"])
        try assertNoCalls("packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderLoomLibrary.swift", ["NSAttributedString(data:"])
    }

    func testOtherDeferredImageAndContactConsumersRemainOutsideDocumentService() throws {
        try assertDeferredRoutes([
            "packages/AudioPlayerCore/Package.swift",
            "packages/AudioPlayerCore/Sources/AudioPlayerCore/AudioPlayerArtwork.swift",
            "packages/AudioPlayerCore/Sources/AudioPlayerCore/AudioPlayerController.swift",
            "packages/ChannelAdminUI/Sources/ChannelAdminUI/ChannelEventLogLoomController.swift",
            "packages/ChannelAdminUI/Sources/ChannelAdminUI/ChannelEventLogLoomLibrary.swift",
            "packages/ChatListUI/Package.swift",
            "packages/ChatListUI/Sources/ChatListUI/ContactsLoomLibrary.swift",
            "packages/ChatListUI/Sources/ChatListUI/ChatListRowView.swift",
            "packages/ChatListUI/Sources/ChatListUI/ChatListUIHooks.swift",
            "packages/PeerMediaUI/Sources/PeerMediaUI/PeerMediaSavedMessagesController.swift",
            "packages/SettingsUI/Package.swift",
            "packages/SettingsUI/Sources/SettingsUI/AccountViewController.swift",
            "packages/SettingsUI/Sources/SettingsUI/CancelResetAccountLoomLibrary.swift",
            "packages/SettingsUI/Sources/SettingsUI/Dock.swift",
            "packages/SettingsUI/Sources/SettingsUI/DockIconImage.swift",
            "packages/SettingsUI/Sources/SettingsUI/EditAccountInfoLoomLibrary.swift",
            "packages/SettingsUI/Sources/SettingsUI/SettingsBotIcon.swift",
            "packages/SettingsUI/Sources/SettingsUI/SettingsPhoneFormatting.swift",
            "packages/TelegramMediaResources/Sources/TelegramMediaResources/MapResources.swift",
            "packages/WalletUI/Package.swift",
            "packages/WalletUI/Sources/WalletUI/WalletAppIcon.swift",
            "packages/WalletUI/Sources/WalletUI/WalletConnectedAppsController.swift",
            "packages/WalletUI/Sources/WalletUI/WalletController.swift"
        ])
        try assertCalls("packages/TelegramMediaResources/Sources/TelegramMediaResources/MapResources.swift", ["MKMapSnapshotter"])
        try assertCalls("packages/WalletUI/Sources/WalletUI/WalletAppIcon.swift", ["isolatedCGImage(data:"])
    }

    func testRichPasteAndContactsUseDocumentService() throws {
        try assertDeferredRoutes([
            "TelegramShare/SESelectController.swift",
            "packages/ChatUI/Package.swift",
            "packages/ChatUI/Sources/ChatUI/ChatCardActions.swift",
            "packages/ChatUI/Sources/ChatUI/ChatCompactCardItem.swift",
            "packages/ChatUI/Sources/ChatUI/ChatContactFormatting.swift",
            "packages/ChatUI/Sources/ChatUI/ChatController.swift",
            "packages/ChatUI/Sources/ChatUI/ChatDocumentPasteCoordinator.swift",
            "packages/ChatUI/Sources/ChatUI/ChatFileContentView.swift",
            "packages/ChatUI/Sources/ChatUI/ChatInputView.swift",
            "packages/ChatUI/Sources/ChatUI/ChatInterfaceInteraction.swift",
            "packages/ChatUI/Sources/ChatUI/InputPasteboardParser.swift",
            "packages/ChatUI/Sources/ChatUI/ChatLoomScreens.swift",
            "packages/ChatUI/Sources/ChatUI/RichTextEditorWindowController.swift",
            "packages/ChatUI/Sources/ChatUI/VCardLoomLibrary.swift"
        ])
        try assertCalls("packages/ChatUI/Sources/ChatUI/InputPasteboardParser.swift", ["isolated", "DocumentClient.fast.importSanitizedText(", "DocumentClient.fast.renderPDFNatural("])
        try assertNoCalls("packages/ChatUI/Sources/ChatUI/InputPasteboardParser.swift", ["NSAttributedString(data:", "NSAttributedString(rtf", "NSAttributedString(html", "DispatchSemaphore"])
        try assertCalls("packages/ChatUI/Sources/ChatUI/ChatInputView.swift", ["InputPasteboardParser.attributedText(pasteboard)"])
        try assertNoCalls("packages/ChatUI/Sources/ChatUI/ChatInputView.swift", ["NSAttributedString(data:"])
        try assertCalls("packages/ChatUI/Sources/ChatUI/ChatDocumentPasteCoordinator.swift", ["public func paste(_ signal: Signal<NSAttributedString, NoError>"])
        try assertCalls("packages/ChatUI/Sources/ChatUI/ChatCardActions.swift", ["DocumentClient.fast.parseContact(vCard: vCard)"])
        try assertNoCalls("packages/ChatUI/Sources/ChatUI/ChatCardActions.swift", ["CNContactVCardSerialization"])
        try assertCalls("packages/ChatUI/Sources/ChatUI/ChatCompactCardItem.swift", ["DocumentClient.fast.prefetchContact("])
        try assertNoCalls("packages/ChatUI/Sources/ChatUI/ChatCompactCardItem.swift", ["CNContactVCardSerialization"])
    }

    func testPhoneNumberParsingAndAuthenticationRemainOutsideDocumentService() throws {
        try assertDeferredRoutes([
            "packages/AuthUI/Sources/AuthUI/AuthController.swift",
            "packages/AuthUI/Sources/AuthUI/LoginWidgetConfirmation.swift",
            "packages/ChangePhoneNumberUI/Sources/ChangePhoneNumberUI/ChangePhoneNumberLoomScreens.swift",
            "packages/PhoneInputUI/Sources/PhoneInputUI/Auth_PhoneInput.swift",
            "packages/PhoneNumberUtils/Package.swift",
            "packages/PhoneNumberUtils/Sources/PhoneNumberUtils/PhoneNumberFormatContext.swift",
            "packages/PhoneNumberUtils/Sources/PhoneNumberUtils/PhoneNumberUtils.swift"
        ])
        try assertCalls("packages/PhoneNumberUtils/Sources/PhoneNumberUtils/FormatPhoneNumber.swift", ["NBPhoneNumberUtil"])
    }

    func testSVGWallpaperAndFaviconImportsUseDocumentService() throws {
        try assertDeferredRoutes([
            "packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift",
            "packages/TelegramMediaUtils/Sources/TelegramMediaUtils/WallpaperCache.swift",
            "packages/WallpaperUI/Sources/WallpaperUI/WallpaperPreviewController.swift",
            "packages/WebAppUI/Package.swift",
            "packages/WebAppUI/Sources/WebAppUI/WebsiteController.swift"
        ])
        try assertCalls("packages/TelegramMediaUtils/Sources/TelegramMediaUtils/WallpaperCache.swift", ["NSImage(isolatedData:", "DocumentClient.fast.wallpaperSVG("])
        try assertNoCalls("packages/TelegramMediaUtils/Sources/TelegramMediaUtils/WallpaperCache.swift", ["isolatedSVGSlotsData(", "svgSlotsDataFromSVG("])
        try assertCalls("packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift", ["DocumentClient.fast.wallpaperSVG("])
        try assertNoCalls("packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift", ["isolatedDrawSvgImageNano("])
        try assertCalls("packages/WebAppUI/Sources/WebAppUI/WebsiteController.swift", ["DocumentImageImport(faviconSize:", "importer.cancel()"])
        try assertNoCalls("packages/WebAppUI/Sources/WebAppUI/WebsiteController.swift", ["isolatedDrawSvgImageNano("])
    }
}
