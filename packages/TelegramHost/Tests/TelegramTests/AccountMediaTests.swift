import AccountTestSupport
import ApiCredentials
import AppAnalytics
@testable import AppWiring
@testable import AvatarEditorUI
import ChatCore
import ChatHistoryModel
@testable import ChatListUI
import ChatModeTypes
@testable import ChatUI
import ColorPalette
@testable import FeatureNavigation
@testable import FeatureScreensUI
import Foundation
import HiddenChats
import ImageDecodeXPC
import InAppSettings
@testable import InputDataUI
import IsolatedProcess
import Localization
import LockdownMode
import LoomAssetHelperServer
import LoomCompiler
import LoomCompilerServer
import LoomCompilerXPC
import LoomApp; import LoomCore
import LoomNavigation
import LoomPlugins
import LoomSignalBridge
import LoomTelegramAPI
import LoomTelegram
import LoomUI
@testable import LottiePlayer
import MediaRecorder
import ModelPreviewGLTF
import PlatformServices
import SwiftSignalKit
import TelegramContext
@_spi(Testing) import TelegramCore
import TelegramEngineBackend
import TelegramHelpers
import TelegramMedia
import TelegramMediaImages
import TelegramMediaResources
import TelegramScreenBackend
@testable import TelegramStart
import TelegramTheme
import TelegramUtils
import ThemeTestSupport
import XCTest

final class RequestedSendWindow: LoomBoundLibrary {
    static var chat: ChatInteraction?

    init?(_ arguments: LoomScreenArguments) {
        Self.chat = arguments.native("interaction")
        return nil
    }
}

final class HiddenSpace: HiddenChatsSpaceSlot {
    let index = 0, directory: URL
    private var files: [String: Data] = [:]

    init(directory: URL = FileManager.default.temporaryDirectory) { self.directory = directory }
    func readPaddedSealedFile(name: String, label: String) -> Data? { files[name] }
    func writePaddedSealedFile(_ data: Data, name: String, label: String) { files[name] = data }
    func scrubFile(name: String) { files[name] = nil }
}

final class AccountMediaTests: XCTestCase {
    private final class OpenedChat: LoomPageContent, ChatPane {
        let openChat: any ChatInteractionProtocol, chatLocation: ChatLocation, mode = ChatMode.history

        init(_ chat: ChatInteraction) { (openChat, chatLocation) = (chat, chat.chatLocation) }
        func pageLoaded() {}
        func inheritAnalyticsContext(_ context: AnalyticsContext) {}
    }

    enum Outcome<Value> {
        case value(Value), ended, waiting

        var value: Value? {
            guard case let .value(value) = self else { return nil }
            return value
        }
    }

    private static let files = FileManager.default
    private static let folder = files.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
    private static let root = folder.appendingPathComponent("root"), temporaryFolder = root.appendingPathComponent("temp/app")
    private static let leftFilm = temporaryFolder.appendingPathComponent("temp-1/0/40.mp4"), note = root.appendingPathComponent("temp/note.txt")
    private static let earlierPictures = ["accounts-metadata/media/earlier", "\(ApiEnvironment.prefix)/Wallpapers/earlier.png"].map { root.appendingPathComponent($0) }
    private static let ownCopies = URL(fileURLWithPath: EngineMediaBoxPlaintextLeaseStore.shared.processDirectory), copies = ownCopies.deletingLastPathComponent()
    private static let copiesOfACrash = copies.appendingPathComponent("2147483647-1"), copiesOfARunningProcess = copies.appendingPathComponent("0" + ownCopies.lastPathComponent)
    private static let leftExport = root.appendingPathComponent("\(ApiEnvironment.prefix)/ExportStaging.noindex/staging-\(UUID().uuidString)")
    private static var dataOfAWidget: String { account.basePath + "/widget-storage/7_0_1.json" }
    private static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    private static let film = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../tools/tests/video-playback/fixtures/h264.mp4").standardizedFileURL
    private static let sticker = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../Resources/tgs/menu_apps.tgs").standardizedFileURL
    private static let photo = compressImageToJPEG(LoomPixelImage(width: 64, height: 36, bytesPerRow: 256, pixels: .init(repeating: 255, count: 256 * 36))!, quality: 0.9)!
    private static let gif = Data(base64Encoded: "R0lGODlhBgADAIIAAAAAAP8AAAD/AAAA/////wAAAAAAAAAAACH5BAUCAAAALAAAAAAGAAMAAAMMGBGBEREYEYERERiRACH5BAUDAAAALAEAAQACAAEAAAMCKJIAIfkECQAAAAAsAwAAAAMAAgAAAwU4M4MwCQAh+QQNAQAAACwAAAIABgABAAADBUhEhEQJACH5BAUFAAAALAUAAAABAAIAAAMCSJQAIfkEBQoAAAAsAAAAAAYAAwAAAwwIAIAAMAgAgAAACJAAOw==")!
    private static let photoId = LocalFileMediaResource(fileId: 9_001)
    private static let oldFrames = "old-" + UUID().uuidString, newFrames = "new-" + UUID().uuidString
    private static var framesBeforeTheStart = 0
    static let friend = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_770_002))
    private static let subscriptions = DisposableSet()
    static var account: Account!, shared: StartShared!
    private static var usual: PlatformServicing!, logger: Logger!, settingsWereReady = false, usualDelay = EngineRawMediaBox.migrationDelay, problem = "the account is not open"

    private var contexts: [StartContext] = []
    private var box: EngineRawMediaBox { Self.account.postbox.mediaBox }

    func testQRStudioOpensWithTemporaryContactWhenPrivacyDoesNotArrive() {
        let engine = TelegramEngine(account: Self.account)
        let targets = [Signal<AccountPrivacySettings?, NoError>.never(), .single(nil)].map { LoomShareArtwork.target(engine, Self.account.peerId, $0) }
        XCTAssertEqual(Self.outcome(combineLatest(targets) |> map { $0.map { $0?.1 ?? false } }, 8).value, [true, true])
    }

    override class func setUp() {
        usual = Platform.current
        Platform.install(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: programs), capturePermissions: HeadlessCapturePermissions(statuses: [.audio: .granted]), films: StartFilms.make()))
        EngineRawMediaBox.migrationDelay = 0
        #if os(Windows)
        _putenv_s("TG_OFFLINE_SEED_MESSAGES", "1")
        defer { _putenv_s("TG_OFFLINE_SEED_MESSAGES", "") }
        #else
        setenv("TG_OFFLINE_SEED_MESSAGES", "1", 1)
        defer { unsetenv("TG_OFFLINE_SEED_MESSAGES") }
        #endif
        do {
            let left = [leftFilm, note, leftExport.appendingPathComponent(".lock"), copiesOfACrash.appendingPathComponent("1/opened.txt"), copiesOfARunningProcess.appendingPathComponent("1/opened.txt")]
            for (file, bytes) in left.map({ ($0, Data("left".utf8)) }) + (earlierPictures + [folder.appendingPathComponent("photo.jpg")]).map({ ($0, photo) }) {
                try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: file)
            }
            ApiEnvironment.ownFolder = root
            for name in [oldFrames, newFrames] { frameCache(name) }
            framesBeforeTheStart = frames(oldFrames).count
            for file in frames(oldFrames) { try files.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -30 * 24 * 60 * 60)], ofItemAtPath: file.path) }
            let opened = try StartFolder(root, warn: { _ in })
            try storeSpeechModels()
            (shared, logger) = (StartAccounts.open(opened, encryption: try XCTUnwrap(opened.encryption), usesTestServers: false), Logger.shared)
            let nowhere = ProxyServerSettings(host: "127.0.0.1", port: 9, connection: .socks5(username: nil, password: nil))
            _ = outcome(updateProxySettingsInteractively(accountManager: shared.accountManager) { _ in ProxySettings(enabled: true, servers: [nowhere], activeServer: nowhere, useForCalls: false) })
            settingsWereReady = shared.accountManager.mediaBox.isEncryptionConfigured
            let accounts = shared.openAccounts!
            subscriptions.add(accounts.signIns.start(next: { request in
                if let account = request?.account { OfflineAccountSeed.run(folder.path, account: account, accounts: accounts, accountManager: shared.accountManager, folder: folder.path) }
            }))
            subscriptions.add((accounts.states |> deliverOnMainQueue).start(next: { account = account ?? $0.primary }))
            accounts.start()
            _ = wait { account != nil }
            try files.createDirectory(atPath: account.basePath + "/widget-storage", withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: URL(fileURLWithPath: dataOfAWidget))
        } catch {
            problem = "\(error)"
        }
    }

    override class func tearDown() {
        subscriptions.dispose()
        ApiEnvironment.ownFolder = nil
        if let usual { Platform.install(usual) }
        EngineRawMediaBox.migrationDelay = usualDelay
        temporaryMediaFolder = NSTemporaryDirectory()
        for item in [folder, copiesOfACrash, copiesOfARunningProcess] + frames(oldFrames) + frames(newFrames) { try? files.removeItem(at: item) }
    }

    override func setUpWithError() throws { _ = try XCTUnwrap(Self.account, Self.problem) }

    private static func frameCache(_ name: String) {
        _ = prepareLottieFrameCacheDirectory()
        let dir = ApiEnvironment.containerURL!.appendingPathComponent("lottie-animations")
        for suffix in ["-map", "-data"] {
            try? Data().write(to: dir.appendingPathComponent("\(name)-v74-raw-bs256-lt3600\(suffix)"))
        }
    }

    private static func frames(_ name: String) -> [URL] {
        let folder = ApiEnvironment.containerURL?.appendingPathComponent("lottie-animations")
        return folder.flatMap { try? files.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) }?.filter { $0.lastPathComponent.hasPrefix(name) } ?? []
    }

    static func outcome<Value, Failure>(_ signal: Signal<Value, Failure>, _ seconds: Double = 60) -> Outcome<Value> {
        var outcome = Outcome<Value>.waiting, hasEnded = false
        let subscription = (signal |> take(1) |> deliverOnMainQueue).start(next: { outcome = .value($0) }, error: { _ in hasEnded = true }, completed: { hasEnded = true })
        defer { subscription.dispose() }
        _ = wait(seconds) { hasEnded }
        if hasEnded, outcome.value == nil { outcome = .ended }
        return outcome
    }

    static func file(_ name: String, _ resource: TelegramMediaResource, _ type: String) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: .random(in: 1 ... .max)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                          mimeType: type, size: nil, attributes: [.FileName(fileName: name)], alternativeRepresentations: [])
    }

    static func send(_ name: String, _ resource: TelegramMediaResource, _ type: String) -> Signal<[EngineMessage.Id?], NoError> {
        enqueueMessages(account: account, peerId: friend, messages: [.message(text: name, attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file(name, resource, type)), threadId: nil, replyToMessageId: nil, replyToStoryId: nil,
                                                                              localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])])
    }

    func message(_ name: String, in chat: EnginePeer.Id = AccountMediaTests.friend) -> EngineRawMessage? {
        Self.outcome(TelegramEngine(account: Self.account).withStoredData { data -> EngineRawMessage? in
            var found: EngineRawMessage?
            data.scanMessages(peerId: chat, namespace: Namespaces.Message.Local) { message in
                if message.text == name { found = message }
                return found == nil
            }
            return found
        }).value ?? nil
    }

    private func sent(_ name: String, _ resource: TelegramMediaResource, _ type: String, untilItFails: Bool = false) throws -> (file: TelegramMediaFile, hasFailed: Bool) {
        _ = Self.outcome(Self.send(name, resource, type))
        var last: EngineRawMessage?
        _ = Self.wait {
            last = self.message(name)
            return last?.flags.contains(.Failed) == true || !untilItFails && (last?.media.first as? TelegramMediaFile)?.size != nil
        }
        let message = try XCTUnwrap(last)
        _ = Self.outcome(TelegramEngine(account: Self.account).messages.deleteLocalMessages(ids: [message.id]))
        return (try XCTUnwrap(message.media.first as? TelegramMediaFile), message.flags.contains(.Failed))
    }

    private func read(_ resource: EngineRawMediaResource, _ seconds: Double = 60) -> Outcome<Data> {
        let box = box
        return Self.outcome(Signal<Data, EngineFetchResourceError> { subscriber in
            let data = (box.resourceData(resource) |> filter { $0.complete }).start(next: { subscriber.putNext($0.read() ?? Data()) })
            let fetch = box.fetchedResource(resource, parameters: nil).start(error: subscriber.putError)
            return ActionDisposable { fetch.dispose(); data.dispose() }
        }, seconds)
    }

    private func size(ofPicture data: Data?) -> CGSize? {
        guard let data else { return nil }
        return Self.outcome(Signal<CGSize?, NoError> { subscriber in
            isolatedImage(data: data) { image in
                subscriber.putNext(image.map { CGSize(width: $0.width, height: $0.height) })
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }).value ?? nil
    }

    private func picture(_ representation: EngineRawCachedMediaResourceRepresentation, of resource: EngineRawMediaResource) -> CGSize? {
        size(ofPicture: Self.outcome(box.cachedResourceRepresentation(resource, representation: representation, complete: true)).value?.read())
    }

    func needs(_ helpers: String...) throws {
        for helper in helpers { try XCTSkipIf(IsolatedHelper(name: helper, operations: []).program(in: Self.programs) == nil, "needs \(helper)") }
    }

    private func checksum(_ data: Data) -> Data {
        let sum = ~data.reduce(UInt32.max) { sum, byte in (0 ..< 8).reduce(sum ^ UInt32(byte)) { value, _ in value >> 1 ^ (value & 1) * 0xEDB8_8320 } }
        return Data((0 ..< 4).map { UInt8(truncatingIfNeeded: sum >> ($0 * 8)) })
    }

    private func temporary(_ name: String) -> [String] { ((try? Self.files.contentsOfDirectory(atPath: temporaryMediaFolder)) ?? []).filter { $0.contains(name) } }

    func testAFolderThatHeldOtherFilesIsNeverErased() { XCTAssertFalse(StartFolder.isOwn(Self.root)) }

    func testAFixedFirstRunNeverSetsTheLineHeightOfALargerText() throws {
        let context = started(), parent = try XCTUnwrap(Self.outcome(Self.account.postbox.transaction { $0.getMessage(EngineMessage.Id(peerId: Self.friend, namespace: Namespaces.Message.Cloud, id: 2)) }).value ?? nil), look = theme.chat.bubble(true, true), chat = ChatInteraction(chatLocation: .peer(Self.friend), context: context), large = theme.withUpdatedFontSize(18)
        let preview = WPLayout.previewSpans(site: "Site", title: "Title", separatesBody: false, body: nil, entities: [], parent: parent, context: context, chatInteraction: chat, fontSize: 18, presentation: WPLayoutPresentation(text: look.text, activity: .init(main: look.link), link: look.link, selectText: look.selectText, renderType: .bubble, pattern: nil), parsing: nil, dotInMention: false)
        for lines in try [preview, ChatCompactPollCard.explanationSpans(.init(text: "Why", entities: []), message: parent, context: context, interaction: chat, presentation: large, activity: .init(main: look.link), isIncoming: true, isBubbled: true).text, XCTUnwrap(ChatCompactAdCard.source(EngineMessage(parent.withUpdatedText("Text").withUpdatedMedia([]).withUpdatedAttributes([AdMessageAttribute(opaqueId: Data(), messageType: .sponsored, url: "", buttonText: "Open", sponsorInfo: nil, additionalInfo: nil, canReport: false, hasContentMedia: false, minDisplayDuration: nil, maxDisplayDuration: nil)])), interaction: chat, presentation: large, isBubbled: true)).text].map({ $0.paragraph.layout(width: 300).lines }) { XCTAssertGreaterThan(lines[1].frame.minY - lines[0].frame.minY, 18) }
    }

    func testEveryChatOfTheSampleTakesAMessage() throws {
        let peers = try XCTUnwrap(Self.outcome(Self.account.postbox.transaction { transaction in transaction.chatListGetAllPeerIds().compactMap(transaction.getPeer) }).value)
        XCTAssertTrue(peers.contains { $0.id == Self.friend })
        XCTAssertTrue(peers.contains { $0 is TelegramChannel })
        for peer in peers { XCTAssertNotNil(PeerReference(peer), peer.debugDisplayTitle) }
    }

    func testTheMessageGroupOfTheSampleHasEveryKindOfMessage() throws {
        let group = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(7_770_300))
        let lab = try XCTUnwrap(Self.outcome(Self.account.postbox.transaction { transaction in
            (1 ... 22).compactMap { transaction.getMessage(EngineMessage.Id(peerId: group, namespace: Namespaces.Message.Cloud, id: $0)) }
        }).value)
        XCTAssertEqual(lab.count, 21)
        let marked = lab.flatMap { message in (message.textEntitiesAttribute?.entities ?? []).map { (message.text as NSString).substring(with: NSRange(location: $0.range.lowerBound, length: $0.range.count)) } }
        XCTAssertEqual(marked, ["Bold", "italic", "struck", "under", "mono", "secret word", "https://example.org", "our page", "lab@example.org", "+1 555 0100", "@alice_lab", "#samples", lab[2].text,
                                (1 ... 6).map { "Line \($0) of a long quote" }.joined(separator: "\n"), "tomorrow at noon", "Bob", "https://example.org/rig"])
        XCTAssertEqual(lab.filter { $0.groupingKey != nil }.count, 3)
        XCTAssertEqual(lab.filter { $0.tags.contains(.pinned) }.map(\.text), ["The first pinned note about the samples", "The second pinned note about the rig"])
        XCTAssertEqual(lab.filter { message in message.attributes.contains { $0 is ReactionsMessageAttribute } }.count, 2)
        XCTAssertEqual(lab.compactMap { message in message.attributes.compactMap { ($0 as? ReplyMessageAttribute)?.messageId }.first.flatMap { message.associatedMessages[$0]?.text } },
                       [lab[1].text, "The second pinned note about the rig", "The first pinned note about the samples"])
        let media = lab.flatMap(\.media)
        XCTAssertEqual([media.filter { $0 is TelegramMediaPoll }.count, media.filter { $0 is TelegramMediaMap }.count, media.filter { $0 is TelegramMediaWebpage }.count, media.filter { $0 is TelegramMediaTodo }.count], [2, 1, 1, 1])
    }

    func testMediaThatWaitsToBeSentIsKnownAgainAfterItWasStored() throws {
        let path = Self.film.path, resources = [LocalFileVideoMediaResource(randomId: 1, path: path), LocalFileGifMediaResource(randomId: 1, path: path), LocalFileArchiveMediaResource(randomId: 1, path: path)] as [TelegramMediaResource]
        for resource in resources {
            let encoder = EnginePostboxEncoder()
            encoder.encodeRootObject(Self.file("stored", resource, "video/mp4"))
            let stored = try XCTUnwrap(EnginePostboxDecoder(buffer: encoder.makeReadBufferAndReset()).decodeRootObject() as? TelegramMediaFile).resource
            XCTAssertTrue(type(of: stored) == type(of: resource) && stored.isEqual(to: resource), "\(type(of: resource))")
        }
    }

    func testAFilmIsReadAgainAfterItsCopyWasRemoved() throws {
        let film = LocalFileVideoMediaResource(randomId: 19, path: Self.film.path), bytes = try Data(contentsOf: Self.film)
        XCTAssertEqual(read(film).value, bytes)
        _ = Self.outcome(box.removeCachedResources([film.id]))
        XCTAssertNil(box.completedResourcePath(film))
        XCTAssertEqual(read(film).value, bytes)
    }

    private static func noise() -> Data {
        Data((0 ..< 65536).map { _ in UInt8.random(in: 0 ... 255) })
    }

    private func filledFolder(_ name: String, copies: Int = 1, of bytes: Data = Data("text".utf8)) throws -> URL {
        let folder = name.hasPrefix("tg_temp_archive_") ? Self.files.temporaryDirectory.appendingPathComponent("\(name)_\(UInt64.random(in: 0 ... .max))") : Self.folder.appendingPathComponent(name)
        if name.hasPrefix("tg_temp_archive_") { addTeardownBlock { try? Self.files.removeItem(at: folder) } }
        try Self.files.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0 ..< copies { try bytes.write(to: folder.appendingPathComponent(index == 0 ? "file" : "file\(index)")) }
        return folder
    }

    private func deleteQueued(_ ids: [EngineMessage.Id]) { _ = Self.outcome(Self.account.postbox.transaction { $0.deleteMessages(ids, forEachMedia: nil) }) }
    private func marks(_ folder: URL) -> [String] {
        (PlatformFiles.entries(folder.deletingLastPathComponent()) ?? []).filter { $0.hasPrefix(folder.lastPathComponent + ".") && $0.hasSuffix(".queued") }
    }

    func testAZipWithoutAWritableNoteIsStoredBeforeQueueing() throws {
        let folder = try filledFolder("tg_temp_archive_33"), archive = LocalFileArchiveMediaResource(randomId: 33, path: folder.path, isStagingDirectory: true)
        XCTAssertTrue(archive.matchesStagingDirectory(bind: true))
        let note = try XCTUnwrap(ArchiveTicket.note(archive, owner: ArchiveTicket.owner(Self.account), peer: Self.friend, message: nil))
        try Self.files.createDirectory(at: note, withIntermediateDirectories: false)
        defer { try? Self.files.removeItem(at: note) }
        let result = Sender.enqueue(media: [Self.file("Unmarked.zip", archive, "application/zip")], caption: ChatTextInputState(inputText: "Unmarked.zip"), context: showAccount(), peerId: Self.friend, replyId: nil, threadId: nil)
        let id = try XCTUnwrap(Self.outcome(result).value?.first ?? nil)
        XCTAssertNotNil(box.completedResourcePath(archive))
        XCTAssertFalse(Self.files.fileExists(atPath: folder.path))
        deleteQueued([id])
    }

    func testAZipCancelledWhileItIsPackedIsNotStoredAndItsFolderIsNoLongerKept() throws {
        let context = showAccount(), folder = try filledFolder("tg_temp_archive_24", copies: 400, of: Self.noise())
        let archive = LocalFileArchiveMediaResource(randomId: 24, path: folder.path, isStagingDirectory: true), zip = Self.file("Large.zip", archive, "application/zip")
        XCTAssertTrue(archive.matchesStagingDirectory(bind: true), "the send window does this before a ZIP can be sent")
        let sent = [Self.friend, Self.account.peerId].compactMap { Self.outcome(Sender.enqueue(media: [zip], caption: ChatTextInputState(inputText: "Large.zip"), context: context, peerId: $0, replyId: nil, threadId: nil)).value?.first ?? nil }
        guard sent.count == 2 else { return XCTFail("Both messages must be queued") }
        XCTAssertTrue(Self.wait { self.marks(folder).count == 2 })
        for (message, left) in [(sent[0], 1), (sent[1], 0)] {
            deleteQueued([message])
            XCTAssertTrue(Self.wait { self.marks(folder).count == left })
            XCTAssertTrue(archive.matchesStagingDirectory())
        }
        _ = try waitForArchive(archive)
        XCTAssertNil(box.completedResourcePath(archive))
        XCTAssertTrue(Self.files.fileExists(atPath: folder.path))
    }

    func testAZipSentAgainWhileItIsPackedKeepsItsFolderUntilItIsStored() throws {
        let context = showAccount(), folder = try filledFolder("tg_temp_archive_26", copies: 400, of: Self.noise())
        let archive = LocalFileArchiveMediaResource(randomId: 26, path: folder.path, isStagingDirectory: true)
        XCTAssertTrue(archive.matchesStagingDirectory(bind: true), "the send window does this before a ZIP can be sent")
        let zip = EnqueueMessage.message(text: "Again.zip", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: Self.file("Again.zip", archive, "application/zip")), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        let sending = Sender.enqueue(messages: [zip], context: context, peerId: Self.friend)
        func expected(_ id: EngineMessage.Id?) -> [String] {
            ArchiveTicket.note(archive, owner: ArchiveTicket.owner(Self.account), peer: Self.friend, message: id).map { [$0.lastPathComponent] } ?? []
        }
        let id = try XCTUnwrap(Self.outcome(sending).value?.first ?? nil)
        XCTAssertTrue(Self.wait { self.marks(folder) == expected(id) && !expected(id).isEmpty })
        _ = Self.outcome(resendMessages(account: Self.account, messageIds: [id]))
        let resent = try XCTUnwrap(message("Again.zip"))
        XCTAssertTrue(Self.wait { self.marks(folder) == expected(resent.id) && !expected(resent.id).isEmpty })
        XCTAssertNil(box.completedResourcePath(archive))
        XCTAssertTrue(Self.wait(60) { self.marks(folder).isEmpty })
        XCTAssertNotNil(box.completedResourcePath(archive))
        deleteQueued([resent.id])
    }

    func testTheNextStartStoresTheZipOfAWaitingMessageAndForgetsTheOneOfADeletedMessage() throws {
        let ahead = LocalFileReferenceMediaResource(localFilePath: try filledFolder("ahead").appendingPathComponent("file").path, randomId: 30, size: 4)
        let first = try XCTUnwrap(Self.outcome(Self.send("ahead.txt", ahead, "text/plain")).value?.first ?? nil)
        defer { deleteQueued([first]) }
        let old = LocalFileArchiveMediaResource(randomId: 31, path: try filledFolder("tg_temp_archive_31").path, isStagingDirectory: true)
        let new = LocalFileArchiveMediaResource(randomId: 32, path: try filledFolder("tg_temp_archive_32").path, isStagingDirectory: true)
        XCTAssertTrue(old.matchesStagingDirectory(bind: true) && new.matchesStagingDirectory(bind: true))
        _ = Self.outcome(Self.send("Changed.zip", old, "application/zip"))
        let waiting = try XCTUnwrap(message("Changed.zip"))
        let oldNote = try XCTUnwrap(ArchiveTicket.note(old, owner: ArchiveTicket.owner(Self.account), peer: Self.friend, message: waiting.id))
        try Data().write(to: oldNote, options: .withoutOverwriting)
        setFlags(waiting.flags, of: waiting, replacingWith: Self.file("Changed.zip", new, "application/zip"))
        Sender.resumeArchives(TelegramEngine(account: Self.account))
        XCTAssertTrue(Self.wait { !Self.files.fileExists(atPath: oldNote.path) })
        XCTAssertNil(box.completedResourcePath(old))
        XCTAssertNil(box.completedResourcePath(new))
        XCTAssertTrue(new.matchesStagingDirectory())
        deleteQueued([waiting.id])
        for (random, isWritten, isMarkedForIt) in [(25, true, true), (27, true, false), (28, false, true), (29, false, false)] as [(Int64, Bool, Bool)] {
            let folder = try filledFolder("tg_temp_archive_\(random)"), archive = LocalFileArchiveMediaResource(randomId: random, path: folder.path, isStagingDirectory: true)
            XCTAssertTrue(archive.matchesStagingDirectory(bind: true))
            let id = try XCTUnwrap(Self.outcome(Self.send("Left.zip", archive, "application/zip")).value?.first ?? nil)
            if !isWritten { deleteQueued([id]) }
            let mark = try XCTUnwrap(ArchiveTicket.note(archive, owner: ArchiveTicket.owner(Self.account), peer: id.peerId, message: isMarkedForIt ? id : nil))
            try Data().write(to: mark, options: .withoutOverwriting)
            let engine = TelegramEngine(account: Self.account)
            Sender.resumeArchives(engine)
            Sender.resumeArchives(engine)
            XCTAssertTrue(Self.wait { !Self.files.fileExists(atPath: mark.path) })
            XCTAssertTrue(Self.wait(isWritten ? 20 : 1) { self.box.completedResourcePath(archive) != nil } == isWritten)
            deleteQueued([id])
        }
    }

    func testAZipThatWaitsForAnotherFileToBeSentIsKeptAtOnce() throws {
        let context = showAccount(), folder = try filledFolder("tg_temp_archive_22"), first = try filledFolder("sent").appendingPathComponent("file")
        let archive = LocalFileArchiveMediaResource(randomId: 22, path: folder.path, isStagingDirectory: true), bytes = try Data(contentsOf: waitForArchive(archive))
        let zip = Self.file("Telegram Archive.zip", archive, "application/zip"), file = Self.file("first.txt", LocalFileReferenceMediaResource(localFilePath: first.path, randomId: 23, size: 4), "text/plain")
        let written = [(file, Self.friend), (zip, Self.friend), (zip, Self.account.peerId)].compactMap { Self.outcome(Sender.enqueue(media: [$0], caption: ChatTextInputState(inputText: $0.fileName ?? ""), context: context, peerId: $1, replyId: nil, threadId: nil)).value }.flatMap { $0.compactMap { $0 } }
        XCTAssertEqual(written.count, 3)
        XCTAssertTrue(Self.wait(20) { self.box.completedResourcePath(archive) != nil && !Self.files.fileExists(atPath: folder.path) })
        _ = Self.outcome(resendMessages(account: Self.account, messageIds: [written[1]]))
        let resent = try XCTUnwrap(message("Telegram Archive.zip"))
        XCTAssertNotEqual(resent.id, written[1])
        XCTAssertEqual(try read(restored(XCTUnwrap((resent.media.first as? TelegramMediaFile)?.resource as? LocalFileArchiveMediaResource))).value, bytes)
        deleteQueued(written + [resent.id])
    }

    func testAFilmOfTheAppGoesWhenAllItsMessagesHaveItAndEachCanBeSentAgain() throws {
        let context = showAccount(), bytes = try Data(contentsOf: Self.film), chats = [Self.friend, Self.account.peerId]
        for (name, isOwn, isShownBefore) in [("a trimmed film", true, true), ("a film that no window showed", true, false), ("a film of an earlier version", false, true)] {
            let path = NSTemporaryDirectory() + UUID().uuidString + ".mp4", id = Int64.random(in: 1 ... .max), stored = EnginePostboxEncoder()
            LocalFileGifMediaResource(randomId: id, path: path).encode(stored)
            let film = isOwn ? LocalFileVideoMediaResource(randomId: id, path: path, isUniquelyReferencedTemporaryFile: true) : LocalFileVideoMediaResource(decoder: EnginePostboxDecoder(buffer: stored.makeReadBufferAndReset()))
            try Self.files.copyItem(atPath: Self.film.path, toPath: path)
            defer { try? Self.files.removeItem(atPath: path) }
            if isShownBefore { XCTAssertEqual(read(film).value, bytes, name) }
            XCTAssertTrue(Self.files.fileExists(atPath: path), "the send window can still need it")
            _ = Self.outcome(combineLatest(chats.map { Sender.enqueue(media: [Self.file(name, film, "video/mp4")], caption: ChatTextInputState(inputText: name), context: context, peerId: $0, replyId: nil, threadId: nil) }))
            XCTAssertEqual(Self.wait(isOwn ? 20 : 2) { !Self.files.fileExists(atPath: path) }, isOwn, name)
            for chat in chats {
                let first = try XCTUnwrap(message(name, in: chat))
                _ = Self.outcome(resendMessages(account: Self.account, messageIds: [first.id]))
                let second = try XCTUnwrap(message(name, in: chat)), resource = try XCTUnwrap((second.media.first as? TelegramMediaFile)?.resource as? LocalFileVideoMediaResource)
                XCTAssertNotEqual(second.id, first.id)
                XCTAssertEqual(read(resource).value, bytes, name)
                XCTAssertEqual(resource.isUniquelyReferencedTemporaryFile, isOwn, name)
                XCTAssertTrue(Self.wait { self.message(name, in: chat)?.attributes.contains { ($0 as? OutgoingMessageInfoAttribute)?.flags.contains(.transformedMedia) == true } == true }, "the upload read the whole film again: \(name)")
                deleteQueued([second.id])
            }
        }
    }

    func testAFilmStaysUntilItsMessageIsWrittenAndTheStoreHasAllOfIt() throws {
        let context = showAccount(), refused = EngineMessageReplySubject(messageId: EngineMessage.Id(peerId: Self.friend, namespace: Namespaces.Message.EphemeralLocal, id: 1), quote: nil, innerSubject: nil)
        let info = PendingVideoRenderInfo(duration: 1, dimensions: CGSize(width: 128, height: 96), hasAudio: false, frame: { nil })
        let cases: [(name: String, reply: EngineMessageReplySubject?, date: Date?, isMade: Bool)] = [
            ("refused", refused, nil, true), ("scheduled", nil, Date(timeIntervalSinceNow: 86_400), true), ("still being made", nil, nil, false),
        ]
        for (name, reply, date, isMade) in cases {
            let film = LocalFileVideoMediaResource(randomId: .random(in: 1 ... .max), path: NSTemporaryDirectory() + UUID().uuidString + ".mp4", isUniquelyReferencedTemporaryFile: true)
            let rendering = Promise<PendingVideoRenderEvent>(), goes = { !Self.files.fileExists(atPath: film.path) }
            try Self.files.copyItem(atPath: Self.film.path, toPath: film.path)
            defer { try? Self.files.removeItem(atPath: film.path) }
            PendingVideoRenders.shared.add(path: film.path, info: info, rendering: isMade ? .single(.completed(true)) : rendering.get())
            if isMade { XCTAssertNotNil(read(film).value) }
            let sending = Sender.enqueue(media: Self.file(name, film, "video/mp4"), context: context, peerId: Self.friend, replyId: reply, threadId: nil, atDate: date)
            let written = try XCTUnwrap(Self.outcome(sending).value).compactMap { $0 }
            XCTAssertEqual(written.count, reply == nil ? 1 : 0, name)
            XCTAssertEqual(Self.wait(date == nil ? 2 : 20, until: goes), date != nil, name)
            rendering.set(.single(.completed(true)))
            if reply == nil { XCTAssertTrue(Self.wait(20, until: goes), name) }
            XCTAssertEqual(read(film).value, try Data(contentsOf: Self.film), name)
            PendingVideoRenders.shared.cancel(path: film.path)
            deleteQueued(written)
        }
    }

    func testASentFilmGetsItsPreviewAndSize() throws {
        try needs("ImageDecodeService", "MediaDecodeService")
        let (film, hasFailed) = try sent("clip.mp4", LocalFileVideoMediaResource(randomId: 2, path: Self.film.path), "video/mp4")
        XCTAssertFalse(hasFailed)
        XCTAssertEqual(film.size, Int64(try Data(contentsOf: Self.film).count))
        XCTAssertEqual(size(ofPicture: film.previewRepresentations.first.flatMap { read($0.resource).value }), CGSize(width: 128, height: 96))
    }

    private func shareSample() throws -> (StartContext, LoomPixelImage) {
        try needs("ImageDecodeService")
        StartApp.installChat()
        let picture = try XCTUnwrap(LoomPixelImage(width: 64, height: 64, bytesPerRow: 256, pixels: .init(repeating: 255, count: 256 * 64)))
        return (showAccount(), picture)
    }

    private func queued(_ part: ShareDeliveryPart?, in context: StartContext) throws -> EngineRawMessage {
        let id = try XCTUnwrap(part?.messageIds.first)
        let message = Self.outcome(context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: id))).value ?? nil
        return try XCTUnwrap(message?._asMessage())
    }

    func testInviteAndStudioPicturesGoToTheOutboxOnceWithASeparateComment() throws {
        let (context, picture) = try shareSample()
        let png = try XCTUnwrap(Platform.current.pngData(picture)), jpeg = try XCTUnwrap(Platform.current.jpegData(picture, quality: 0.92))
        let price = [Self.friend: StarsAmount(value: 3, nanos: 0)]
        for image in [png, jpeg] {
            var resources = Set<EngineRawMediaResourceId>()
            let request = ShareImage(data: image, link: "https://t.me/+sample")
            let picker = try XCTUnwrap(ShareHost(.init(account: context, native: ["image": request])))
            let share = try XCTUnwrap(picker.share as? ShareImageObject)
            let results = try XCTUnwrap(Self.outcome(share.performWithResults(to: [Self.friend, context.peerId, Self.friend], threadId: nil, comment: .init(inputText: "Invite"), sendPaidMessageStars: price, analyticsContext: nil)).value)
            XCTAssertEqual(results.map(\.peerId), [Self.friend, context.peerId])
            for result in results {
                XCTAssertEqual(result.status, .accepted)
                let comment = try queued(result.comment, in: context), message = try queued(result.content, in: context)
                XCTAssertEqual(comment.text, "Invite")
                XCTAssertEqual(message.text, "")
                for part in [comment, message] {
                    XCTAssertEqual(part.id.peerId, result.peerId)
                    XCTAssertEqual(part.attributes.compactMap { ($0 as? PaidStarsMessageAttribute)?.stars }.first, price[result.peerId])
                }
                let photo = try XCTUnwrap(message.media.first as? TelegramMediaImage)
                let representation = try XCTUnwrap(photo.representations.first)
                XCTAssertTrue(resources.insert(representation.resource.id).inserted)
                XCTAssertEqual(size(ofPicture: read(representation.resource, 3).value), CGSize(width: 64, height: 64))
            }
        }
    }

    func testAnUnreadablePictureDoesNotQueueTheCommentAlone() throws {
        try needs("ImageDecodeService")
        StartApp.installChat()
        let share = ShareImageObject(showAccount(), image: Data([1]), link: "https://t.me/+sample")
        let result = Self.outcome(share.performWithResults(to: [Self.friend], threadId: nil, comment: .init(inputText: "Unsent"), sendPaidMessageStars: [:], analyticsContext: nil))
        guard case .ended = result else { return XCTFail("The picker accepted an unreadable picture") }
        XCTAssertNil(message("Unsent"))
    }

    func testPluginSendsTheCaptionWithItsPhotoAndCanAlsoSendTextAlone() throws {
        let (context, picture) = try shareSample()
        let small = try XCTUnwrap(LoomPixelImage(width: 32, height: 32, bytesPerRow: 128, pixels: .init(repeating: 255, count: 128 * 32)))
        for preview in [nil, picture, small] {
            let image = try preview.map { try XCTUnwrap(Platform.current.pngData($0)) }
            let share = ShareImageObject(context, png: image, caption: "Note", preview: preview, selected: nil)
            let results = try XCTUnwrap(Self.outcome(share.performWithResults(to: [context.peerId], threadId: nil, comment: .init(inputText: "Edited"), sendPaidMessageStars: [:], analyticsContext: nil)).value, "Width: \(preview?.width ?? 0)")
            let result = try XCTUnwrap(results.first)
            XCTAssertNil(result.comment)
            XCTAssertEqual(result.content.status, .accepted)
            XCTAssertEqual(result.content.messageIds.count, 1)
            guard let preview else { continue }
            let message = try queued(result.content, in: context)
            XCTAssertEqual(message.text, "Edited")
            if preview.width == 32 {
                let file = try XCTUnwrap(message.media.first as? TelegramMediaFile)
                XCTAssertEqual(file.mimeType, "image/png")
                XCTAssertEqual(read(file.resource, 3).value, image)
            } else {
                XCTAssertTrue(message.media.first is TelegramMediaImage)
            }
        }
    }

    func testImageSharingCountsTheMessagesAfterReplacingEmojis() throws {
        StartApp.installChat()
        let context = showAccount()
        let share = ShareImageObject(context, image: Data([1]), link: "https://t.me/+sample")
        let text = ShareImageObject(context, png: nil, caption: "Note", preview: nil, selected: nil)
        XCTAssertEqual(text.outgoingMessageCount(comment: .init(inputText: "   ")), 0)
        XCTAssertEqual(text.outgoingMessageCount(comment: .init(inputText: "Note")), 1)
        XCTAssertEqual(share.outgoingMessageCount(comment: .init(inputText: "   ")), 1)
        let long = String(repeating: "a", count: 4089)
        XCTAssertEqual(share.outgoingMessageCount(comment: .init(inputText: long + " :smile:")), 2)
        XCTAssertEqual(share.outgoingMessageCount(comment: .init(inputText: long + " :smile!")), 3)
    }

    func testALongCommentGoesInPartsLikeATextFromTheChat() throws {
        StartApp.installChat()
        let share = ShareLinkObject(showAccount(), link: "https://t.me/sample"), comment = ChatTextInputState(inputText: String(repeating: "note ", count: 1000))
        let sent = try XCTUnwrap(Self.outcome(share.performWithResults(to: [Self.friend], threadId: nil, comment: comment, sendPaidMessageStars: [:], analyticsContext: nil)).value?.first)
        XCTAssertEqual(sent.status, .accepted)
        XCTAssertEqual(sent.content.messageIds.count, 3)
    }

    func testPicturesSentAsFilesGetTheirPreview() throws {
        try needs("ImageDecodeService")
        for (name, type, picture, size) in [("sea.jpg", "image/jpeg", Self.photo, CGSize(width: 64, height: 36)), ("wave.gif", "image/gif", Self.gif, CGSize(width: 6, height: 3))] {
            let path = Self.folder.appendingPathComponent(name)
            try picture.write(to: path)
            let (file, hasFailed) = try sent(name, LocalFileReferenceMediaResource(localFilePath: path.path, randomId: .random(in: 1 ... .max), size: Int64(picture.count)), type)
            XCTAssertFalse(hasFailed, name)
            XCTAssertEqual(file.size, Int64(picture.count), name)
            XCTAssertEqual(self.size(ofPicture: file.previewRepresentations.first.flatMap { read($0.resource).value }), size, name)
        }
    }

    func testAnotherFileIsSentWithItsSizeAndNoPreview() throws {
        let notes = Self.folder.appendingPathComponent("notes.txt")
        try Data("Bread, milk".utf8).write(to: notes)
        let (file, hasFailed) = try sent("notes.txt", LocalFileReferenceMediaResource(localFilePath: notes.path, randomId: 5, size: 11), "text/plain")
        XCTAssertFalse(hasFailed)
        XCTAssertEqual(file.size, 11)
        XCTAssertTrue(file.previewRepresentations.isEmpty)
    }

    func testAFolderIsSentAsAZipOfItsFiles() throws {
        let folder = Self.folder.appendingPathComponent("tg_temp_archive_6/Holiday"), texts = ["one.txt": "Море", "two.txt": String(repeating: "sun ", count: 9_000)]
        try Self.files.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, text) in texts { try Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
        let (file, hasFailed) = try sent("Holiday.zip", LocalFileArchiveMediaResource(randomId: 6, path: folder.path), "application/zip")
        XCTAssertFalse(hasFailed)
        let bytes = try XCTUnwrap(read(file.resource).value)
        XCTAssertEqual(file.size, Int64(bytes.count))
        XCTAssertTrue(Self.wait { temporary("tarchive-6-").isEmpty })
        XCTAssertEqual(bytes.prefix(4), Data([0x50, 0x4B, 3, 4]))
        for (name, text) in texts {
            XCTAssertNotNil(bytes.range(of: Data("Holiday/\(name)".utf8)), name)
            XCTAssertNotNil(bytes.range(of: checksum(Data(text.utf8))), name)
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(name)), Data(text.utf8))
        }
    }

    func testAFolderThatIsBeingPackedIsNotStartedAgainByTheNextRead() throws {
        let resource = LocalFileArchiveMediaResource(randomId: 7, path: try filledFolder("large", copies: 400, of: Self.noise()).path)
        var zips: Set<String> = []
        let first = box.fetchedResource(resource, parameters: nil).start()
        XCTAssertTrue(Self.wait { zips.formUnion(temporary("tarchive-7-")); return !zips.isEmpty })
        first.dispose()
        var size: Int64?
        let data = (box.resourceData(resource) |> filter { $0.complete } |> deliverOnMainQueue).start(next: { size = $0.size }), second = box.fetchedResource(resource, parameters: nil).start()
        XCTAssertTrue(Self.wait { zips.formUnion(temporary("tarchive-7-")); return size != nil })
        data.dispose()
        second.dispose()
        XCTAssertEqual(zips.count, 1)
        XCTAssertGreaterThan(size ?? 0, 400 * 65536)
    }

    func testAFolderThatCouldNotBePackedIsPackedByTheNextTry() throws {
        let folder = Self.folder.appendingPathComponent("late"), resource = LocalFileArchiveMediaResource(randomId: 8, path: folder.path)
        guard case .ended = read(resource) else { return XCTFail("a folder that is gone must end the wait") }
        _ = try filledFolder("late")
        XCTAssertNotNil(read(resource).value)
    }

    func testOnlyTheFolderThatTheAppMadeIsRemovedAndAFolderCanBeReadAgain() throws {
        let own = Self.folder.appendingPathComponent("tg_temp_archive_15.mp4"), made = Self.folder.appendingPathComponent("staging")
        for folder in [own, made] {
            try Self.files.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("text".utf8).write(to: folder.appendingPathComponent("tg_temp_archive_notes.txt"))
        }
        func attachment(_ container: MediaSenderContainer, named name: String) throws -> EngineRawMediaResource {
            let result = Self.outcome(Sender.generateMedia(for: container, account: Self.account, isSecretRelated: false))
            let file = try XCTUnwrap(result.value?.0 as? TelegramMediaFile)
            XCTAssertEqual(file.fileName, name)
            if name.hasSuffix(".zip") { XCTAssertEqual(file.mimeType, "application/zip") }
            return file.resource
        }
        let document = own.appendingPathComponent("tg_temp_archive_notes.txt")
        _ = try attachment(MediaSenderContainer(path: document.path, isFile: true), named: document.lastPathComponent)
        _ = try attachment(MediaSenderContainer(path: document.path, isFile: true, fileName: "edited.txt"), named: "edited.txt")
        let resource = try attachment(MediaSenderContainer(path: own.path), named: "tg_temp_archive_15.mp4.zip")
        XCTAssertNotNil(read(resource).value)
        _ = Self.outcome(box.removeCachedResources([resource.id]))
        XCTAssertNotNil(read(resource).value)
        let staged = try XCTUnwrap(attachment(ArchiverSenderContainer(path: made.path), named: "Telegram Archive.zip") as? LocalFileArchiveMediaResource)
        let preparation = ArchiverContext()
        try Self.files.removeItem(at: waitForArchive(staged, in: preparation))
        XCTAssertNotNil(read(restored(staged)).value)
        XCTAssertTrue(Self.files.fileExists(atPath: document.path))
        XCTAssertTrue(Self.wait { !Self.files.fileExists(atPath: made.path) })
    }

    func testAGIFIsSentAsAFilmWhereTheSystemCanMakeOne() throws {
        let gif = Self.folder.appendingPathComponent("sent.gif"), canMakeFilms = Platform.current.mediaEditing != nil
        try Self.gif.write(to: gif)
        let (film, hasFailed) = try sent("gif.mp4", LocalFileGifMediaResource(randomId: 9, path: gif.path), "video/mp4")
        XCTAssertEqual(hasFailed, !canMakeFilms)
        XCTAssertEqual(film.size != nil, canMakeFilms)
        XCTAssertEqual(temporary("9.mp4").filter { $0 == "9.mp4" }, [])
    }

    private func useFilms() throws {
        #if os(macOS)
        throw XCTSkip()
        #else
        try needs("ImageDecodeService", "MediaDecodeService")
        install(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: Self.programs), films: StartFilms.make()))
        #endif
    }

    func testAGIFWithAnOddHeightIsSentAsAFilm() throws {
        try useFilms()
        let gif = Self.folder.appendingPathComponent("odd.gif")
        try Self.gif.write(to: gif)
        let (film, hasFailed) = try sent("odd.mp4", LocalFileGifMediaResource(randomId: 21, path: gif.path), "video/mp4")
        XCTAssertFalse(hasFailed)
        XCTAssertNotNil(film.size)
    }

    func testTheSoundOfAStickerIsRead() throws {
        let sound = Data("sound".utf8), encoder = EnginePostboxEncoder()
        encoder.encodeInt64(10, forKey: "i")
        encoder.encodeData(sound, forKey: "d")
        XCTAssertEqual(read(LottieSoundMediaResource(decoder: EnginePostboxDecoder(buffer: encoder.makeReadBufferAndReset()))).value, sound)
    }

    func testAvatarsOnTheScreenTakeTheColorsOfANewTheme() throws {
        StartTheme.install()
        defer { setDefaultTheme() }
        let avatars = TelegramPeerAvatars(account: Self.account), rows = ChatListLoomRows.RowImages(account: Self.account, fallback: avatars)
        let friend = try XCTUnwrap(Self.outcome(Self.account.postbox.loadedPeerWithId(Self.friend)).value)
        avatars.update([friend])
        let messages = ChatLoomDrawnRichImages(account: Self.account, fallback: rows), card = ChatLoomDrawnRichImages.avatar(friend, token: "card", font: .avatar(.text))
        let saved = TelegramPeerAvatars.savedLookName(Self.account.peerId, accountPeerId: Self.account.peerId)
        for name in [LoomPeerAvatars.name(Self.friend), saved, card, ChatListLoomRows.savedAvatar, ChatListLoomRows.archiveAvatar] {
            telegramUpdateTheme(theme.withUpdatedColors(dayClassicPalette), animated: false)
            var picture: LoomPixelImage?
            let request = messages.loadImage(name, size: CGSize(width: 40, height: 40), scale: 1) { image, _ in picture = image }
            defer { request?.cancel() }
            XCTAssertTrue(Self.wait { picture != nil }, name)
            let day = picture?.pixels
            telegramUpdateTheme(theme.withUpdatedColors(nightAccentPalette), animated: false)
            XCTAssertTrue(Self.wait(5) { picture != nil && picture?.pixels != day }, name)
        }
    }

    func testAPhotoIsScaledAndBlurred() throws {
        try needs("ImageDecodeService")
        let scale = System.backingScale
        XCTAssertEqual(picture(CachedScaledImageRepresentation(size: CGSize(width: 32, height: 18)), of: Self.photoId), CGSize(width: 32 * scale, height: 18 * scale))
        XCTAssertNotNil(picture(CachedBlurredWallpaperRepresentation(), of: Self.photoId))
    }

    func testAFilmShowsItsFirstFrame() throws {
        try needs("ImageDecodeService", "MediaDecodeService")
        let film = LocalFileVideoMediaResource(randomId: 11, path: Self.film.path)
        XCTAssertNotNil(read(film).value)
        XCTAssertEqual(picture(CachedVideoFirstFrameRepresentation(), of: film), CGSize(width: 128, height: 96))
        XCTAssertEqual(picture(CachedScaledVideoFirstFrameRepresentation(size: CGSize(width: 32, height: 24)), of: film), CGSize(width: 32 * System.backingScale, height: 24 * System.backingScale))
    }

    func testAPatternWallpaperIsDrawnFromItsSVG() throws {
        try needs("ImageDecodeService", "DocumentFastService")
        let usual = System.backingScale
        defer { System.updateScaleFactor(usual) }
        for (id, scale, drawn) in [(12, usual, usual), (13, 0.85, 1), (14, 3.5, 3)] as [(Int64, CGFloat, CGFloat)] {
            let pattern = LocalFileMediaResource(fileId: id)
            System.updateScaleFactor(scale)
            box.storeResourceData(pattern.id, data: Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="80"><rect x="5" y="10" width="15" height="20" fill="red"/></svg>"#.utf8), synchronous: true)
            XCTAssertEqual(picture(CachedPatternWallpaperMaskRepresentation(), of: pattern), CGSize(width: 400 * drawn, height: 800 * drawn))
        }
    }

    func testAStickerPictureIsMadeWithoutAFolderOutsideTheAccounts() throws {
        try needs("ImageDecodeService")
        let outside = try XCTUnwrap(ApiEnvironment.containerURL).appendingPathComponent(accountRecordIdPathName(Self.account.id))
        XCTAssertEqual(picture(CachedStickerAJpegRepresentation(size: nil), of: Self.photoId), CGSize(width: 64, height: 36))
        XCTAssertFalse(Self.files.fileExists(atPath: outside.path))
    }

    func testAPlaceWithAHashIsDrawnFromThePictureThatTheServerGave() throws {
        let place = MapSnapshotMediaResource(latitude: 52.52, longitude: 13.405, width: 640, height: 240, zoom: 15, serverPoint: MapSnapshotServerPoint(accessHash: 77, accuracyRadius: nil))
        let request = try XCTUnwrap(StartMapPictures.request(place, try XCTUnwrap(place.serverPoint)))
        box.storeResourceData(request.id, data: Self.photo, synchronous: true)
        StartMapPictures.install()
        defer { MapSnapshotMediaResource.server = nil }
        let drawn = Self.outcome(fetchMapSnapshotResource(account: Self.account, resource: place))
        guard case let .value(.tempFile(file)) = drawn else { return XCTFail("the picture of the place was not drawn") }
        defer { EngineTempBox.shared.dispose(file) }
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: file.path)), Self.photo)
    }

    func testAReceivedPDFEndsTheWaitForItsPicture() throws {
        let report = HttpReferenceMediaResource(url: "https://example.org/report.pdf", size: nil), answer = try XCTUnwrap(box.fetchCachedResourceRepresentation)
        box.storeResourceData(report.id, data: Data("%PDF-1.4".utf8), synchronous: true)
        if case .waiting = Self.outcome(answer(report, CachedScaledImageRepresentation(size: CGSize(width: 32, height: 18)))) { XCTFail("the wait must end") }
    }

    func testAnAnimatedStickerEndsTheWaitForItsPicture() throws {
        let sticker = LocalFileMediaResource(fileId: 19), answer = try XCTUnwrap(box.fetchCachedResourceRepresentation)
        box.storeResourceData(sticker.id, data: Data([0x1F, 0x8B]), synchronous: true)
        guard case .ended = Self.outcome(answer(sticker, CachedAnimatedStickerRepresentation(thumb: false, size: CGSize(width: 32, height: 32)))) else { return XCTFail("the wait must end") }
    }

    func testAnAnimatedStickerGetsItsPicture() throws {
        try needs("LottieRenderService")
        let usual = makeLottieRenderer, sticker = LocalFileMediaResource(fileId: 20)
        defer { makeLottieRenderer = usual }
        box.storeResourceData(sticker.id, data: try Data(contentsOf: Self.sticker), synchronous: true)
        LottieRemoteHooks.install()
        AppHooks.installMedia { nil }
        XCTAssertEqual(picture(CachedAnimatedStickerRepresentation(thumb: false, size: CGSize(width: 32, height: 32)), of: sticker), CGSize(width: 64, height: 64))
    }

    func testAPictureThatWasStoredReadableStaysReadableHere() throws {
        let earlier = EngineRawMediaResourceId("earlier")
        try Self.photo.write(to: URL(fileURLWithPath: box.storePathsForId(earlier).complete))
        XCTAssertEqual(EngineMediaBoxContent.read(path: try XCTUnwrap(box.completedResourcePath(id: earlier))), Self.photo)
    }

    func testTheStartRemovesOnlyTheStickerFramesThatExpired() {
        XCTAssertEqual(Self.framesBeforeTheStart, 2)
        XCTAssertTrue(Self.wait(20) { Self.frames(Self.oldFrames).isEmpty }, "the expired frames are still on the disk")
        XCTAssertEqual(Self.frames(Self.newFrames).count, 2)
    }


    private func isEncrypted(_ path: String) -> Bool { Self.files.contents(atPath: path) != Self.photo && EngineMediaBoxContent.read(path: path) == Self.photo }

    func testTheStartEncryptsPicturesAndWallpapersOfAnEarlierStart() {
        for picture in Self.earlierPictures { XCTAssertTrue(Self.wait { self.isEncrypted(picture.path) }, "\(picture.lastPathComponent) lies readable on the disk") }
    }

    func testMediaOfTheAccountIsEncrypted() throws {
        XCTAssertTrue(isEncrypted(try XCTUnwrap(box.completedResourcePath(id: Self.photoId.id))))
        XCTAssertEqual(read(Self.photoId).value, Self.photo)
    }

    func testMediaOfTheSettingsIsEncryptedToo() throws {
        XCTAssertTrue(Self.settingsWereReady)
        let settings = Self.shared.accountManager.mediaBox, id = EngineRawMediaResourceId("wallpaper")
        settings.storeResourceData(id, data: Self.photo, synchronous: true)
        XCTAssertTrue(isEncrypted(try XCTUnwrap(settings.completedResourcePath(id: id))))
    }

    func testTheStartClosesTheTemporaryFolderToOtherUsersAndRemovesWhatACrashLeft() throws {
        let attributes = try Self.files.attributesOfItem(atPath: Self.temporaryFolder.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        XCTAssertTrue(Self.wait { !Self.files.fileExists(atPath: Self.leftFilm.path) })
        XCTAssertTrue(Self.files.fileExists(atPath: Self.note.path))
    }

    func testTheStartRemovesAnInterruptedExportAndTheDataOfWidgetsWithoutTheirMessage() {
        let (context, _) = profilePhotoContext()
        XCTAssertTrue(Self.wait(20) { ![Self.leftExport.path, Self.dataOfAWidget].contains(where: Self.files.fileExists) })
        context.cleanup()
    }

    private func offered(_ resource: EngineRawMediaResource) throws -> String {
        let fetch = try XCTUnwrap(telegramAccountAuxiliaryMethods.fetchResource(Self.account.postbox, resource, .single([]), nil))
        return try XCTUnwrap(Self.outcome(fetch |> mapToSignal { result -> Signal<String, EngineMediaResourceDataFetchError> in
            guard case let .moveLocalFile(path) = result else { return .complete() }
            return .single(path)
        }).value)
    }

    private func waitForArchive(_ resource: LocalFileArchiveMediaResource, in context: ArchiverContext = archiver) throws -> URL {
        let zip = context.archive(.resource(resource), startIfNeeded: true) |> mapToSignal { status -> Signal<URL, NoError> in
            guard case let .done(url) = status else { return .complete() }
            return .single(url)
        }
        return try XCTUnwrap(Self.outcome(zip).value)
    }

    private func replaceStagingFolder(afterPacking id: Int64) throws -> (LocalFileArchiveMediaResource, URL, URL) {
        let folder = try filledFolder("tg_temp_archive_\(id)"), resource = LocalFileArchiveMediaResource(randomId: id, path: folder.path, isStagingDirectory: true)
        let zip = try waitForArchive(resource)
        try Self.files.moveItem(at: folder, to: Self.folder.appendingPathComponent("packed-\(id)"))
        try Self.files.createDirectory(at: folder, withIntermediateDirectories: false)
        let replacement = folder.appendingPathComponent("new")
        try Data([42]).write(to: replacement)
        return (resource, zip, replacement)
    }

    func testAnArchiveThatWasNotTakenIsGivenAgain() throws {
        let (resource, zip, replacement) = try replaceStagingFolder(afterPacking: 20)
        XCTAssertEqual(try offered(resource), zip.path)
        XCTAssertEqual(try offered(resource), zip.path)
        archiver.remove(.resource(resource))
        XCTAssertTrue(Self.wait { temporary("tarchive-20-").isEmpty })
        guard case .ended = read(resource) else { return XCTFail("reused the staging path after handoff") }
        XCTAssertEqual(try Data(contentsOf: replacement), Data([42]))
    }

    private func restored(_ resource: LocalFileArchiveMediaResource) -> LocalFileArchiveMediaResource {
        let encoder = EnginePostboxEncoder()
        resource.encode(encoder)
        return LocalFileArchiveMediaResource(decoder: EnginePostboxDecoder(buffer: encoder.makeReadBufferAndReset()))
    }

    func testAnArchiveThatDisappearedBeforeSendingDoesNotPackAReplacementFolder() throws {
        let (resource, zip, replacement) = try replaceStagingFolder(afterPacking: 21)
        try Self.files.removeItem(at: zip)
        let restarted = ArchiverContext()
        XCTAssertEqual(Self.outcome(restarted.fetch(.resource(restored(resource)))).value, .fail(.zipFail))
        for _ in 0 ..< 2 {
            guard case .ended = read(resource) else { return XCTFail("repacked the replacement folder") }
        }
        XCTAssertEqual(try Data(contentsOf: replacement), Data([42]))
    }

    func testWhatHasToBeReadableForAMomentLiesInTheTemporaryFolder() throws {
        let folder = try filledFolder("Readable"), closed = Self.temporaryFolder.path + "/temp-"
        for resource in [LocalFileVideoMediaResource(randomId: 17, path: Self.film.path), LocalFileArchiveMediaResource(randomId: 18, path: folder.path)] as [EngineRawMediaResource] {
            XCTAssertTrue(try offered(resource).hasPrefix(closed))
        }
        try needs("ImageDecodeService")
        let answer = try XCTUnwrap(box.fetchCachedResourceRepresentation)
        for representation in [CachedScaledImageRepresentation(size: CGSize(width: 32, height: 18)), CachedStickerAJpegRepresentation(size: nil)] as [EngineRawCachedMediaResourceRepresentation] {
            guard case let .temporaryPath(path) = Self.outcome(answer(Self.photoId, representation)).value else { return XCTFail("no picture") }
            XCTAssertTrue(path.hasPrefix(closed))
        }
    }

    func testCopiesOfACrashedProcessGoAndThoseOfARunningOneStay() {
        XCTAssertTrue(Self.wait { !Self.files.fileExists(atPath: Self.copiesOfACrash.path) })
        XCTAssertTrue(Self.files.fileExists(atPath: Self.copiesOfARunningProcess.path + "/1/opened.txt"))
    }

    func testDamagedEmptyAndMissingFilesEndTheWait() throws {
        for (name, bytes, fails) in [("damaged.mp4", Data((0 ..< 5_000).map { UInt8(truncatingIfNeeded: $0 * 7) }), false), ("empty.mp4", Data(), true)] {
            let path = Self.folder.appendingPathComponent(name)
            try bytes.write(to: path)
            let (file, hasFailed) = try sent(name, LocalFileVideoMediaResource(randomId: .random(in: 1 ... .max), path: path.path), "video/mp4", untilItFails: fails)
            XCTAssertEqual(file.size, Int64(bytes.count), name)
            XCTAssertTrue(file.previewRepresentations.isEmpty, name)
            XCTAssertEqual(hasFailed, fails, name)
        }
        XCTAssertTrue(try sent("missing.mp4", LocalFileVideoMediaResource(randomId: 13, path: "/missing.mp4"), "video/mp4").hasFailed)
        XCTAssertTrue(try sent("missing.zip", LocalFileArchiveMediaResource(randomId: 14, path: "/missing"), "application/zip").hasFailed)
        XCTAssertTrue(try sent("missing.ogg", LocalFileMediaResource(fileId: 15), "audio/ogg").hasFailed)
    }

    func testAReadThatIsCancelledLeavesNothingInTheTemporaryFolder() throws {
        for id in 100 ..< 150 { box.fetchedResource(LocalFileVideoMediaResource(randomId: Int64(id), path: Self.film.path), parameters: nil).start().dispose() }
        XCTAssertEqual(read(LocalFileVideoMediaResource(randomId: 149, path: Self.film.path)).value, try Data(contentsOf: Self.film))
        XCTAssertTrue(Self.wait(5) { (100 ..< 150).allSatisfy { !Self.files.fileExists(atPath: temporaryMediaFolder + "\($0).mp4") } })
    }

    func testAFileThatWaitsToBeSentIsNotFiledUnderItsChat() throws {
        let resource = LocalFileMediaResource(fileId: 16), attribute = TelegramMediaFileAttribute.Audio(isVoice: true, duration: 3, title: nil, performer: nil, waveform: nil)
        box.storeResourceData(resource.id, data: Data("voice".utf8), synchronous: true)
        _ = Self.outcome(Self.send("waits.ogg", resource, "audio/ogg"))
        let message = try XCTUnwrap(message("waits.ogg")).withUpdatedMedia([Self.file("waits.ogg", resource, "audio/ogg").withUpdatedAttributes([attribute])])
        XCTAssertFalse(AutomaticMediaDownloadSettings.defaultSettings.isDownloable(message))
        XCTAssertEqual(APSongItem(.song(message), Self.account).userLocation, .other)
        deleteQueued([message.id])
    }

    func testSaveAsAndShowInFinderCopyAFile() throws {
        let window = PortableWindow(size: CGSize(width: 800, height: 600)), downloads = Self.folder.appendingPathComponent("Downloads")
        let program = Self.file("setup.sh", LocalFileMediaResource(fileId: 21), "text/x-sh"), text = Data("echo hello".utf8), usual = Platform.current
        let place = Self.folder.appendingPathComponent("saved.sh")
        let panels = StandInPanels()
        panels.answer = place
        InputDataUIHooks.install(mainWindow: { window })
        Platform.install(Platform.headless(filePanels: panels))
        defer { Platform.install(usual) }
        box.storeResourceData(program.resource.id, data: text, synchronous: true)

        saveAs(program, account: Self.account)
        XCTAssertTrue(Self.wait { (try? Data(contentsOf: place)) == text })
        XCTAssertEqual(panels.saved, ["setup.sh"])
        XCTAssertTrue(panels.window === window)

        try Self.files.createDirectory(at: downloads, withIntermediateDirectories: true)
        _ = Self.outcome(updateMediaDownloadSettingsInteractively(engine: TelegramEngine(account: Self.account)) { $0.with(\.downloadFolder, downloads.path) })
        showInFinder(program, account: Self.account)
        XCTAssertTrue(Self.wait { (try? Data(contentsOf: downloads.appendingPathComponent("setup.sh"))) == text })
    }

    func testAPageKeepsItsValuesForTheNextStartAndASensitivePageHasNoStore() throws {
        let recent = Value.record(["kind": "query", "id": "query:plush", "name": "Plush"])
        let open = { (id: String) throws -> (context: StartContext, page: LoomScreenController) in
            let context = self.showAccount(StartLibraries.registry { _, _ in nil })
            let page = try XCTUnwrap(LoomScreens.modal(id, context: context)).screen
            _ = page.view
            return (context, page)
        }
        StartStore.install()
        let first = try open("stars.marketplace")
        XCTAssertEqual(first.page.loomView?.runtime.value(of: "recents"), .list([]))
        first.page.set("data", .record(["ready": true, "market": true, "query": "Plush", "listingCount": 1]))
        first.page.set("query", "Plush")
        first.page.handle("rememberQuery")
        XCTAssertTrue(Self.wait { first.page.loomView?.runtime.value(of: "recents") == .list([recent]) })
        XCTAssertNil(LoomScreenController.storeLibraries?(try open("payments.card").page))

        try needs("LoomAssetService")
        NotificationCenter.default.post(name: Platform.current.application.notification(.willTerminate), object: nil)

        let next = try open("stars.marketplace")
        XCTAssertTrue(Self.wait { next.page.loomView?.runtime.value(of: "recents") == .list([recent]) })
    }

    private struct StoredIcon: EnginePostboxCoding {
        let file: TelegramMediaFile, reference: MessageReference

        init(_ file: TelegramMediaFile, _ reference: MessageReference) { (self.file, self.reference) = (file, reference) }

        init(decoder: EnginePostboxDecoder) { fatalError() }

        func encode(_ encoder: EnginePostboxEncoder) {
            encoder.encodeObject(file, forKey: "f")
            encoder.encodeObject(reference, forKey: "r")
        }
    }

    private func icns(_ type: String, side: Int) -> Data {
        let element = { (type: String, bytes: Data) -> Data in
            let length = bytes.count + 8, header: [UInt8] = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: length >> $0) }
            return Data(type.utf8) + header + bytes
        }
        return element("icns", element(type, Data(repeating: 255, count: side * side * 4)))
    }

    func testTheApplicationShowsTheChosenIconAlsoAfterARestart() throws {
        try needs("ImageDecodeService")
        let small = LocalFileMediaResource(fileId: 9_101), large = LocalFileMediaResource(fileId: 9_102)
        box.storeResourceData(small.id, data: icns("is32", side: 16), synchronous: true)
        box.storeResourceData(large.id, data: icns("il32", side: 32), synchronous: true)
        let peer = try XCTUnwrap(Self.outcome(Self.account.postbox.loadedPeerWithId(Self.friend)).value)
        let reference = MessageReference(peer: peer, author: nil, id: EngineMessage.Id(peerId: Self.friend, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 0, incoming: false, secret: false, threadId: nil)
        let encoder = EnginePostboxEncoder(), key = EngineRawValueBoxKey(length: 1)
        encoder.encodeObjectArray([("Small.icns", small), ("Large.icns", large)].map { StoredIcon(Self.file($0, $1, "image/icns"), reference) }, forKey: "i")
        key.setInt8(0, value: 0)
        let icons = EngineCodableEntry(legacyValue: TelegramApplicationIcons(decoder: EnginePostboxDecoder(buffer: encoder.makeReadBufferAndReset())))
        _ = Self.outcome(Self.account.postbox.transaction { $0.putItemCacheEntry(id: EngineItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.applicationIcons, key: key), entry: icons) })

        let choose = { (name: String) in _ = Self.outcome(updateDockSettings(accountManager: Self.shared.accountManager) { $0.with(\.iconSelected, name) }) }
        let shows = { (side: CGFloat?) in Self.wait { Platform.current.application.icon?.size.width == side } }

        choose("Small.icns")
        let first = showAccount()
        XCTAssertTrue(shows(16))
        XCTAssertEqual(Platform.current.application.icon?.bitmap(pixelSize: CGSize(width: 8, height: 8))?.pixels?.premultipliedRGBA, Data(repeating: 255, count: 8 * 8 * 4))
        first.cleanup()

        choose("Large.icns")
        let second = showAccount()
        XCTAssertTrue(shows(32))
        choose("Missing.icns")
        _ = Self.outcome(dockSettings(accountManager: Self.shared.accountManager) |> filter { $0.iconSelected == "Missing.icns" })
        XCTAssertEqual(Platform.current.application.icon?.size.width, 32)
        choose("Large.icns")
        choose("Small.icns")
        XCTAssertTrue(shows(16))
        choose("Default.icns")
        XCTAssertTrue(shows(nil))
        second.cleanup()
    }

    func showAccount(_ libraries: LoomLibraries = .standard) -> StartContext {
        StartTheme.install()
        let environment = libraryEnvironment(libraries)
        return StartContext(Self.account, shared: Self.shared, window: PortableWindow(size: CGSize(width: 800, height: 600)), environment: environment)
    }

    func testTheSendWindowRowOfAFolderShowsTheSizeOfItsZip() throws {
        let resource = LocalFileArchiveMediaResource(randomId: 17, path: try filledFolder("Shown").path)
        StartTheme.install()
        let window = PortableWindow(size: CGSize(width: 1000, height: 900)), libraries = StartLibraries(Self.shared, window: window), environment = LoomUIEnvironment { libraries.context() }
        InputDataUIHooks.install(mainWindow: { window }, loomEnvironment: { _ in environment })
        let context = StartContext(Self.account, shared: Self.shared, window: window, environment: environment)
        let preview = try XCTUnwrap(ChatLoomAttachmentPreview.forSender(context: context, kind: .file))
        preview.update(media: Self.file("Shown.zip", resource, "application/zip"), size: CGSize(width: 280, height: 40), parameters: nil)
        func size() -> Int? {
            guard case let .record(record)? = preview.view.runtime.value(of: "media") else { return nil }
            return record["size"]?.asInt
        }
        XCTAssertEqual(size(), 0)
        _ = try waitForArchive(resource)
        XCTAssertTrue(Self.wait(5) { (size() ?? 0) > 0 })
    }

    func testTheSampleAccountOpensItsArchiveAndHiddenChats() {
        let hidden = HiddenChatsVisibility(hiddenPeerIds: [Self.friend], privatePeerIds: [Self.friend])
        let lists: [(EnginePeerGroupId, ChatListFilter?, [EnginePeer.Id])] = [(.root, hidden.privateFolder, [Self.friend]), (Namespaces.PeerGroup.archive, nil, [])]
        for (group, folder, peerIds) in lists {
            let view = chatListViewForLocation(chatListLocation: .chatList(groupId: group), location: .Initial(50, nil), filter: folder, account: Self.account)
            let shown = Self.outcome(view |> filter { !$0.list.isLoading }, 10).value
            XCTAssertEqual(shown?.list.items.map(\.renderedPeer.peerId), peerIds)
        }
    }

    func testTheShownAccountAsksForItsContacts() {
        let account = showAccount().account
        XCTAssertEqual(Self.outcome(account.importableContacts.get(), 5).value?.count, 0)
    }

    func testTheLastSettingsAreForgotten() throws {
        let context = started(), postbox = Self.account.postbox, collection = ApplicationSpecificOrderedItemListCollectionId.settingsSearchRecentItems
        let page = try XCTUnwrap(LoomScreens.controller("settings.root", context: context) as? LoomScreenController)
        _ = page.view
        let view = try XCTUnwrap(page.loomView)
        defer { _ = page }
        func recent() -> Int? { Self.outcome(postbox.transaction { $0.getOrderedListItems(collectionId: collection).count }).value }
        _ = Self.outcome(postbox.transaction { $0.replaceOrderedItemListItems(collectionId: collection, items: [EngineOrderedItemListEntry(id: EngineMemoryBuffer(data: Data(count: 8)), contents: EngineCodableEntry(data: Data()))]) })
        XCTAssertEqual(recent(), 1)
        XCTAssertEqual(LoomAppDataAction.clearRecentSettings.hostKey, "settings.sidebar")
        view.context.libraries.callAction("account.clearRecentSettings", [], LoomCall(origin: view, trust: .app) { _, _ in })
        XCTAssertEqual(recent(), 0)
    }

    func testTheRecorderOfARoundVideoOpensAndEndsTheRecording() throws {
        let context = showAccount(), environment = context.loomUI
        let state = ChatRecordingVideoState(context: context, liveUpload: false, autohold: false)
        var opened: [LoomScreenModal] = [], values: [String: Any] = [:], finish: ((Value) -> Void)?, resets = 0
        let usual = VideoRecorderModal.open
        defer { VideoRecorderModal.open = usual }
        VideoRecorderModal.open = { _, native, onResult in
            (values, finish) = (native, onResult)
            opened.append(LoomScreens.controller("sessions.renamedevice", environment: environment, account: context) as! LoomScreenModal)
            return opened.last
        }
        XCTAssertNil(VideoRecorderModal.current)

        let first = VideoRecorderModal.present(context, state, { _, _ in }, { resets += 1 })
        XCTAssertNotNil(first)
        XCTAssertTrue(VideoRecorderModal.current === first)
        XCTAssertTrue(values["recording"] as? ChatRecordingVideoState === state)
        XCTAssertNotNil(values["submit"])

        finish?("stopped")
        XCTAssertEqual(resets, 0)
        finish?("cancelled")
        XCTAssertEqual(resets, 1)

        let second = VideoRecorderModal.present(context, state, { _, _ in }, {})
        XCTAssertTrue(VideoRecorderModal.current === second)
        XCTAssertFalse(first === second)
    }

    func testAPublicShareInTheStatisticsOpensItsPostOrItsStory() throws {
        let libraries = StartLibraries.registry { _, _ in nil }, post = "message:7:0:5", story = "story:7:9"
        AppLibrary.install(libraries, walletBalance: { _ in .single(nil) })
        libraries.implementSource("stats.post") { _, _, update in
            update(.record(["ready": true, "charts": .list([]), "forwards": .list([post, story].map { .record(["id": .string($0)]) })]))
            return {}
        }
        let context = showAccount(libraries), pages = LoomNavigationHost(LoomScreenHost(frame: .zero), context.window)
        context.bindings = AccountContextBindings(rootNavigation: { pages })
        var posts: [EngineMessage.Id?] = [], stories: [EngineStoryId] = []
        ChatUIHooks.showSingleStory = { _, story, _, _, _ in stories.append(story) }
        AppActions.register(.chatPush) { posts.append($1.0.focus?.messageId) }
        defer {
            AppActions.unregister(.chatPush)
            ChatUIHooks.showSingleStory = { _, _, _, _, _ in }
        }
        let page = try XCTUnwrap(LoomScreens.controller("statistics.message", environment: context.loomUI, account: context, state: ["postId": "message:1:0:1"]) as? LoomScreenController)
        _ = page.view

        page.handle("open", [.string(post)])
        XCTAssertEqual(posts, [EngineMessage.Id(peerId: EnginePeer.Id(7), namespace: 0, id: 5)])
        XCTAssertTrue(stories.isEmpty)
        page.handle("open", [.string(story)])
        XCTAssertEqual(stories, [EngineStoryId(peerId: EnginePeer.Id(7), id: 9)])
        XCTAssertEqual(posts.count, 1)

        let call = LoomCall(origin: page.loomView, send: { _, _ in })
        for wrong in ["", "message", "message:7:0", "message:x:0:5", "message:7:0:x", "message:7:0:5:1", "story:7:x", "story:7:5:1", "photo:7:5"] { libraries.callAction("navigate.forward", [.string(wrong)], call) }
        libraries.callAction("navigate.forward", [], call)
        XCTAssertEqual([posts.count, stories.count], [1, 1])
    }

    private func profilePhotoContext() -> (StartContext, PortableWindow) {
        AppHooks.install { nil }
        let context = showAccount()
        return (context, context.window as! PortableWindow)
    }

    func testTheAvatarConstructorOpensFromTheProfilePhotoAction() throws {
        let (context, window) = profilePhotoContext()
        defer { LoomDocumentModal.presented.forEach { $0.close() } }
        XCTAssertFalse(LoomModals.has(in: window))
        XCTAssertNotNil(AppActions.perform(.featureShowAvatarConstructor, context, (window, { _ in }, { _ in })))
        XCTAssertTrue(Self.wait(10) { LoomModals.has(in: window) })
    }

    func testAFilmForTheProfilePhotoIsCutInAnEditorAndAMissingOneEndsWithAnError() throws {
        let (context, window) = profilePhotoContext()
        defer { LoomDocumentModal.presented.forEach { $0.close() } }
        var states: [VideoAvatarState] = [], subscriptions = DisposableSet()
        defer { subscriptions.dispose() }
        let listen: (Signal<VideoAvatarState, NoError>) -> Void = { subscriptions.add($0.start(next: { states.append($0) })) }

        XCTAssertNotNil(AppActions.perform(.featureSelectVideoAvatar, context, (Self.folder.appendingPathComponent("missing.mp4").path, "", listen, nil)))
        XCTAssertTrue(Self.wait(10) { states == [.error] }, "\(states)")
        XCTAssertFalse(LoomModals.has(in: window))

        try useFilms()
        states = []
        XCTAssertNotNil(AppActions.perform(.featureSelectVideoAvatar, context, (Self.film.path, "", listen, nil)))
        XCTAssertTrue(Self.wait(10) { LoomModals.has(in: window) }, "\(states)")
        XCTAssertEqual(states, [])
    }

    private func protect(_ flags: CachedUserFlags) {
        _ = Self.outcome(Self.account.postbox.transaction { $0.updatePeerCachedData(peerIds: [Self.friend]) { _, _ in CachedUserData().withUpdatedFlags(flags) } })
    }

    func testADownloadStoppedElsewhereEndsTheWaitForAPhotoOfAChatAndForAnAvatar() throws {
        let (context, window) = profilePhotoContext()
        InputDataUIHooks.install(mainWindow: { window })
        let resource = LocalFileMediaResource(fileId: .random(in: 1 ... .max), size: 64)
        let size = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 8, height: 8), resource: resource, progressiveSizes: [], immediateThumbnailData: nil)
        let image = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [size], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let message = Self.outcome(Self.account.postbox.transaction { $0.getMessage(EngineMessage.Id(peerId: Self.friend, namespace: Namespaces.Message.Cloud, id: 2)) }).value ?? nil
        let photo = try ChatPhotoSaveAction.Item(message: XCTUnwrap(message), image: image, representation: size)
        let usual = box.fetchResource
        defer { box.fetchResource = usual }
        var downloads = 0
        var ends: [String] = []
        box.fetchResource = { _, _, _ in
            Signal { _ in
                DispatchQueue.main.async { downloads += 1 }
                return EmptyDisposable
            }
        }
        let photoWait = ChatPhotoSaveAction.path(for: photo, context: context).start(error: { _ in ends.append("photo failed") }, completed: { ends.append("photo") })
        defer { photoWait.dispose() }
        XCTAssertTrue(Self.wait(10) { downloads == 1 })
        box.cancelInteractiveResourceFetch(resource)
        XCTAssertTrue(Self.wait(10) { ends == ["photo"] }, "\(ends)")
        let avatar = FileMediaReference.standalone(media: Self.file("avatar.jpg", resource, "image/jpeg"))
        let avatarWait = (avatarMediaResourcePath(context: context, fileReference: avatar) |> deliverOnMainQueue).start(error: { _ in ends.append("avatar failed") })
        defer { avatarWait.dispose() }
        XCTAssertTrue(Self.wait(10) { downloads == 2 })
        box.cancelInteractiveResourceFetch(resource)
        XCTAssertTrue(Self.wait(10) { ends == ["photo", "avatar failed"] }, "\(ends)")
        box.storeResourceData(resource.id, data: Data([1]), synchronous: true)
        XCTAssertTrue((0 ..< 50).allSatisfy { _ in Self.outcome(avatarMediaResourcePath(context: context, fileReference: avatar) |> map { _ in Thread.isMainThread }).value == false })
        XCTAssertNotNil(Self.outcome(ChatPhotoSaveAction.path(for: photo, context: context)).value)
        protect(.copyProtectionEnabled)
        defer { protect([]) }
        XCTAssertNil(Self.outcome(ChatPhotoSaveAction.path(for: photo, context: context)).value)
    }

    private func useHelpers() -> HeadlessIsolatedHelpers {
        let helpers = HeadlessIsolatedHelpers()
        install(Platform.headless(isolatedHelpers: helpers, input: WindowInput.start()))
        return helpers
    }

    func testAModelStaysAFileWithoutTheHelperThatReadsIt() {
        let helpers = useHelpers()
        AppHooks.install { nil }
        func isShown(_ name: String) -> Bool { ChatModelPreviewHooks.canPreview(Self.file(name, LocalFileMediaResource(fileId: 9_400), "")) }
        XCTAssertFalse(isShown("ring.stl"))
        helpers.handleChannels("ModelPreviewService", ModelPreviewGLTF.host)
        XCTAssertTrue(isShown("ring.stl"))
        XCTAssertFalse(isShown("ring.zip"))
    }

    private static func tile(in view: LoomHostView) -> LoomView? {
        if let view = view as? LoomView, view.runtime.value(of: "snapshot") != nil, view.runtime.value(of: "loaded") != nil { return view }
        return view.subviews.lazy.compactMap { tile(in: $0) }.first
    }

    func testAModelInAChatShowsItsPictureAndOpens() throws {
        guard ProcessInfo.processInfo.environment["TELEGRAM_TEST_ALONE"] != nil else { return try runAlone("testAModelInAChatShowsItsPictureAndOpens") }
        useHelpers().handleChannels("ModelPreviewService", ModelPreviewGLTF.host)
        let pictures = LoomPictureBackends.current, missing = LoomScreenConfiguration.missingLibrary
        defer { (LoomPictureBackends.current, LoomScreenConfiguration.missingLibrary) = (pictures, missing) }
        LoomPictureBackends.current = BlankInkBackend()
        LoomScreenConfiguration.missingLibrary = { _ in }
        StartTheme.install()
        AppHooks.install { nil }
        let window = PortableWindow(size: CGSize(width: 1000, height: 900)), libraries = StartLibraries(Self.shared, window: window), environment = LoomUIEnvironment { libraries.context() }
        InputDataUIHooks.install(mainWindow: { window }, loomEnvironment: { _ in environment })
        installLinks(AppLinks(window: { window }))
        installChatListActions()
        StartApp.installChat()

        let model = Data("solid ring\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 10 0 0\nvertex 0 10 0\nendloop\nendfacet\nendsolid ring\n".utf8), file = Self.file("ring.stl", LocalFileMediaResource(fileId: 9_400), "model/stl")
        let id = EngineMessage.Id(peerId: Self.friend, namespace: Namespaces.Message.Cloud, id: 9_400), postbox = Self.account.postbox
        box.storeResourceData(file.resource.id, data: model, synchronous: true)
        let message = EngineTestStoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: Int32(Date().timeIntervalSince1970), flags: [.Incoming], tags: [.file], globalTags: [], localTags: [], forwardInfo: nil,
                                             authorId: Self.friend, text: "", attributes: [], media: [file])
        _ = Self.outcome(postbox.transaction { $0.addMessages([message], location: .UpperHistoryBlock) })
        defer { _ = Self.outcome(postbox.transaction { $0.deleteMessages([id], forEachMedia: nil) }) }

        let context = StartContext(Self.account, shared: Self.shared, window: window, environment: environment), main = MainWindow(context, window: window, first: nil)
        defer { main.close() }
        window.makeKeyAndOrderFront(nil)
        LoomScreens.open(try XCTUnwrap(LoomScreens.controller("chat.screen", environment: environment, account: context, state: ["peerId": .int(Int(Self.friend.toInt64()))]) as? LoomScreenHost), in: main.pages, animated: false)
        var tile: LoomView?
        XCTAssertTrue(Self.wait {
            tile = Self.tile(in: window.root)
            return tile?.runtime.value(of: "snapshot")?.asString?.isEmpty == false
        })
        XCTAssertEqual(tile?.frame.size, CGSize(width: 320, height: 240))
        XCTAssertEqual(tile?.runtime.value(of: "loaded"), .bool(true))

        let middle = try XCTUnwrap(tile).convert(CGPoint(x: 160, y: 120), to: nil)
        for kind in [PlatformEventKind.mouseDown, .mouseUp] { window.sendEvent(DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: window, clickCount: 1, location: middle)) }
        XCTAssertTrue(Self.wait { LoomModals.controllers(in: window).count == 1 })
        for modal in LoomModals.controllers(in: window) { modal.modal?.close() }
    }

    func testAPastedBitmapBecomesAPNG() throws {
        try needs("ImageDecodeService")
        let bitmap = try XCTUnwrap(Data(base64Encoded: "Qk1GAAAAAAAAADYAAAAoAAAAAgAAAAIAAAABABgAAAAAABAAAADEDgAAxA4AAAAAAAAAAAAAAAD/AAD/AAAAAP8AAP8AAA=="))
        let path = try XCTUnwrap(Self.outcome(putToTemp(imageData: bitmap, compress: false, typeIdentifier: "com.microsoft.bmp")).value)
        defer { try? FileManager.default.removeItem(atPath: path) }
        XCTAssertTrue(path.hasSuffix(".png"), path)
        var pixels: [Data?] = []
        for data in [try Data(contentsOf: URL(fileURLWithPath: path)), bitmap] { isolatedRaster(data: data) { pixels.append($0?.pixels?.premultipliedRGBA) } }
        XCTAssertTrue(Self.wait { pixels.count == 2 })
        XCTAssertNotNil(pixels.first ?? nil)
        XCTAssertEqual(pixels.first, pixels.last)
    }

    func testTheOfflineAccountHoldsStickersEmojiAndGifs() throws {
        struct Held { var packs: [String], stickers: Int, premium: Int, emojiSets: [String], emoji: Int, recent: Int, favourites: Int, gifs: Int }
        let held = try XCTUnwrap(Self.outcome(Self.account.postbox.transaction { transaction -> Held in
            let packs = transaction.getItemCollectionsInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks).compactMap { $0.1 as? StickerPackCollectionInfo }
            let sets = transaction.getItemCollectionsInfos(namespace: Namespaces.ItemCollection.CloudEmojiPacks).compactMap { $0.1 as? StickerPackCollectionInfo }
            let stickers = packs.flatMap { transaction.getItemCollectionItems(collectionId: $0.id).compactMap { $0 as? StickerPackItem } }
            let emoji = sets.flatMap { transaction.getItemCollectionItems(collectionId: $0.id).compactMap { $0 as? StickerPackItem } }
            return Held(packs: packs.map(\.title), stickers: stickers.count, premium: stickers.filter { $0.file.isPremiumSticker }.count, emojiSets: sets.map(\.title), emoji: emoji.filter { $0.file.isCustomEmoji }.count,
                        recent: transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudRecentStickers).count, favourites: transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudSavedStickers).count,
                        gifs: transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudRecentGifs).count)
        }, 120).value)
        XCTAssertEqual(held.packs, ["Lab Stickers"])
        XCTAssertEqual(held.stickers, 6)
        XCTAssertEqual(held.premium, 1)
        XCTAssertEqual(held.emojiSets, ["Lab Emoji"])
        XCTAssertEqual(held.emoji, 4)
        XCTAssertEqual(held.recent, 3)
        XCTAssertEqual(held.favourites, 2)
        XCTAssertEqual(held.gifs, 2)
    }

    private func pluginContext() -> (context: StartContext, pages: LoomNavigationHost) {
        StartStore.install()
        let context = showAccount(), pages = LoomNavigationHost(LoomScreenHost(), context.window)
        context.bindings = AccountContextBindings(rootNavigation: { pages })
        contexts.append(context)
        return (context, pages)
    }

    private func plugins(_ context: StartContext) throws -> TelegramLoomPluginAccount {
        StartPlugins.activate(context, Self.shared)
        return try plugins(of: context)
    }

    private func plugins(of context: StartContext) throws -> TelegramLoomPluginAccount {
        addTeardownBlock { TelegramLoomPlugins.shutdown() }
        TelegramLoomPlugins.load(for: context) { _ in }
        XCTAssertTrue(Self.wait { TelegramLoomPlugins.existing(context) != nil })
        return try XCTUnwrap(TelegramLoomPlugins.existing(context))
    }

    private func installPlugin(_ id: String = "test.clock") throws {
        let helpers = useHelpers()
        helpers.handle(IsolatedHelper.loomCompile.name) { request, answer in
            switch LoomCompileService.answer(request) {
            case let .success(data): answer(.reply(data))
            case let .failure(code): answer(.failure(code))
            }
        }
        helpers.handle("LoomAssetService") { request, answer in
            switch LoomAssetHelperService.answer(request, isCancelled: { false }) {
            case let .success(data): answer(.reply(data))
            case let .failure(code): answer(.failure(code))
            }
        }
        StartStore.install()
        LoomPluginArchive.installAssetService()
        let manifest = #"{"format":1,"id":"\#(id)","name":"Clock","version":"1.0.0","author":"Tests","minimumEngineVersion":"1.0.0","documents":{"main":"documents/main.loom"},"permissions":[{"id":"messages.read","required":true,"reason":"Counts them"}],"extensions":[{"id":"settings","point":"settings","document":"main","title":"Clock"},{"id":"tab","point":"tab","document":"main","title":"Clock"},{"id":"panel","point":"floatingPanel","document":"main","title":"Clock"}]}"#
        let files = ["plugin.json": Data(manifest.utf8), "documents/main.loom": Data("import telegram\nstate messages = [] from telegram.chats.lastMessages(\"\(TelegramLoomPlugins.pluginPeer(Self.friend).id)\", 5)\nText(\"Clock\")".utf8)]
        let folder = Self.folder.appendingPathComponent("clock"), root = URL(fileURLWithPath: Self.account.basePath).appendingPathComponent("loom-plugins"), itemCache = TelegramEngine(account: Self.account).itemCache
        try Self.files.createDirectory(at: folder, withIntermediateDirectories: true)
        var installed: Result<Set<String>, Error>?
        DispatchQueue.global().async {
            let result = Result {
                let registry = try LoomPluginRegistry(root: root, store: { LoomStorePostbox.makeStore(itemCache: itemCache) })
                return try registry.installDevelopment(registry.prepare(LoomPluginPackage(files: files, development: true, compile: LoomPluginPackage.compileInProcess), developmentFolder: folder))
            }
            DispatchQueue.main.async { installed = result }
        }
        XCTAssertTrue(Self.wait { installed != nil })
        XCTAssertEqual(try installed?.get(), ["messages.read"])
    }

    private func photoMessage() throws -> EngineRawMessage {
        let id = EngineMessage.Id(peerId: Self.friend, namespace: Namespaces.Message.Cloud, id: 2)
        return try XCTUnwrap(Self.outcome(TelegramEngine(account: Self.account).withStoredData { $0.message(id) }).value ?? nil)
    }

    private func setFlags(_ flags: EngineMessage.Flags, of message: EngineRawMessage, replacingWith file: TelegramMediaFile? = nil) {
        _ = Self.outcome(TelegramEngine(account: Self.account).messages.debugApplySampleUpdates { transaction in
            transaction.updateMessage(message.id) {
                .update(EngineTestStoreMessage(id: $0.id, customStableId: nil, globallyUniqueId: $0.globallyUniqueId, groupingKey: $0.groupingKey, threadId: $0.threadId, timestamp: $0.timestamp, flags: EngineTestStoreMessageFlags(flags), tags: $0.tags, globalTags: $0.globalTags, localTags: $0.localTags,
                                               forwardInfo: nil, authorId: $0.author?.id, text: $0.text, attributes: $0.attributes, media: file.map { [$0] } ?? $0.media))
            }
        })
    }

    func testAPluginSeesNoSecretChatNoHiddenChatAndNothingInTheHiddenSpace() throws {
        let context = pluginContext().context, runtime = try plugins(context).runtime, friend = TelegramLoomPlugins.pluginPeer(Self.friend), chats = HiddenChatsContext.context(for: Self.account), space = HiddenSpace()
        let backend = try XCTUnwrap(context.loomTelegramReads(chats)()), arguments = try XCTUnwrap(TelegramReadArguments(validating: .chatsLastMessages, values: [.string(friend.id), 2]))
        func messages() -> Int? {
            Self.outcome(Signal<Int, NoError> { subscriber in
                ActionDisposable(action: backend.start(.chatsLastMessages, arguments: arguments, emit: { subscriber.putNext($0.asList?.count ?? 0) }, complete: { subscriber.putCompletion() }))
            }).value
        }
        XCTAssertTrue(Self.wait { runtime.isPeerVisible(friend) })
        XCTAssertTrue(Self.wait { messages() == 2 })
        XCTAssertFalse(runtime.isPeerVisible(LoomPluginPeer(namespace: Namespaces.Peer.SecretChat._internalGetInt32Value(), id: 7)))

        chats.enterPrivate(slot: space)
        _ = Self.outcome(chats.hide([Self.friend]))
        XCTAssertTrue(chats.current.isVisible(Self.friend))
        XCTAssertFalse(runtime.isPeerVisible(friend))

        chats.leavePrivate()
        XCTAssertTrue(Self.wait { !chats.current.isVisible(Self.friend) })
        XCTAssertFalse(runtime.isPeerVisible(friend))
        XCTAssertNotEqual(messages(), 2)

        chats.enterPrivate(slot: space)
        _ = Self.outcome(chats.unhide([Self.friend]))
        chats.leavePrivate()
        XCTAssertTrue(Self.wait { runtime.isPeerVisible(friend) })
    }

    func testPluginsPauseBehindAPasscodeInLockdownModeAndInTheHiddenSpace() throws {
        let (context, pages) = pluginContext(), chats = HiddenChatsContext.context(for: Self.account), isLocked = Promise<Bool>()
        TelegramLoomPlugins.activate(context, passcode: isLocked.get(), host: TelegramLoomPluginHost(publisherKey: nil, repositoryURL: nil))
        let account = try plugins(of: context), runtime = account.runtime
        var notes: [Int] = []
        XCTAssertTrue(Self.wait { chats.isLoaded })
        NotificationCenter.default.post(name: LockdownMode.changed, object: nil)
        XCTAssertFalse(runtime.available)
        isLocked.set(.single(false))
        XCTAssertTrue(Self.wait { runtime.available })

        let changes: [(pause: () -> Void, resume: () -> Void)] = [
            ({ isLocked.set(.single(true)) }, { isLocked.set(.single(false)) }),
            ({ LockdownMode.isEnabled = true }, { LockdownMode.isEnabled = false }),
            ({ chats.enterPrivate(slot: HiddenSpace()) }, { chats.leavePrivate() }),
        ]
        for (index, change) in changes.enumerated() {
            account.interface.showToast = { _ in notes.append(index) }
            change.pause()
            XCTAssertTrue(Self.wait { !runtime.available }, "\(index)")
            LockdownMode.isEnabled = true
            TelegramLoomPlugins.openSettings(context)
            LockdownMode.isEnabled = false
            change.resume()
            XCTAssertTrue(Self.wait { runtime.available }, "\(index)")
        }
        XCTAssertEqual(notes, [1])
        XCTAssertNotEqual((pages.controller as? LoomScreenController)?.screenId, "plugin.settings")
    }

    func testAPluginHearsNothingOfProtectedMessages() throws {
        let account = try plugins(pluginContext().context), message = try photoMessage()
        XCTAssertTrue(Self.wait { account.runtime.isPeerVisible(TelegramLoomPlugins.pluginPeer(Self.friend)) })
        let group = TelegramGroup(id: Self.friend, title: "", photo: [], participantCount: 1, role: .member, membership: .Member, flags: [.copyProtectionEnabled], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        XCTAssertTrue(account.canDispatch(message))
        XCTAssertFalse(account.canDispatch(message.withUpdatedFlags([.Incoming, .CopyProtected])))
        XCTAssertFalse(account.canDispatch(message.withUpdatedPeers(EngineSimpleDictionary([Self.friend: group]))))
        XCTAssertFalse(account.canDispatch(message.withUpdatedAttributes([AutoremoveTimeoutMessageAttribute(timeout: 5, countdownBeginTime: nil)])))
        XCTAssertFalse(account.canDispatch(message.withUpdatedId(id: EngineMessage.Id(peerId: Self.friend, namespace: Namespaces.Message.Local, id: 1))))
        XCTAssertFalse(account.canDispatch(message.withUpdatedId(id: EngineMessage.Id(peerId: EnginePeer.Id(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(7)), namespace: Namespaces.Message.Cloud, id: 1))))
    }

    func testAPluginGetsThePhotoOfAMessageOnlyWhileItIsNotProtected() throws {
        try needs("ImageDecodeService")
        let account = try plugins(pluginContext().context), message = try photoMessage(), id = try XCTUnwrap(TelegramReadMessageID(TelegramLoomPlugins.pluginMessage(message.id).id))
        XCTAssertTrue(Self.wait { account.runtime.isPeerVisible(TelegramLoomPlugins.pluginPeer(Self.friend)) })
        func hasPhoto() -> Bool? {
            Self.outcome(Signal<Bool, NoError> { subscriber in
                let request = account.loadHostImage(.photo(id), maxPixelSize: 32, update: { subscriber.putNext($0 != nil) }, completion: subscriber.putCompletion)
                return ActionDisposable { request?.cancel() }
            }).value
        }
        XCTAssertEqual(hasPhoto(), true)
        setFlags([.Incoming, .CopyProtected], of: message)
        XCTAssertEqual(hasPhoto(), false)
        setFlags(message.flags, of: message)
        XCTAssertEqual(hasPhoto(), true)
        for flags: CachedUserFlags in [.copyProtectionEnabled, .myCopyProtectionEnabled, []] {
            protect(flags)
            XCTAssertEqual(hasPhoto(), flags.isEmpty)
        }
    }

    func testAPluginGetsThePhotoOfAPersonAfterItsPreview() throws {
        try needs("ImageDecodeService")
        let account = try plugins(pluginContext().context), usual = box.fetchResource, resource = LocalFileMediaResource(fileId: .random(in: 1 ... .max))
        let friend = try XCTUnwrap((Self.outcome(Self.account.postbox.transaction { $0.getPeer(Self.friend) }).value ?? nil) as? TelegramUser)
        func update(_ user: TelegramUser) { _ = Self.outcome(Self.account.postbox.transaction { $0.updatePeersInternal([user]) { $1 } }) }
        defer { update(friend); box.fetchResource = usual }
        let download = Promise<EngineMediaResourceDataFetchResult>(), grey = Data([1, 16, 16, 0x28, 0xA2, 0x8A, 0])
        box.fetchResource = { _, _, _ in download.get() |> castError(EngineMediaResourceDataFetchError.self) }
        update(friend.withUpdatedPhoto([TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 64, height: 36), resource: resource, progressiveSizes: [], immediateThumbnailData: grey)]))
        XCTAssertTrue(Self.wait { account.runtime.isPeerVisible(TelegramLoomPlugins.pluginPeer(Self.friend)) })
        var images: [LoomPixelImage?] = [], ended = false
        let request = account.loadHostImage(.avatar(TelegramReadPeerID(namespace: 0, id: 7_770_002)), maxPixelSize: 32, update: { images.append($0) }, completion: { ended = true })
        defer { request?.cancel() }
        XCTAssertTrue(Self.wait { !images.isEmpty })
        XCTAssertFalse(ended)
        download.set(.single(.dataPart(resourceOffset: 0, data: Self.photo, range: 0 ..< Int64(Self.photo.count), complete: true)))
        XCTAssertTrue(Self.wait { ended })
        XCTAssertTrue(images.count == 2 && images.allSatisfy { $0 != nil } && images[0] !== images[1])
    }

    func testPluginsOfTheLastAccountEndWithIt() throws {
        let first = pluginContext().context, second = pluginContext().context, last = try plugins(first)
        XCTAssertTrue(Self.wait { last.runtime.available })

        StartPlugins.activate(second, Self.shared)
        XCTAssertFalse(last.runtime.available)
        XCTAssertNil(TelegramLoomPlugins.existing(first))
        var answers: [Bool] = [], hasSettled = false
        TelegramLoomPlugins.load(for: first) { answers.append($0 == nil) }
        for _ in 0 ..< 2 { TelegramLoomPlugins.load(for: second) { answers.append($0 == nil) } }
        StartPlugins.activate(nil, Self.shared)
        XCTAssertEqual(answers, [true, true, true])
        TelegramLoomPlugins.metadataQueue.async { DispatchQueue.main.async { hasSettled = true } }
        XCTAssertTrue(Self.wait { hasSettled })
        XCTAssertNil(TelegramLoomPlugins.service)
    }

    func testThePageShowsAnInstalledPluginAndAClickRemovesIt() throws {
        try installPlugin()
        let (context, pages) = pluginContext(), account = try plugins(context)
        TelegramLoomPlugins.openSettings(context)
        XCTAssertTrue(Self.wait { (pages.controller as? LoomScreenController)?.screenId == "plugin.settings" })
        let page = try XCTUnwrap(pages.controller as? LoomScreenController)
        let names = { page.loomView?.runtime.value(of: "plugins")?.asList?.map { plugin -> String? in if case let .record(plugin) = plugin { plugin["name"]?.asString } else { nil } } }
        let sheet = { (id: String) in LoomModals.controllers(in: context.window).compactMap { $0 as? LoomScreenModal }.first { $0.screen.screenId == id } }
        _ = page.view
        XCTAssertEqual(names(), ["Clock"])

        page.onEvent?("details", ["test.clock"])
        let details = try XCTUnwrap(sheet("plugin.details"))
        XCTAssertEqual(details.screen.loomView?.runtime.value(of: "selectedID"), "test.clock")
        details.screen.onEvent?("remove", ["test.clock"])
        let question = try XCTUnwrap(sheet("plugin.consent"))
        question.handlePrimary(directInput: true)
        XCTAssertEqual(names(), ["Clock"])

        let click = try XCTUnwrap(DesktopInputEvent(typeMask: PlatformEventKind.mouseUp.mask, kind: .mouseUp, hostWindow: XCTUnwrap(context.window as? PortableWindow), clickCount: 1, location: .zero).loomEvent)
        LoomView.input.handling(click) { question.handlePrimary(directInput: true) }
        XCTAssertTrue(Self.wait { names() == [] && sheet("plugin.details") == nil })
        XCTAssertNil(account.runtime.registry.record("test.clock"))
    }

    func testAPluginTabStandsInTheMainWindowAndOpens() throws {
        try installPlugin("test.tab")
        let context = pluginContext().context, main = MainWindow(context, window: try XCTUnwrap(context.window as? PortableWindow), first: nil), account = try plugins(context)
        defer { main.close(); try? account.runtime.registry.remove("test.tab") }
        XCTAssertTrue(Self.wait { account.runtime.contributions(LoomPluginContext.tab).first.map { account.interface.selectTab?($0) == true } == true })
    }

    func testTheHeaderOfAPluginPanelCarriesItsWindow() throws {
        try needs("LoomCompileService")
        try installPlugin("test.panel")
        let presenter = ShownWindows(), former = LoomPresentedWindow.presenter, runtime = try plugins(pluginContext().context).runtime
        LoomPresentedWindow.presenter = presenter
        defer { LoomPresentedWindow.presenter = former }
        defer { try? runtime.registry.remove("test.panel") }
        XCTAssertTrue(Self.wait { !runtime.contributions(LoomPluginPoint.floatingPanel).isEmpty })
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.floatingPanel).first), parent = PortableWindow(size: CGSize(width: 800, height: 600))
        let panels = LoomPluginPanels(parent: parent, persistence: Self.folder.appendingPathComponent("panels.json"), theme: { .light }, dock: { _, _ in false })
        defer { panels.closeAll() }
        _ = try panels.open(item, session: runtime.open(item, context: .floatingPanel(nil)))
        let panel = try XCTUnwrap(presenter.shown.last as? PortableWindow)
        func press(_ y: CGFloat) { DesktopInputEvent(typeMask: PlatformEventKind.mouseDown.mask, kind: .mouseDown, hostWindow: panel, clickCount: 1, location: CGPoint(x: 60, y: y)).loomEvent.map(panel.deliver) }
        press(200)
        XCTAssertTrue(presenter.carried.isEmpty)
        press(25)
        XCTAssertTrue(presenter.carried.last === panel)
    }

    func testAnInstalledPluginReadsAChatAndNothingOfItWhenItIsHidden() throws {
        try needs("LoomCompileService")
        try installPlugin()
        let runtime = try plugins(pluginContext().context).runtime, chats = HiddenChatsContext.context(for: Self.account), space = HiddenSpace()
        XCTAssertTrue(Self.wait { !runtime.contributions(LoomPluginPoint.settings).isEmpty }, "\(runtime.registry.records.map(\.notice)) \(runtime.available)")
        func messages(_ isRead: (Value?) -> Bool) throws -> Bool {
            let session = try runtime.open(XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first), context: .settings)
            defer { session.cancel() }
            let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 300, height: 300)))
            view.updateNow()
            return Self.wait { isRead(view.runtime.value(of: "messages")) }
        }
        XCTAssertTrue(try messages { $0?.asList?.isEmpty == false })

        chats.enterPrivate(slot: space)
        _ = Self.outcome(chats.hide([Self.friend]))
        chats.leavePrivate()
        XCTAssertTrue(Self.wait { !chats.current.isVisible(Self.friend) && runtime.available })
        XCTAssertTrue(try messages { $0 == .null })

        chats.enterPrivate(slot: space)
        _ = Self.outcome(chats.unhide([Self.friend]))
        chats.leavePrivate()
        XCTAssertTrue(Self.wait { runtime.available })
        try runtime.registry.remove("test.clock")
    }

    func testTheAppTrustsThePublisherOfTheMacApp() throws {
        let settings = try String(contentsOf: URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../Telegram-Mac/common.xcconfig").standardizedFileURL, encoding: .utf8).replacingOccurrences(of: "$(SIMPLE_SLASH)", with: "/")
        XCTAssertTrue(settings.contains("LOOM_PLUGIN_REPOSITORY_URL = " + StartPlugins.repositoryURL + "\n"))
        XCTAssertTrue(settings.contains("LOOM_PLUGIN_PUBLISHER_KEY = " + StartPlugins.publisherKey + "\n"))
    }

    private func started() -> StartContext {
        StartTheme.install()
        let window = PortableWindow(size: CGSize(width: 800, height: 600)), libraries = StartLibraries(Self.shared, window: window), navigation = LoomNavigationHost(LoomScreenHost(frame: .zero), window)
        let context = StartContext(Self.account, shared: Self.shared, window: window, environment: LoomUIEnvironment { libraries.context() })
        context.bindings = AccountContextBindings(rootNavigation: { navigation })
        return context
    }

    private func crash(_ context: StartContext) throws -> CrashReportStore {
        XCTAssertNotNil(AppActions.perform(.chatListCrashReportCard, context, ()))
        let folder = Self.folder.appendingPathComponent(UUID().uuidString)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: folder.lastPathComponent))
        let store = CrashReportStore(handledKey: "handled", directory: folder, executablePath: "/Telegram", defaults: defaults, now: .distantPast)
        try Self.files.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock {
            UserDefaults.standard.removePersistentDomain(forName: folder.lastPathComponent)
            AppHooks.installCrashReportCard(channel: "portable")
        }
        let report = #"{"bug_type":"309","incident_id":"last"}"# + "\n" + #"{"procPath":"/Telegram"}"#
        try Data(report.utf8).write(to: folder.appendingPathComponent("Telegram-last.ips"))
        AppHooks.installCrashReportCard(channel: "portable", others: [CrashedProgram(reports: store, title: { _ in "Test" }, caption: { _ in "Report" })])
        return store
    }

    private func offeredCard(_ context: StartContext) throws -> ChatListCrashReportCard {
        let cards = try XCTUnwrap(AppActions.perform(.chatListCrashReportCard, context, ()))
        return try XCTUnwrap(Self.outcome(cards |> mapToSignal { card -> Signal<ChatListCrashReportCard, NoError> in card.map { .single($0) } ?? .complete() }).value)
    }

    private func nameTheCrashBot(_ peer: EnginePeer.Id?) throws {
        let entry = try XCTUnwrap(EngineCodableEntry(CachedResolvedByNamePeer(peerId: peer, timestamp: Int32(Date().timeIntervalSince1970))))
        _ = Self.outcome(TelegramEngine(account: Self.account).messages.debugApplySampleUpdates {
            $0.putItemCacheEntry(id: EngineItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.resolvedByNamePeers, key: CachedResolvedByNamePeer.key(name: crashReportsBotUsername)), entry: entry)
        })
    }

    func testTheHostOffersTheReportUntilItIsDismissed() throws {
        let context = started(), store = try crash(context)
        let card = try offeredCard(context)
        XCTAssertEqual(card.id, "last")
        XCTAssertEqual(card.title, "Test")
        XCTAssertEqual(card.info, _NSLocalizedString("CrashReport.CardInfo"))
        XCTAssertEqual(store.scan().map(\.incidentId), ["last"])
        card.dismiss()
        XCTAssertTrue(Self.wait { store.scan().isEmpty })
    }

    func testAClickOpensTheBotAndRequestsTheSendWindow() throws {
        let context = started()
        var opening: ChatOpening?
        AppActions.register(.chatOpen) { _, chat in opening = chat }
        LoomScreenIndex.added["media.preview_sender"] = LoomScreenEntry(source: .binary(try LoomCompiler.compile("meta host = \"TelegramTests.RequestedSendWindow\"\nRect()", trust: .app).encoded()), header: LoomScreenHeader(id: "media.preview_sender"))
        defer { LoomScreenIndex.added["media.preview_sender"] = nil; RequestedSendWindow.chat = nil; ChatLoomScreens.register() }
        try nameTheCrashBot(Self.friend)
        _ = try crash(context)

        try offeredCard(context).action()
        XCTAssertTrue(Self.wait { opening != nil })
        XCTAssertEqual(opening?.location, .peer(Self.friend))
        XCTAssertNil(RequestedSendWindow.chat)
        let page = try XCTUnwrap(LoomScreens.controller("sessions.renamedevice", environment: context.loomUI, account: context) as? LoomScreenModal).screen, chat = ChatInteraction(chatLocation: .peer(Self.friend), context: context)
        opening?.opened(page)
        XCTAssertNil(RequestedSendWindow.chat)
        page.pageSession = OpenedChat(chat)
        opening?.opened(page)
        XCTAssertTrue(RequestedSendWindow.chat === chat)
    }

    func testAClickSaysThatTheBotIsNotThere() throws {
        let context = started(), usual = LoomToast.presentProvider
        var toasts: [String] = []
        LoomToast.presentProvider = { toast, _ in
            toasts.append(toast.text)
            return {}
        }
        defer { LoomToast.presentProvider = usual }
        try nameTheCrashBot(nil)
        _ = try crash(context)

        try offeredCard(context).action()
        XCTAssertTrue(Self.wait { !toasts.isEmpty })
        XCTAssertEqual(toasts, [translate(key: "CrashReport.CouldNotOpenBot", [crashReportsBotUsername])])
    }
}
