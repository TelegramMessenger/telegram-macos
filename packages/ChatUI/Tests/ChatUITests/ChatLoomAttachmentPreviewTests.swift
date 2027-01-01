import Foundation
import LoomCore
import LoomUI
import TelegramContext
import TelegramCore
import TelegramTheme
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func attachmentPreviewPhoto(id: Int64) -> TelegramMediaImage {
        let rep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil)
        return TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: id), representations: [rep], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func withPreviewTheme(_ theme: LoomTheme? = .light, _ body: (AccountContextProtocol) throws -> Void) throws {
        UITestBootstrap.install()
        let context = try sharedCardAccount()
        let previous = ChatLoomHistoryList.themeContext
        ChatLoomHistoryList.themeContext = { _ in theme.map { .init(theme: $0, localize: { $0 }) } }
        defer { ChatLoomHistoryList.themeContext = previous }
        try body(context)
    }

    func testAttachmentPreviewBlankFallbackAndWindowThemeRestoration() throws {
        try withPreviewTheme(.light) { context in
            XCTAssertNil(ChatLoomAttachmentPreview(context: context, document: nil, allowsBlank: false))
            let preview = try XCTUnwrap(ChatLoomAttachmentPreview(context: context, document: nil, allowsBlank: true))
            let row = LoomHostView(frame: NSRect(x: 0, y: 0, width: 320, height: 230))
            row.addSubview(preview.view)
            let origin = NSPoint(x: 12, y: 17), size = NSSize(width: 280, height: 180)
            preview.view.setFrameOrigin(origin)

            let photo = attachmentPreviewPhoto(id: 98_740)
            preview.update(media: photo, size: size, parameters: nil)
            XCTAssertEqual(preview.view.slotName, ChatLoomAttachmentPreview.identifier)
            XCTAssertEqual(row.convert(preview.view.bounds, from: preview.view), NSRect(origin: origin, size: size))
            XCTAssertTrue(preview.view.pageDocument?.nodes.first?.kind == .spacer && preview.view.hitTest(NSPoint(x: 30, y: 30)) == nil && !preview.view.acceptsFocus)
            XCTAssertEqual(preview.media?.id, photo.id)
            XCTAssertTrue(preview.canResizeEditorBlock)

            let replacement = attachmentPreviewPhoto(id: 98_741)
            preview.update(media: replacement, size: NSSize(width: 180, height: 110), parameters: nil)
            XCTAssertEqual(preview.media?.id, replacement.id)
            let graphic = makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: 98_742), resource: LocalFileMediaResource(fileId: 98_742), mimeType: "image/png", size: 500, attributes: [.FileName(fileName: "Fixture.png"), .ImageSize(size: PixelDimensions(width: 40, height: 40))])
            preview.update(media: graphic, size: size, parameters: nil)
            XCTAssertTrue(preview.view.subviews.isEmpty)
        }

        try withPreviewTheme(nil) { context in
            XCTAssertNil(ChatLoomAttachmentPreview(context: context))
            XCTAssertNil(ChatLoomAttachmentPreview.forSender(context: context, kind: .file))
            let preview = try XCTUnwrap(ChatLoomAttachmentPreview.forSender(context: context, kind: .visual))
            let photo = attachmentPreviewPhoto(id: 98_743)
            let size = NSSize(width: 260, height: 160)
            preview.update(media: photo, size: size, parameters: ChatMediaLayoutParameters(presentation: .Empty, media: photo, automaticDownload: false))
            let view = preview.view
            XCTAssertTrue(view.pageDocument?.nodes.first?.kind == .spacer && view.pageRect(id: "mediaPreview") == nil)

            ChatLoomHistoryList.themeContext = { _ in .init(theme: .dark, localize: { $0 }) }
            let window = UITestBootstrap.window(size: size, deferred: false)
            defer { window.close() }
            window.mount(view)
            view.layoutSubtreeIfNeeded()
            XCTAssertTrue(preview.view === view && window.contentView?.subviews.first === view && view.frame.size == size)
            XCTAssertNotNil(view.pageRect(id: "mediaPreview"))
            XCTAssertTrue(view.runtime.value(of: "media")?.isTruthy == true)
        }
    }

    func testAttachmentPreviewMountsAProtectedPhotoInTheLoomRootWithoutTakingRowEvents() throws {
        try withPreviewTheme(.light) { context in
            let preview = try XCTUnwrap(ChatLoomAttachmentPreview(context: context))
            let size = NSSize(width: 280, height: 200)
            let row = LoomHostView(frame: NSRect(origin: .zero, size: size))
            row.addSubview(preview.view)
            let photo = attachmentPreviewPhoto(id: 98_710)
            let parameters = ChatMediaLayoutParameters(presentation: .Empty, media: photo, automaticDownload: false)
            parameters.isProtected = true
            preview.update(media: photo, size: size, parameters: parameters)

            XCTAssertTrue(row.subviews.first === preview.view && preview.view.slotName == ChatLoomAttachmentPreview.identifier && row.slotName != ChatLoomAttachmentPreview.identifier)
            XCTAssertTrue(preview.view.frame.size == size && preview.media?.id == photo.id && !preview.view.acceptsFocus)
            preview.view.addSubview(LoomHostView(frame: preview.view.bounds))
            XCTAssertNil(preview.view.hitTest(NSPoint(x: 40, y: 40)))
            let cells = try LoomRecordFields(try LoomRecordFields(preview.view.runtime.value(of: "media")).value("b")).list("cells", LoomRecordFields.init)
            XCTAssertEqual(cells.filter { ($0["img"]?.asString ?? "").hasPrefix(ChatLoomVisualStore.prefix) && $0["pc"]?.isTruthy == true }.count, 1)
            XCTAssertNil(preview.view.snapshot(id: "mediaPreview", scale: 1))
        }
    }

    func testPassiveAttachmentKindsPaintInTheStockPreviewRoot() throws {
        try withPreviewTheme(.light) { context in
            let preview = try XCTUnwrap(ChatLoomAttachmentPreview(context: context))
            let row = LoomHostView(frame: CGRect(x: 0, y: 0, width: 340, height: 220))
            row.addSubview(preview.view)
            preview.view.setFrameOrigin(CGPoint(x: 12, y: 6))
            func file(_ id: Int64, _ mime: String, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
                makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), resource: LocalFileMediaResource(fileId: id), mimeType: mime, size: 4_000, attributes: attributes)
            }
            let cases: [(EngineRawMedia, ChatLoomMediaView.Kind, String?, CGSize)] = [
                (file(98_720, "application/pdf", [.FileName(fileName: "Mock.pdf")]), .file, "mediaPreviewTitle", CGSize(width: 280, height: 40)),
                (file(98_721, "image/png", [.FileName(fileName: "Mock.png"), .ImageSize(size: PixelDimensions(width: 90, height: 60))]), .file, "mediaPreviewTitle", CGSize(width: 280, height: 40)),
                (file(98_722, "audio/mpeg", [.Audio(isVoice: false, duration: 80, title: "Mock song", performer: "Mock artist", waveform: nil)]), .music, "mediaPreviewTitle", CGSize(width: 280, height: 40)),
                (file(98_723, "audio/ogg", [.Audio(isVoice: true, duration: 23, title: nil, performer: nil, waveform: Data([0, 128, 230, 255]))]), .voice, "mediaPreviewWave", CGSize(width: 280, height: 44)),
                (file(98_724, "image/webp", [.Sticker(displayText: "🙂", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 160, height: 120))]), .sticker, "mediaPreviewSticker", CGSize(width: 128, height: 128)),
                (file(98_725, "video/mp4", [.Video(duration: 5, size: PixelDimensions(width: 128, height: 128), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)]), .round, nil, CGSize(width: 128, height: 128)),
                (TelegramMediaUnsupported(), .none, nil, CGSize(width: 280, height: 40))
            ]
            for (media, kind, artwork, size) in cases {
                XCTAssertEqual(ChatLoomMediaView.kind(for: media), kind)
                let parameters = ChatMediaLayoutParameters(presentation: .Empty, media: media, automaticDownload: false)
                preview.update(media: media, size: size, parameters: parameters)
                XCTAssertEqual(row.convert(preview.view.bounds, from: preview.view), CGRect(origin: CGPoint(x: 12, y: 6), size: size))
                XCTAssertNil(preview.view.hitTest(CGPoint(x: 24, y: 18)))
                let legacy = try XCTUnwrap(ChatLoomMediaView(frame: CGRect(origin: .zero, size: size)))
                legacy.update(with: EngineMedia(media), size: size, context: context, parameters: parameters)
                if let artwork {
                    let old = try XCTUnwrap(legacy.view.pageRect(id: artwork), kind.rawValue)
                    let new = try XCTUnwrap(preview.view.pageRect(id: artwork), kind.rawValue)
                    XCTAssertEqual(new, old)
                    XCTAssertNil(preview.view.nativeView(id: artwork))
                } else {
                    XCTAssertEqual(preview.view.runtime.value(of: "media"), .null)
                }
                if kind == .music {
                    let (passive, playing) = (theme.icons[.chatMusicPlaceholder], ChatMediaPresentation.make(theme: theme).playThumb)
                    for (fields, view, icon) in [(preview.view.runtime.value(of: "media"), preview.view, passive), (legacy.page.value(of: "media"), legacy.view, playing)] {
                        XCTAssertEqual(view.theme.images?(try LoomRecordFields(fields).text("icon")), icon)
                    }
                }
                if kind == .voice {
                    preview.view.setFrameSize(CGSize(width: 180, height: size.height))
                    XCTAssertEqual(try XCTUnwrap(preview.view.pageRect(id: "mediaPreviewWave")).width, 120)
                }
            }
            let untagged = file(98_726, "audio/wav", [.Audio(isVoice: false, duration: 5, title: "", performer: "", waveform: nil), .FileName(fileName: "tune.wav")])
            preview.update(media: untagged, size: CGSize(width: 280, height: 40), parameters: ChatMediaLayoutParameters(presentation: .Empty, media: untagged, automaticDownload: false))
            XCTAssertEqual(preview.view.visualStyle(ofElement: "mediaPreviewTitle")?.text, "tune.wav")
        }
    }
}
