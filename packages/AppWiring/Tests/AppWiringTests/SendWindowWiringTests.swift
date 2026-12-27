import AppWiring
import ChatCore
import ChatHistoryModel
import FeatureNavigation
import Foundation
import ImageCanvasUI
import LoomCore
import InputDataUI
import LoomUI
import Postbox
import PreviewSenderUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramTheme
import XCTest

final class SendWindowWiringTests: WiringTestCase {
    private func start() throws -> WiredAccount {
        AppHooks.install { nil }
        installEntertainment()
        return try account()
    }

    func testTheSendWindowOpensForAChatAndHasItsEmoji() throws {
        let context = try start(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        XCTAssertNotNil(LoomScreens.modal("media.preview_sender", context: context, native: ["interaction": chat]))
        XCTAssertNotNil(AppActions.perform(.previewSenderMakeEmojies, context, theme) ?? nil)
    }

    func testTheEffectHintFitsWithoutRecentEffects() throws {
        let context = try start()
        func size(_ title: String) throws -> CGSize {
            try XCTUnwrap(PreviewSenderChatHooks.shared.makeMessageEffectsPanel(context, context.peerId, [], nil, theme, title, {}, { _, _ in })).frame.size
        }
        let short = try size("Add"), full = try size("Add an animation effect")
        XCTAssertGreaterThan(full.width, short.width)
        XCTAssertEqual(full.height, short.height)
    }

    func testTheSendWindowTakesTheTextOfTheChatAndGivesItBack() throws {
        let context = try start(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        _ = chat.appendText("caption")
        let composer = try XCTUnwrap(AttachmentComposer(LoomScreenArguments(account: context, native: ["interaction": chat])))
        XCTAssertEqual(chat.presentation.effectiveInput.inputText, "")
        composer.close()
        XCTAssertEqual(chat.presentation.effectiveInput.inputText, "caption")
    }

    func testAGifFromThePanelKeepsItsBytesBesideAnotherFile() throws {
        let context = try start(), box = context.account.postbox.mediaBox, film = Data((0 ..< 5_000).map { UInt8(truncatingIfNeeded: $0) })
        let note = try folder().appendingPathComponent("note.txt"), files = FileManager.default
        try Data([1]).write(to: note)
        box.encryptionKeyProvider = { MediaBoxEncryptionKey(id: 7, key: Data(repeating: 5, count: 32)) }
        AppData.install(libraries, backend: AppData.backend { nil })
        for isProtected in [true, false] {
            box.encryptWrites = isProtected
            let id = Int64.random(in: 1 ... .max), resource = LocalFileMediaResource(fileId: id)
            box.storeResourceData(resource.id, data: film, synchronous: true)
            XCTAssertEqual(MediaBoxContent.isProtected(path: try XCTUnwrap(box.completedResourcePath(resource))), isProtected)
            let gif = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [],
                                        videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 5_000, attributes: [.Animated], alternativeRepresentations: [])
            let chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
            let modal = try XCTUnwrap(LoomScreens.modal("media.preview_sender", context: context, native: ["interaction": chat, "appFile": gif]))
            modal.screen.libraries = modal.screen.libraries.map(libraries.merged)
            modal.screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 400, height: 500))
            let view = try XCTUnwrap(modal.screen.loomView)
            waitUntil("the window takes more files") { view.handle("dropEntered", [.int(1)]) && view.runtime.value(of: "dropCount") == .int(1) }
            view.handle("dropped", [.list([.string(note.path)])])
            let copies = { try files.contentsOfDirectory(atPath: NSTemporaryDirectory()).filter { $0.hasPrefix("tg_preview_\(id)_") } }
            waitUntil("the GIF is copied") { (try? copies().count) == 1 }
            XCTAssertEqual(try copies().map { files.contents(atPath: NSTemporaryDirectory() + $0) }, [film])
            (modal.screen.host() as AttachmentComposer?)?.close()
            XCTAssertEqual(try copies(), [])
        }
    }

    func testAFileAddedInTheSendWindowIsCheckedAsOneAttachedToTheChat() throws {
        let context = try start(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context), directory = try folder()
        let note = directory.appendingPathComponent("note.txt"), large = directory.appendingPathComponent("large.bin")
        let second = directory.appendingPathComponent("second.txt"), gone = directory.appendingPathComponent("gone.txt")
        try Data([1]).write(to: note)
        try Data(count: 11).write(to: large)
        try Data([2]).write(to: second)
        var refused: Int64?
        AppActions.register(.featureFileSizeLimitExceed) { _, size in size <= 10 }
        AppActions.register(.featureShowFileLimit) { _, size in refused = size }
        defer {
            AppActions.unregister(.featureFileSizeLimitExceed)
            AppActions.unregister(.featureShowFileLimit)
        }
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [window] _ in window }, account: { _ in nil }, menu: { [environment] _ in (environment.context, nil) }))
        AppData.install(libraries, backend: AppData.backend { nil })
        let modal = try XCTUnwrap(LoomScreens.modal("media.preview_sender", context: context, state: ["asMedia": false], native: ["interaction": chat, "urls": [note]]))
        modal.screen.libraries = modal.screen.libraries.map(libraries.merged)
        LoomScreens.present(modal, for: window)
        func count() -> Value? { if case let .record(session) = modal.screen.loomView?.runtime.value(of: "session") { session["mediaCount"] } else { nil } }
        waitUntil("the window has its file") { count() == .int(1) }
        let view = try XCTUnwrap(modal.screen.loomView)
        waitUntil("the window takes more files") { view.handle("dropEntered", [.int(1)]) && view.runtime.value(of: "dropCount") == .int(1) }
        view.handle("dropped", [.list([.string(large.path), .string(gone.path), .string(second.path)])])
        waitUntil("the dropped files arrive") { count() != .int(1) }
        XCTAssertEqual(count(), .int(2))
        XCTAssertEqual(refused, 11)
    }

    func testTheSendWindowKeepsTheFilesTheChatNoLongerTakes() throws {
        let context = try start(), note = try folder().appendingPathComponent("note.txt"), id = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(5))
        let chat = ChatInteraction(chatLocation: .peer(id), context: context)
        var sent = 0
        chat.sendMedias = { media, _, _, _, _, _, _, _, _ in sent += media.count }
        try Data([1]).write(to: note)
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [window] _ in window }, account: { _ in nil }, menu: { [environment] _ in (environment.context, nil) }))
        AppData.install(libraries, backend: AppData.backend { nil })
        let modal = try XCTUnwrap(LoomScreens.modal("media.preview_sender", context: context, state: ["asMedia": false], native: ["interaction": chat, "urls": [note]]))
        modal.screen.libraries = modal.screen.libraries.map(libraries.merged)
        LoomScreens.present(modal, for: window)
        waitUntil("the window has its file") { if case let .record(session) = modal.screen.loomView?.runtime.value(of: "session") { session["mediaCount"] == .int(1) } else { false } }
        for (membership, answers) in [(TelegramGroupMembership.Removed, [0, 1]), (.Member, [1, 1])] {
            chat.update { $0.updatingHeader { $0.peer = TelegramGroup(id: id, title: "Group", photo: [], participantCount: 3, role: .member, membership: membership, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0) } }
            modal.screen.loomView?.handle("send", [false, "", .null, "enter"])
            waitUntil("the window answers a \(membership)") { [sent, self.toasts.count] == answers }
        }
    }

    func testTheSendWindowStaysWhenItsFileWasDeleted() throws {
        let context = try start(), note = try folder().appendingPathComponent("note.txt")
        let chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        var sent = 0
        chat.sendMedias = { media, _, _, _, _, _, _, _, _ in sent += media.count }
        try Data([1]).write(to: note)
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [window] _ in window }, account: { _ in nil }, menu: { [environment] _ in (environment.context, nil) }))
        AppData.install(libraries, backend: AppData.backend { nil })
        let modal = try XCTUnwrap(LoomScreens.modal("media.preview_sender", context: context, state: ["asMedia": false], native: ["interaction": chat, "urls": [note]]))
        modal.screen.libraries = modal.screen.libraries.map(libraries.merged)
        LoomScreens.present(modal, for: window)
        waitUntil("the window has its file") { if case let .record(session) = modal.screen.loomView?.runtime.value(of: "session") { session["mediaCount"] == .int(1) } else { false } }
        let provider = LoomAsk.presentProvider
        defer { LoomAsk.presentProvider = provider }
        var shown = ""
        LoomAsk.presentProvider = { _, spec, _, _, _, _, _, _ in shown = "\(spec)" }
        try FileManager.default.removeItem(at: note)
        modal.screen.loomView?.handle("send", [false, "", .null, "enter"])
        waitUntil("the window names the file") { shown.contains("note.txt") }
        XCTAssertEqual(sent, 0)
    }

    func testTheSendWindowSendsAVideoThatIsStillRendering() throws {
        let context = try start(), video = try folder().appendingPathComponent("clip.mp4")
        let chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        var sent = 0
        chat.sendMedias = { media, _, _, _, _, _, _, _, _ in sent += media.count }
        try Data([1]).write(to: video)
        PendingVideoRenders.shared.add(path: video.path, info: PendingVideoRenderInfo(duration: 1, dimensions: CGSize(width: 16, height: 16), hasAudio: false, frame: { nil }), rendering: .never())
        defer { PendingVideoRenders.shared.cancel(path: video.path) }
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [window] _ in window }, account: { _ in nil }, menu: { [environment] _ in (environment.context, nil) }))
        AppData.install(libraries, backend: AppData.backend { nil })
        let modal = try XCTUnwrap(LoomScreens.modal("media.preview_sender", context: context, state: ["asMedia": false], native: ["interaction": chat, "urls": [video]]))
        modal.screen.libraries = modal.screen.libraries.map(libraries.merged)
        LoomScreens.present(modal, for: window)
        waitUntil("the window has its video") { if case let .record(session) = modal.screen.loomView?.runtime.value(of: "session") { session["mediaCount"] == .int(1) } else { false } }
        try FileManager.default.removeItem(at: video)
        modal.screen.loomView?.handle("send", [false, "", .null, "enter"])
        waitUntil("the video is handed on") { sent == 1 }
    }

    func testThePhotoEditorIsConnectedAndHasItsStickers() throws {
        let context = try start(), photo = URL(fileURLWithPath: "/photo.jpg"), edited = OpaqueEditedImageData(EditedImageData(originalUrl: photo))
        XCTAssertEqual(PreviewSenderImageEditorHooks.shared.originalUrl(edited), photo)
        XCTAssertNotNil(AppActions.perform(.imageCanvasMakeStickerPicker, context, false) ?? nil)
    }
}
