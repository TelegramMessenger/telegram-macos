import AppWiring
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import EntertainmentUI
import Foundation
import ImageCanvasUI
import LoomCore
import InputDataUI
import Postbox
import PreviewSenderUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramTheme
import XCTest

final class SendWindowWiringTests: WiringTestCase {
    private var sentMedia = 0
    private func start() throws -> WiredAccount {
        AppHooks.install { nil }
        installEntertainment()
        return try account()
    }

    private func open(_ chat: ChatInteraction, _ native: [String: Any]) throws -> LoomScreenModal {
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [window] _ in window }, account: { _ in nil }, menu: { [environment] _ in (environment.context, nil) }))
        AppData.install(libraries, backend: AppData.backend { nil })
        chat.sendMedias = { [weak self] media, _, _, _, _, _, _, _, _ in self?.sentMedia += media.count }
        let modal = try XCTUnwrap(LoomScreens.modal("media.preview_sender", context: chat.context, state: ["asMedia": false], native: native.merging(["interaction": chat]) { $1 }))
        modal.screen.libraries = modal.screen.libraries.map(libraries.merged)
        LoomScreens.present(modal, for: window)
        if native["urls"] != nil { waitUntil("the window has its file") { if case let .record(session) = modal.screen.loomView?.runtime.value(of: "session") { session["mediaCount"] == .int(1) } else { false } } }
        return modal
    }

    private func makeGif(_ id: Int64) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [],
                          videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 5_000, attributes: [.Animated], alternativeRepresentations: [])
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
        _ = chat.appendText(" typed")
        composer.close()
        XCTAssertEqual(chat.presentation.effectiveInput.inputText, "caption typed")
    }

    func testAClosedSendWindowKeepsOnlyThePastedPictureThatWasSent() throws {
        let context = try start(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        let pasted = (4 ... 6).map { URL(fileURLWithPath: NSTemporaryDirectory() + "tg_image_400000000\($0).png") }
        defer { pasted.forEach { try? FileManager.default.removeItem(at: $0) } }
        for picture in pasted { try Data([1]).write(to: picture) }
        try open(chat, ["urls": [pasted[0]]]).screen.loomView?.handle("send", [false, "", .null, "enter"])
        waitUntil("the first picture is sent as a file") { sentMedia == 1 }
        let loading = try open(chat, ["appFile": makeGif(1)])
        XCTAssertTrue(AttachmentComposer.add([pasted[1]], toWindowOf: chat))
        (loading.screen.host() as AttachmentComposer?)?.close()
        try XCTUnwrap(AttachmentComposer(LoomScreenArguments(account: context, native: ["interaction": chat, "urls": [pasted[2]]]))).close()
        waitUntil("the two others are gone") { pasted.map { FileManager.default.fileExists(atPath: $0.path) } == [true, false, false] }
    }

    func testAGifFromThePanelKeepsItsBytesBesideAnotherFile() throws {
        let context = try start(), box = context.account.postbox.mediaBox, film = Data((0 ..< 5_000).map { UInt8(truncatingIfNeeded: $0) })
        let note = try folder().appendingPathComponent("note.txt"), pasted = URL(fileURLWithPath: NSTemporaryDirectory() + "tg_image_4000000003.png"), files = FileManager.default
        try Data([1]).write(to: note)
        box.encryptionKeyProvider = { MediaBoxEncryptionKey(id: 7, key: Data(repeating: 5, count: 32)) }
        for isProtected in [true, false] {
            try Data([2]).write(to: pasted)
            box.encryptWrites = isProtected
            let id = Int64.random(in: 1 ... .max), gif = makeGif(id), resource = gif.resource
            box.storeResourceData(resource.id, data: film, synchronous: true)
            XCTAssertEqual(MediaBoxContent.isProtected(path: try XCTUnwrap(box.completedResourcePath(resource))), isProtected)
            let chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
            let modal = try open(chat, ["appFile": gif])
            let view = try XCTUnwrap(modal.screen.loomView)
            waitUntil("the window takes more files") { view.handle("dropEntered", [.int(1)]) && view.runtime.value(of: "dropCount") == .int(1) }
            view.handle("dropped", [.list([.string(note.path), .string(pasted.path)])])
            let copies = { try files.contentsOfDirectory(atPath: NSTemporaryDirectory()).filter { $0.hasPrefix("tg_preview_\(id)_") } }
            waitUntil("the GIF is copied") { (try? copies().count) == 1 }
            XCTAssertEqual(try copies().map { files.contents(atPath: NSTemporaryDirectory() + $0) }, [film])
            (modal.screen.host() as AttachmentComposer?)?.close()
            waitUntil("the copy and the pasted picture are gone") { (try? copies()) == [] && !files.fileExists(atPath: pasted.path) }
            XCTAssertEqual(try Data(contentsOf: note), Data([1]))
        }
    }

    func testAGifLeavesTheSendWindowWithItsEffect() throws {
        let context = try start(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context), gif = makeGif(1)
        let effect = AvailableMessageEffects.MessageEffect(id: 7, isPremium: false, emoticon: "", staticIcon: nil, effectSticker: .init(gif), effectAnimation: nil)
        var sent: Int64?
        chat.sendAppFileWithContext = { _, _, _, _, _, _, _, effect, _ in sent = effect?.id }
        chat.update { $0.updatedInterfaceState { $0.withUpdatedMessageEffect(.init(effect: effect, fromRect: nil)) } }
        try open(chat, ["appFile": gif]).screen.loomView?.handle("send", [false, "", .null, "enter"])
        waitUntil("the GIF is handed on") { sent == 7 }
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
        let modal = try open(chat, ["urls": [note]])
        func count() -> Value? { if case let .record(session) = modal.screen.loomView?.runtime.value(of: "session") { session["mediaCount"] } else { nil } }
        let view = try XCTUnwrap(modal.screen.loomView)
        waitUntil("the window takes more files") { view.handle("dropEntered", [.int(1)]) && view.runtime.value(of: "dropCount") == .int(1) }
        view.handle("dropped", [.list([.string(large.path), .string(gone.path), .string(second.path)])])
        waitUntil("the dropped files arrive") { count() != .int(1) }
        XCTAssertEqual(count(), .int(2))
        XCTAssertEqual(refused, 11)
        XCTAssertTrue(AttachmentComposer.add([large], toWindowOf: chat))
        XCTAssertEqual([nil, modal].map { AttachmentComposer.hasPreviewSenderModal(above: $0) }, [true, false])
        waitUntil("files of an earlier paste join the window") { count() == .int(3) }
    }

    func testTheSendWindowAsksBeforeDroppingFilesGatheredInIt() throws {
        let context = try start(), directory = try folder()
        let first = directory.appendingPathComponent("first.txt"), second = directory.appendingPathComponent("second.txt")
        try Data([1]).write(to: first)
        try Data([2]).write(to: second)
        let chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        let modal = try open(chat, ["urls": [first]])
        func session(_ key: String) -> Value? { if case let .record(session) = modal.screen.loomView?.runtime.value(of: "session") { session[key] } else { nil } }
        XCTAssertEqual(session("hasChanges"), .bool(false))
        XCTAssertTrue(AttachmentComposer.add([second], toWindowOf: chat))
        waitUntil("the second file joins the window") { session("mediaCount") == .int(2) }
        waitUntil("closing would lose it") { session("hasChanges") == .bool(true) }
    }

    func testTheSendWindowKeepsTheFilesTheChatNoLongerTakes() throws {
        let context = try start(), note = try folder().appendingPathComponent("note.txt"), id = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(5))
        let chat = ChatInteraction(chatLocation: .peer(id), context: context)
        try Data([1]).write(to: note)
        let modal = try open(chat, ["urls": [note]])
        for (membership, answers) in [(TelegramGroupMembership.Removed, [0, 1]), (.Member, [1, 1])] {
            chat.update { $0.updatingHeader { $0.peer = TelegramGroup(id: id, title: "Group", photo: [], participantCount: 3, role: .member, membership: membership, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0) } }
            modal.screen.loomView?.handle("send", [false, "", .null, "enter"])
            waitUntil("the window answers a \(membership)") { [self.sentMedia, self.toasts.count] == answers }
        }
    }

    func testTheSendWindowStaysWhenItsFileWasDeleted() throws {
        let context = try start(), note = try folder().appendingPathComponent("note.txt")
        try Data([1]).write(to: note)
        let modal = try open(ChatInteraction(chatLocation: .peer(context.peerId), context: context), ["urls": [note]])
        var shown = ""
        LoomAsk.presentProvider = { _, spec, _, _, _, _, _, _ in shown = "\(spec)" }
        try FileManager.default.removeItem(at: note)
        modal.screen.loomView?.handle("send", [false, "", .null, "enter"])
        waitUntil("the window names the file") { shown.contains("note.txt") }
        try Data([1, 2]).write(to: note)
        shown = ""
        modal.screen.loomView?.handle("send", [false, "", .null, "enter"])
        waitUntil("the window names a file that changed") { shown.contains("note.txt") }
        let look = FileChecks.look, answer = DispatchSemaphore(value: 0)
        defer { FileChecks.look = look }
        FileChecks.look = { url in
            answer.wait()
            return look(url)
        }
        try Data([1]).write(to: note)
        modal.screen.loomView?.handle("send", [false, "", .null, "enter"])
        waitUntil("the window waits for the file") { if case let .record(session) = modal.screen.loomView?.runtime.value(of: "session") { session["pendingRenderSend"] == .bool(true) } else { false } }
        XCTAssertEqual(sentMedia, 0)
        answer.signal()
        waitUntil("the file is sent") { sentMedia == 1 }
    }

    func testTheSendWindowSendsAVideoThatIsStillRendering() throws {
        let context = try start(), video = try folder().appendingPathComponent("clip.mp4")
        try Data([1]).write(to: video)
        PendingVideoRenders.shared.add(path: video.path, info: PendingVideoRenderInfo(duration: 1, dimensions: CGSize(width: 16, height: 16), hasAudio: false, frame: { nil }), rendering: .never())
        defer { PendingVideoRenders.shared.cancel(path: video.path) }
        let chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        _ = chat.appendText("caption")
        var modal: LoomScreenModal? = try open(chat, ["urls": [video]])
        var caption: String?
        chat.sendMedias = { _, input, _, _, _, _, _, _, _ in caption = input.inputText }
        try FileManager.default.removeItem(at: video)
        modal?.screen.loomView?.handle("send", [false, "", .null, "enter"])
        waitUntil("the video is handed on") { caption != nil }
        XCTAssertEqual(caption, "caption")
        modal = nil
        LoomModals.closeAll(in: window)
        settle()
        let reopened = ChatInteraction(chatLocation: chat.chatLocation, context: context)
        var read = false
        reopened.readStoredDraft { read = true; return true }
        waitUntil("the chat reads its draft again") { read }
        XCTAssertEqual(reopened.presentation.effectiveInput.inputText, "")
    }

    func testThePhotoEditorIsConnectedAndHasItsStickers() throws {
        let context = try start(), photo = URL(fileURLWithPath: "/photo.jpg"), edited = OpaqueEditedImageData(EditedImageData(originalUrl: photo))
        XCTAssertEqual(PreviewSenderImageEditorHooks.shared.originalUrl(edited), photo)
        XCTAssertNotNil(AppActions.perform(.imageCanvasMakeStickerPicker, context, false) ?? nil)
        let panel = EntertainmentPanel.screen(context: context, mode: .stories, presentation: darkAppearance), emoji = LoomScreens.controller("entertainment.emojies", context: context, native: ["presentation": darkAppearance])
        XCTAssertEqual(((EntertainmentPanel.binding(panel)?.pages ?? []) + [panel, emoji].map { $0 as? LoomScreenController }).map { $0?.presentationOverride === darkAppearance }, Array(repeating: true, count: 5))
    }
}
