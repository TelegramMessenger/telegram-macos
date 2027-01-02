import AppAnalytics
import AppWiring
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import EntertainmentUI
import Foundation
@testable import ImageCanvasUI
import ImageDecodeXPC
import LoomApp; import LoomCore
import InputDataUI
import LoomNavigation
import LoomUI
import PlatformServices
import PlatformTestSupport
@testable import PreviewSenderUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramTheme
import XCTest

final class SendWindowWiringTests: WiringTestCase {
    private var sentMedia = 0
    private func fields(_ value: Value?) -> LoomRecord { if case let .record(fields)? = value { fields } else { [:] } }
    private func session(_ key: String, _ modal: LoomScreenModal?) -> Value? { fields(modal?.screen.platformView?.runtime.value(of: "session"))[key] }

    private func file(_ name: String, _ data: Data = Data([1])) throws -> URL {
        let file = try folder().appendingPathComponent(name)
        try data.write(to: file)
        return file
    }

    private func start() throws -> WiredAccount {
        AppHooks.install { nil }
        installEntertainment()
        addTeardownBlock { [hooks = PreviewSenderImageEditorHooks.shared] in PreviewSenderImageEditorHooks.install(hooks) }
        return try account()
    }

    private func open(_ chat: ChatInteraction, _ native: [String: Any]) throws -> LoomScreenModal {
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [window] _ in window }, account: { _ in nil }, menu: { [environment] _ in (environment.context, nil) }))
        AppData.install(libraries, backend: AppData.backend { nil })
        chat.sendMedias = { [weak self] media, _, _, _, _, _, _, _, _ in self?.sentMedia += media.count }
        let modal = try XCTUnwrap(LoomScreens.modal("media.preview_sender", context: chat.context, state: ["asMedia": false], native: native.merging(["interaction": chat]) { $1 }))
        modal.screen.libraries = modal.screen.libraries.map(libraries.merged)
        LoomScreens.present(modal, for: window)
        if let files = native["urls"] as? [URL] { waitUntil("the window has its files") { session("mediaCount", modal) == .int(files.count) } }
        return modal
    }

    private func makeGif(_ id: Int64) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [],
                          videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 5_000, attributes: [.Animated], alternativeRepresentations: [])
    }

    private func showsPackedFiles(_ view: LoomPlatformView) -> Bool {
        let file = fields((view as? any LoomPageView)?.value(of: "media"))
        guard file["name"] == .string("Telegram Archive.zip") else { return view.subviews.contains(where: showsPackedFiles) }
        return file["size"] != .int(0)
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
        try open(chat, ["urls": [pasted[0]]]).screen.handle("send", [false, "", .null, "enter"])
        waitUntil("the first picture is sent as a file") { sentMedia == 1 }
        let loading = try open(chat, ["appFile": makeGif(1)])
        XCTAssertTrue(AttachmentComposer.add([pasted[1]], toWindowOf: chat))
        (loading.screen.host() as AttachmentComposer?)?.close()
        try XCTUnwrap(AttachmentComposer(LoomScreenArguments(account: context, native: ["interaction": chat, "urls": [pasted[2]]]))).close()
        waitUntil("the two others are gone") { pasted.map { FileManager.default.fileExists(atPath: $0.path) } == [true, false, false] }
    }

    private final class Film: PlatformVideoMedia, PlatformVideoFrameReader, PlatformVideoFrameWriter {
        let frameCount = 1
        var frame: PlatformImage?
        func previewImage(path _: String, pathExtension _: String, maximumSize _: CGSize, seconds _: Double, openByteSource _: (() -> PlatformVideoByteSource?)?) -> PlatformImage? { nil }
        func makeFrameReader(path _: String, pathExtension _: String, targetFps _: Int, openByteSource _: (() -> PlatformVideoByteSource?)?) -> PlatformVideoFrameReader? { self }
        func makeFrameWriter(url: URL, size _: CGSize, fps _: Int, bitRate _: Int?, keyFrameInterval _: Int?) -> PlatformVideoFrameWriter? { FileManager.default.createFile(atPath: url.path, contents: Data([1])) ? self : nil }
        func image(fromSampleBuffer _: AnyObject) -> PlatformImage? { nil }
        func image(at _: Int) -> PlatformImage? { frame }
        func append(_ image: PlatformImage, atFrame _: Int) -> Bool {
            frame = image
            return true
        }
        func finish(frameCount _: Int) -> Bool { true }
        func cancel() {}
    }

    private final class Dots: LoomInkBackend {
        func image(of picture: LoomVectorPicture) -> LoomPixelImage? { nil }
        func image(of scene: LoomInkScene, width: Int, height: Int, space: LoomColorSpace?, over _: LoomPixelImage?) -> LoomPixelImage? {
            var drawing = LoomPictureDrawing(size: CGSize(width: width, height: height), space: space), elements = [scene.root]
            while let element = elements.popLast() {
                let start = element.style.pathData.split { "ML ".contains($0) }.compactMap { Double($0) }
                if start.count > 1 {
                    drawing.fill(CGRect(x: start[0] - 2, y: Double(height) - start[1] - 2, width: 4, height: 4), .init(red: 1, green: 0, blue: 0, alpha: 1))
                }
                elements += element.children
            }
            return drawing.image()
        }
    }

    private final class Clear: LoomViewSurface {
        let session: LoomLayoutSession
        var inputCaptureHint: String?
        init(_ request: LoomViewSurfaceRequest) {
            session = LoomLayoutSession(document: request.document, state: request.state, measurer: TextSystem(theme: .light), environment: request.environment, libraries: request.context.libraries, trust: request.trust)
        }

        func wear(_: LoomTheme) {}
        func snapshot(scale _: CGFloat) -> LoomPixelImage? { LoomPictureDrawing(size: session.runtime.root?.frame.size ?? .zero).image() }
    }

    func testADrawingOnACroppedAndTurnedPhotoIsSavedInItsPlaceAsAPictureAndAsAFilm() throws {
        let context = try start(), film = Film(), helpers = HeadlessIsolatedHelpers()
        let decoder = ImageDecodeClient.shared, hooks = PreviewSenderImageEditorHooks.shared
        defer {
            ImageDecodeClient.install(decoder)
            LoomView.makeSurface = nil
        }
        let service = IsolatedTransport(helper: .imageDecode, backend: helpers, limits: IsolatedHelper.imageDecodeLimits)
        let reply = ImageDecodeReply(width: 80, height: 40).withPixels(Data(repeating: 255, count: 12_800), width: 80, height: 40, preserveSourceColorSpace: true)
        helpers.handle("ImageDecodeService") { _, answer in answer(.message(reply.message)) }
        ImageDecodeClient.install(ImageDecodeClient { service })
        Platform.install(Platform.headless(pasteboard: pasteboard, filePanels: panels, videoMedia: film))
        LoomPictureBackends.current = Dots()
        LoomView.makeSurface = { Clear($0) }
        let photo = try file("photo.png"), size = CGSize(width: 80, height: 40)
        let chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        var scripted = hooks, requests: [PreviewSenderPaintRequest] = [], sent: TelegramMediaFile?
        scripted.paint = {
            requests.append($0)
            return nil
        }
        PreviewSenderImageEditorHooks.install(scripted)
        let original = try XCTUnwrap(LoomPictureDrawing(size: size).image())
        let stroke = EditImageDrawTouch(action: .draw, point: CGPoint(x: 25, y: 30), canvasSize: size, color: PlatformColor(red: 1, green: 0, blue: 0), width: 3)
        let sticker = EditImageCanvasEntity.Content.sticker(.init(image: original, baseSize: size, animation: .init(kind: .video, path: photo.path)))
        for entities in [[EditImageCanvasEntity(id: 1, content: sticker, position: .zero, referenceSize: size)], []] {
            let modal = try open(chat, ["urls": [photo]])
            chat.sendMedias = { media, _, _, _, _, _, _, _, _ in sent = media.first as? TelegramMediaFile }
            func draw() throws -> PreviewSenderPaintRequest {
                let earlier = requests.count
                modal.screen.handle("paint", [fields(session("rows", modal)?.asList?.first)["key"] ?? .null])
                waitUntil("the photo is asked for") { requests.count > earlier }
                return try XCTUnwrap(requests.last)
            }
            var edited = EditedImageData(originalUrl: photo, orientation: .right, paintings: [stroke], entities: entities)
            edited.selectedPixelRect = CGRect(x: 4, y: 8, width: 30, height: 60)
            let cropped = try draw()
            XCTAssertTrue(cropped.beginExport() && cropped.applyResult(photo, OpaqueEditedImageData(edited)))
            let canvas = try XCTUnwrap(hooks.paint(draw())?.screen.host() as EditImageCanvasSession?)
            XCTAssertEqual(canvas.image.size, CGSize(width: 40, height: 80))
            XCTAssertEqual(canvas.state.touches.first?.lines.map { [$0.x.rounded(), $0.y.rounded()] }, [[30, 55]])
            var isDone = false
            canvas.commitDone { isDone = $0 }
            waitUntil("the picture is ready") { isDone }
            settle()
            let kept: EditedImageData? = try draw().existingData?.unwrap()
            XCTAssertEqual(kept?.paintings.first?.lines.map { [$0.x.rounded(), $0.y.rounded()] }, [[25, 30]])
            XCTAssertEqual(kept?.selectedPixelRect, edited.selectedPixelRect)
            XCTAssertEqual(kept?.makeImage(original, interface: false).size, CGSize(width: 30, height: 60))
            modal.screen.handle("send", [false, "", .null, "enter"])
            waitUntil("the photo is sent") { sent != nil }
            let saved = try Data(contentsOf: URL(fileURLWithPath: XCTUnwrap((sent?.resource as? LocalFileReferenceMediaResource)?.localFilePath)))
            let frame = try XCTUnwrap(film.frame)
            let pixels = try [UInt8](XCTUnwrap(frame.pixels).premultipliedRGBA)
            let red = (0 ..< frame.width * frame.height).filter { pixels[$0 * 4 + 1] < 128 }.map { [$0 % frame.width, $0 / frame.width] }
            XCTAssertEqual([[frame.width, frame.height], red.first, red.last], [[30, 60], [24, 45], [27, 48]])
            XCTAssertEqual(saved, entities.isEmpty ? Platform.current.jpegData(try XCTUnwrap(frame.cgImage), quality: 0.83) : Data([1]))
            sent = nil
        }
    }

    func testAGifFromThePanelKeepsItsBytesBesideAnotherFile() throws {
        let context = try start(), box = context.account.postbox.mediaBox, film = Data((0 ..< 5_000).map { UInt8(truncatingIfNeeded: $0) })
        let note = try file("note.txt"), pasted = URL(fileURLWithPath: NSTemporaryDirectory() + "tg_image_4000000003.png"), files = FileManager.default
        box.encryptionKeyProvider = { EngineMediaBoxEncryptionKey(id: 7, key: Data(repeating: 5, count: 32)) }
        for isProtected in [true, false] {
            try Data([2]).write(to: pasted)
            box.encryptWrites = isProtected
            let id = Int64.random(in: 1 ... .max), gif = makeGif(id), resource = gif.resource
            box.storeResourceData(resource.id, data: film, synchronous: true)
            XCTAssertEqual(EngineMediaBoxContent.isProtected(path: try XCTUnwrap(box.completedResourcePath(resource))), isProtected)
            let chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
            let modal = try open(chat, ["appFile": gif])
            let view = try XCTUnwrap(modal.screen.platformView)
            XCTAssertTrue(AttachmentComposer.add([try file("first.txt")], toWindowOf: chat))
            XCTAssertTrue(AttachmentComposer.add([try file("second.txt")], toWindowOf: chat))
            waitUntil("the window takes more files") { view.dispatch("dropEntered", [.int(1)]) && view.runtime.value(of: "dropCount") == .int(1) }
            view.dispatch("dropped", [.list([.string(note.path), .string(pasted.path)])])
            let copies = { try files.contentsOfDirectory(atPath: NSTemporaryDirectory()).filter { $0.hasPrefix("tg_preview_\(id)_") } }
            waitUntil("the GIF is copied and the drop arrives") { (try? copies().count) == 1 && session("mediaCount", modal) == .int(5) }
            XCTAssertEqual(session("rows", modal)?.asList?.dropFirst().prefix(2).map { fields(fields($0)["attachment"])["fileName"] }, [.string("first.txt"), .string("second.txt")])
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
        try open(chat, ["appFile": gif]).screen.handle("send", [false, "", .null, "enter"])
        waitUntil("the GIF is handed on") { sent == 7 }
    }

    func testAFileAddedInTheSendWindowIsCheckedAsOneAttachedToTheChat() throws {
        let context = try start(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        let note = try file("note.txt"), large = try file("large.bin", Data(count: 11)), second = try file("second.txt", Data([2]))
        var refused: [Int64?] = []
        AppActions.register(.featureFileSizeLimitExceed) { _, size in size <= 10 }
        AppActions.register(.featureShowFileLimit) { _, size in refused.append(size) }
        defer {
            AppActions.unregister(.featureFileSizeLimitExceed)
            AppActions.unregister(.featureShowFileLimit)
        }
        let modal = try open(chat, ["urls": [note]])
        let view = try XCTUnwrap(modal.screen.platformView)
        let alert = LoomScreenModal(try LoomScreenController(.source("Rect()"), environment: environment))
        waitUntil("the window takes more files") { view.dispatch("dropEntered", [.int(1)]) && view.runtime.value(of: "dropCount") == .int(1) }
        XCTAssertTrue(LoomScreens.present(alert, for: window, style: .alert.animated(false)))
        view.dispatch("dropped", [.list([.string(large.path)])])
        view.dispatch("dropEntered", [.int(1)])
        alert.close()
        view.dispatch("dropped", [.list([.string(large.path)])])
        view.dispatch("dropEntered", [.int(3)])
        view.dispatch("dropped", [.list([.string(large.path), .string(note.path + ".gone"), .string(second.path)])])
        waitUntil("the dropped files arrive") { session("mediaCount", modal) != .int(1) }
        XCTAssertEqual(session("mediaCount", modal), .int(2))
        XCTAssertEqual(refused, [11], "Only the drop that began and ended outside the alert reaches file validation")
        XCTAssertTrue(AttachmentComposer.add([large], toWindowOf: chat))
        XCTAssertEqual([nil, modal].map { AttachmentComposer.hasPreviewSenderModal(above: $0) }, [true, false])
        waitUntil("files of an earlier paste join the window") { session("mediaCount", modal) == .int(3) }
    }

    func testTheSendWindowAsksBeforeDroppingFilesGatheredInIt() throws {
        let context = try start(), first = try file("first.txt"), second = try file("second.txt", Data([2]))
        let chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        let modal = try open(chat, ["urls": [first]])
        XCTAssertEqual(session("hasChanges", modal), .bool(false))
        for (file, isNew) in [(second, true), (first, false)] {
            let old = try XCTUnwrap(fields(session("rows", modal)?.asList?.first)["key"])
            panels.answer = file
            modal.screen.handle("editPicked", [["key": old, "action": "replace"]])
            waitUntil("\(file.lastPathComponent) takes the place, closing loses it: \(isNew)") { fields(session("rows", modal)?.asList?.first)["key"] != old && session("hasChanges", modal) == .bool(isNew) }
        }
        XCTAssertTrue(AttachmentComposer.add([second], toWindowOf: chat))
        waitUntil("the second file joins the window, closing would lose it") { session("mediaCount", modal) == .int(2) && session("hasChanges", modal) == .bool(true) }
        func keys() -> [Value] { session("rows", modal)?.asList?.compactMap { fields($0)["key"] } ?? [] }
        waitUntil("both files have a row") { keys().count == 2 }
        let kept = try XCTUnwrap(keys().first), removed = try XCTUnwrap(keys().last)
        modal.screen.handle("delete", [removed])
        XCTAssertTrue(AttachmentComposer.add([second], toWindowOf: chat))
        modal.screen.handle("delete", [removed])
        waitUntil("the second file, removed, pasted back and removed again, leaves the window") { keys() == [kept] && session("mediaCount", modal) == .int(1) }
    }

    func testTheSendWindowKeepsTheFilesTheChatNoLongerTakes() throws {
        let context = try start(), note = try file("note.txt"), id = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(5))
        let chat = ChatInteraction(chatLocation: .peer(id), context: context)
        let modal = try open(chat, ["urls": [note]])
        for (membership, answers) in [(TelegramGroupMembership.Removed, [0, 1]), (.Member, [1, 1])] {
            chat.update { $0.updatingHeader { $0.peer = TelegramGroup(id: id, title: "Group", photo: [], participantCount: 3, role: .member, membership: membership, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0) } }
            modal.screen.handle("send", [false, "", .null, "enter"])
            waitUntil("the window answers a \(membership)") { [self.sentMedia, self.toasts.count] == answers }
        }
    }

    func testTheSendWindowStaysWhenItsFileWasDeleted() throws {
        let context = try start(), note = try file("note.txt")
        let modal = try open(ChatInteraction(chatLocation: .peer(context.peerId), context: context), ["urls": [note]])
        var shown = ""
        LoomAsk.presentProvider = { _, spec, _, _, _, _, _, _ in shown = "\(spec)" }
        try FileManager.default.removeItem(at: note)
        modal.screen.handle("send", [false, "", .null, "enter"])
        waitUntil("the window names the file") { shown.contains("note.txt") }
        try Data([1, 2]).write(to: note)
        shown = ""
        modal.screen.handle("send", [false, "", .null, "enter"])
        waitUntil("the window names a file that changed") { shown.contains("note.txt") }
        let look = FileChecks.look, answer = DispatchSemaphore(value: 0)
        defer { FileChecks.look = look }
        FileChecks.look = { url in
            answer.wait()
            return look(url)
        }
        try Data([1]).write(to: note)
        modal.screen.handle("send", [false, "", .null, "enter"])
        waitUntil("the window waits for the file") { session("pendingRenderSend", modal) == .bool(true) }
        XCTAssertEqual(sentMedia, 0)
        answer.signal()
        waitUntil("the file is sent") { sentMedia == 1 }
    }

    func testTheSendWindowSendsAVideoThatIsStillRendering() throws {
        let context = try start(), video = try file("clip.mp4")
        PendingVideoRenders.shared.add(path: video.path, info: PendingVideoRenderInfo(duration: 1, dimensions: CGSize(width: 16, height: 16), hasAudio: false, frame: { nil }), rendering: .never())
        defer { PendingVideoRenders.shared.cancel(path: video.path) }
        let chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        _ = chat.appendText("caption")
        var modal: LoomScreenModal? = try open(chat, ["urls": [video]])
        var caption: String?
        chat.sendMedias = { _, input, _, _, _, _, _, _, _ in caption = input.inputText }
        try FileManager.default.removeItem(at: video)
        modal?.screen.handle("send", [false, "", .null, "enter"])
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

    func testAnEditedVideoOutlivesEveryPressAfterSendAndGoesInAZip() throws {
        let context = try start(), usual = PreviewSenderImageEditorHooks.shared
        setMimeTypesFileURL(URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../Resources/data/mime-types.txt").standardized)
        defer { setMimeTypesFileURL(nil) }
        let archive = Value.string("archive")
        for (isZip, last, choice) in [(false, "optionPicked", archive), (false, "delete", nil), (true, nil, nil)] as [(Bool, String?, Value?)] {
            let video = try file("clip.mp4"), film = try file("cut.mp4"), note = try file("note.txt")
            let info = PendingVideoRenderInfo(duration: 1, dimensions: CGSize(width: 16, height: 16), hasAudio: false, frame: { nil })
            PendingVideoRenders.shared.add(path: film.path, info: info, rendering: isZip ? .single(.completed(true)) : .never())
            defer { PendingVideoRenders.shared.cancel(path: film.path) }
            var hooks = usual
            hooks.editVideo = { _, _, _, _, _, apply in
                apply(film, "cut")
                return .single(nil)
            }
            PreviewSenderImageEditorHooks.install(hooks)
            let chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context), earlier = sentMedia
            var modal: LoomScreenModal? = try open(chat, ["urls": [video, note]])
            func press(_ event: String, _ choice: Value? = nil) {
                guard let file = fields(session("rows", modal)?.asList?.first)["key"] else { return XCTFail("no file in the window") }
                modal?.screen.handle(event, [choice ?? file])
            }
            waitUntil("the window shows the file") { session("ready", modal) == .bool(true) }
            press("edit")
            if isZip { press("optionPicked", archive) }
            waitUntil("the window is ready") { session("ready", modal) == .bool(true) && session("mode", modal) == (isZip ? archive : .string("file")) }
            waitUntil("the ZIP is packed") { !isZip || window.contentView.map(showsPackedFiles) == true }
            modal?.screen.handle("send", [false, "", .null, "enter"])
            waitUntil("the film is handed on") { sentMedia == earlier + (isZip ? 1 : 2) }
            if let last { press(last, choice) }
            weak var closed = modal
            modal = nil
            waitUntil("the window is gone") {
                LoomHostMotion.advance(to: LoomHostMotion.now())
                return closed == nil
            }
            XCTAssertEqual(FileManager.default.fileExists(atPath: film.path), !isZip, last ?? "sent as a ZIP")
        }
    }

    func testAVideoIsReadInTheBackgroundAndItsEditorDoesNotOpenAfterSend() throws {
        watch("app.date_picker", asModal: true)
        let context = try start(), video = try file("clip.mp4"), usual = PreviewSenderImageEditorHooks.shared, agent = ChatAgentHooks.transformInAccount
        setMimeTypesFileURL(URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../Resources/data/mime-types.txt").standardized)
        defer { setMimeTypesFileURL(nil) }
        defer { ChatAgentHooks.transformInAccount = agent }
        var isAgentAsked = false
        ChatAgentHooks.transformInAccount = { _, _, _, _ in .never() |> beforeStarted { isAgentAsked = true } }
        for (schedule, caption) in [(nil, ""), ("", "for the agent"), ("pick", ""), ("", "")] as [(String?, String)] {
            let films = StandInFilms(), isAsked = DispatchSemaphore(value: 0), isSent = schedule == "" && caption.isEmpty
            films.film = { _ in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(isAsked.wait(timeout: .now() + 10), .success)
                isAsked.signal()
                return nil
            }
            Platform.install(Platform.headless(pasteboard: pasteboard, filePanels: panels, films: films.films))
            var hooks = usual, isMade = false
            hooks.editVideo = { usual.editVideo($0, $1, $2, $3, $4, $5) |> afterNext { isMade = $0 != nil } }
            PreviewSenderImageEditorHooks.install(hooks)
            let chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
            chat.update { $0.updatingHeader { $0.peer = wiringUser(context.peerId, "Me") } }
            _ = chat.appendText(caption)
            let modal = try open(chat, ["urls": [video]]), view = try XCTUnwrap(modal.screen.platformView)
            waitUntil("the window shows the file") { session("ready", modal) == .bool(true) }
            view.dispatch("edit", [try XCTUnwrap(fields(session("rows", modal)?.asList?.first)["key"])])
            if let schedule {
                view.dispatch("send", [false, .string(schedule), .null, "enter"])
                waitUntil("Send goes on") { schedule == "pick" ? OpenedScreen.opened.last?.id == "app.date_picker" : isSent ? sentMedia == 2 : isAgentAsked }
            }
            isAsked.signal()
            waitUntil("the editor is made") { isMade || isSent }
            XCTAssertEqual(LoomModals.controllers(in: window).contains { ($0 as? LoomScreenModal)?.screen.screenId == "media.video_editor" }, schedule == nil)
            XCTAssertEqual(sentMedia, isSent ? 2 : 0)
            if schedule == "pick" {
                let select: (Date, Int32?) -> Void = try XCTUnwrap(OpenedScreen.opened.last?.native("selected"))
                select(Date(timeIntervalSinceNow: 3600), nil)
                waitUntil("the video goes at that date") { sentMedia == 1 }
            }
            LoomModals.closeAll(in: window)
            settle()
            XCTAssertEqual(isMade, !isSent)
        }
    }

    func testThePhotoEditorIsConnectedAndHasItsStickers() throws {
        let context = try start(), photo = URL(fileURLWithPath: "/photo.jpg"), edited = OpaqueEditedImageData(EditedImageData(originalUrl: photo))
        XCTAssertEqual(PreviewSenderImageEditorHooks.shared.originalUrl(edited), photo)
        XCTAssertNotNil(AppActions.perform(.imageCanvasMakeStickerPicker, context, false) ?? nil)
        let panel = EntertainmentPanel.screen(context: context, mode: .stories, presentation: darkAppearance), emoji = LoomScreens.controller("entertainment.emojies", context: context, native: ["presentation": darkAppearance])
        XCTAssertEqual(((EntertainmentPanel.binding(panel)?.pages ?? []) + [panel, emoji].map { $0 as? LoomScreenController }).map { $0?.presentationOverride === darkAppearance }, Array(repeating: true, count: 5))
    }
}
