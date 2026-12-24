import ClientUploads
import Foundation
import ImageDecodeIsolated
import MediaPlayback
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class AttachmentsTests: XCTestCase {
    private static let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(5))
    private let chat = PeerAndThreadId(peerId: peer, threadId: nil), other = PeerAndThreadId(peerId: peer, threadId: 3)
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 0xFF, 0xD9]), helpers = HeadlessIsolatedHelpers(), panels = FakePanels()
    private lazy var box = MediaBox(basePath: root.appendingPathComponent("media").path, isMainProcess: false)
    private lazy var attachments = make()
    private var refusals: [Attachments.Refusal] = [], refusedChats = Set<PeerAndThreadId>()
    private var answer: ((PhotoRequest) -> HeadlessIsolatedHelpers.Answer)?

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        answer = { [jpeg] in $0.input.starts(with: Data("picture".utf8)) ? EncodedPhoto(width: 1280, height: 720, jpeg: jpeg).map { .reply($0.encode()) } ?? .crash : .failure(.unsupportedInput) }
        helpers.handle(IsolatedHelper.imageDecode.name) { [unowned self] request, reply in reply(PhotoRequest(request.payload).flatMap { self.answer?($0) } ?? .failure(.malformedInput)) }
    }

    override func tearDown() {
        var isOpen = false
        let _ = (box.cacheStorageBox.totalSize() |> deliverOnMainQueue).start(next: { _ in isOpen = true })
        wait("the cache database is open") { isOpen }
        try? FileManager.default.removeItem(at: root)
    }

    private func make(videos: (() -> IsolatedService)? = nil) -> Attachments {
        let platform = Platform.headless(isolatedHelpers: helpers)
        let made = Attachments(box, photos: ImageDecodeIsolatedClient(service: { platform.isolatedService(.imageDecode) }), videos: videos ?? { platform.isolatedService(.mediaPlayback) }, panels: self.panels)
        made.refused = { [weak self] reason, place in
            self?.refusals.append(reason)
            self?.refusedChats.insert(place)
        }
        return made
    }

    private func file(_ name: String, _ content: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(content.utf8).write(to: url)
        return url
    }

    private func wait(_ what: String, line: UInt = #line, until done: () -> Bool) {
        let end = Date().addingTimeInterval(10)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertTrue(done(), what, line: line)
    }

    private func settled(_ count: Int, line: UInt = #line) { wait("\(count) ready", line: line) { attachments.items(chat).count == count && attachments.items(chat).allSatisfy { $0.ready != nil } } }

    private func stored(_ made: Attachment?) -> Data? { made.flatMap { box.completedResourcePath($0.resource) }.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) } }

    private var waiting: [String] { (try? FileManager.default.contentsOfDirectory(atPath: box.basePath + "/outgoing")) ?? [] }

    func testAPhotoIsReencodedAndAFileIsCopied() throws {
        let picture = try file("Lake.JPG", "picture with a place"), notes = try file("notes.txt", "hello")
        attachments.add([picture, notes], to: chat, asPhotos: true)
        XCTAssertEqual(attachments.items(chat).map(\.name), ["Lake.JPG", "notes.txt"])
        XCTAssertNil(attachments.take(chat))
        settled(2)
        try FileManager.default.removeItem(at: notes)
        let taken = try XCTUnwrap(attachments.take(chat))
        XCTAssertEqual(taken.map(\.photo), [PixelDimensions(width: 1280, height: 720), nil])
        wait("the copies move into the cache") { stored(taken[0]) == jpeg && stored(taken[1]) == Data("hello".utf8) }
        XCTAssertEqual(taken.map(\.bytes), [9, 5])
        XCTAssertEqual(waiting, [])
        XCTAssertTrue(attachments.items(chat).isEmpty)
        XCTAssertEqual(refusals, [])
    }

    private func words(_ values: [Int64]) -> Data {
        Data(values.flatMap { value in (0 ..< 8).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } })
    }

    private func videoReply(_ fields: [Int64] = [0, 1080, 1920, 2_750_000, 1, 180, 320]) -> Data { words(fields) + jpeg }

    func testTransportRefusesMalformedVideoProbesAndReplies() throws {
        let probe = words([7, 1, 16])
        func send(_ request: Data, _ reply: Data) throws -> Data {
            let backend = HeadlessIsolatedHelpers()
            backend.handle(IsolatedHelper.mediaPlayback.name) { _, answer in answer(.unchecked(reply)) }
            let service = Platform.headless(isolatedHelpers: backend).isolatedService(.mediaPlayback)
            return try service.submitAndWait(.mediaPlayback, payload: request, timeout: 2)
        }
        for invalid in [words([7, 1]), words([7, 1, 0]), words([7, 1, 4 << 30 + 1]), probe + Data([1])] {
            XCTAssertThrowsError(try send(invalid, videoReply())) { XCTAssertEqual($0 as? IsolatedServiceError, .invalidRequest) }
        }
        for invalid in [words([0]) + Data([1]), words([1, 8, 9]), videoReply([0, 0, 1, 1, 1, 1, 1]), videoReply([0, 1, 1, 0, 1, 1, 1]),
                        videoReply([0, 1, 1, 1, 2, 1, 1]), videoReply() + Data(repeating: 0, count: 128 << 10)] {
            XCTAssertThrowsError(try send(probe, invalid)) { XCTAssertEqual($0 as? IsolatedServiceError, .invalidReply) }
        }
        for valid in [words([1, 8, 8]), videoReply()] { XCTAssertEqual(try send(probe, valid), valid) }
        XCTAssertEqual(try send(words([6, 1]), words([0])), words([0]))
    }

    private func acceptVideos() {
        helpers.handle(IsolatedHelper.mediaPlayback.name) { [reply = videoReply()] request, answer in
            answer(.reply(request.payload.first == 7 ? reply : Data(repeating: 0, count: 8)))
        }
    }

    func testPreparedVideosKeepTheOriginalAndCacheASeparateThumbnail() throws {
        acceptVideos()
        let movie = try file("Walk.MP4", "movie")
        attachments.add([movie], to: chat, asPhotos: true)
        settled(1)
        try FileManager.default.removeItem(at: movie)
        let ready = try XCTUnwrap(attachments.items(chat).first?.ready)
        XCTAssertEqual(try Data(contentsOf: attachments.previewFile(ready)), jpeg)
        let taken = try XCTUnwrap(attachments.take(chat)?.first)
        let video = try XCTUnwrap(taken.media as? TelegramMediaFile)
        XCTAssertEqual(taken.restriction, .banSendVideos)
        XCTAssertTrue(video.isVideo)
        XCTAssertEqual(video.mimeType, "video/mp4")
        XCTAssertEqual(video.dimensions, PixelDimensions(width: 1080, height: 1920))
        XCTAssertTrue(video.attributes.contains(.Video(duration: 2.75, size: PixelDimensions(width: 1080, height: 1920), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: "h264")))
        let poster = try XCTUnwrap(video.previewRepresentations.first)
        XCTAssertEqual(poster.dimensions, PixelDimensions(width: 180, height: 320))
        XCTAssertNotEqual(poster.resource.id, video.resource.id)
        wait("the original and preview move") { stored(taken) == Data("movie".utf8) && box.completedResourcePath(poster.resource) != nil }
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: XCTUnwrap(box.completedResourcePath(poster.resource)))), jpeg)
        attachments.forget([video])
        wait("both copies are gone") { stored(taken) == nil && box.completedResourcePath(poster.resource) == nil }
    }

    func testExplicitFilesAndRejectedVideosStayDocuments() throws {
        let movie = try file("Walk.mp4", "original")
        acceptVideos()
        attachments.add([movie], to: chat, asPhotos: false)
        settled(1)
        let document = try XCTUnwrap(attachments.take(chat)?.first)
        XCTAssertEqual(document.restriction, .banSendFiles)
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.mediaPlayback.name), 0)
        wait("the original moves") { stored(document) == Data("original".utf8) }
        let invalid = videoReply([0, 1080, 1920, 2_750_000, 1, 180, 321])
        helpers.handle(IsolatedHelper.mediaPlayback.name) { _, answer in answer(.reply(invalid)) }
        attachments.add([movie], to: chat, asPhotos: true)
        settled(1)
        let rejected = try XCTUnwrap(attachments.items(chat).first?.ready)
        XCTAssertEqual(rejected.restriction, .banSendFiles)
        XCTAssertNil(rejected.preview)
        XCTAssertEqual(waiting.count, 1)
    }

    func testRemovingAVideoCancelsInspectionAndLeavesNoCopies() throws {
        helpers.handle(IsolatedHelper.mediaPlayback.name) { request, answer in
            if request.payload.first == 6 { answer(.reply(Data(repeating: 0, count: 8))) }
        }
        let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.mediaPlayback)
        var copies: [Int] = []
        attachments = make(videos: { [unowned self] in
            copies.append(self.waiting.count)
            return service
        })
        attachments.add(Array(repeating: try file("Walk.mp4", "movie"), count: 8), to: chat, asPhotos: true)
        wait("inspection starts") { helpers.receivedPayloads(of: IsolatedHelper.mediaPlayback.name).first?.first == 7 }
        attachments.clear(chat)
        attachments.add([try file("next.txt", "1")], to: chat, asPhotos: false)
        settled(1)
        XCTAssertEqual(copies, [1])
        wait("only the next attachment remains") { waiting == attachments.items(chat).map { String($0.id) } }
        XCTAssertEqual(refusals, [])
    }

    #if os(Windows)
    func testAFileOnAShareIsAttached() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "//localhost/C$"), "this computer has no administrative share")
        let notes = try file("notes.txt", "hello")
        attachments.add([URL(fileURLWithPath: "//localhost/" + notes.path.replacingOccurrences(of: ":", with: "$"))], to: chat, asPhotos: true)
        settled(1)
        let taken = try XCTUnwrap(attachments.take(chat)?.first)
        wait("the copy moves into the cache") { stored(taken) == Data("hello".utf8) }
        XCTAssertEqual(refusals, [])
    }
    #endif

    func testAPictureSentAsAFileKeepsItsBytes() throws {
        attachments.add([try file("scan.png", "picture as is")], to: chat, asPhotos: false)
        settled(1)
        let taken = try XCTUnwrap(attachments.take(chat)?.first)
        XCTAssertNil(taken.photo)
        wait("the copy moves") { stored(taken) == Data("picture as is".utf8) }
        XCTAssertEqual(helpers.receivedPayloads(of: IsolatedHelper.imageDecode.name).count, 0)
    }

    func testAPictureTheHelperCannotReadBecomesAFile() throws {
        attachments.add([try file("strip.png", "not a photo")], to: chat, asPhotos: true)
        settled(1)
        XCTAssertNil(attachments.items(chat).first?.ready?.photo)
        XCTAssertEqual(refusals, [])
    }

    func testAPictureThatCannotBecomeAPhotoIsNotSentAsItIs() throws {
        let lake = try file("lake.jpg", "picture"), huge = try file("huge.jpg", "")
        let handle = try FileHandle(forWritingTo: huge)
        try handle.truncate(atOffset: UInt64(ImageDecodeRequest.maximumInputBytes) + 1)
        try handle.close()
        attachments.add([huge], to: chat, asPhotos: true)
        wait("over the helper's input") { refusals == [.notAPhoto(huge)] }
        XCTAssertEqual(helpers.receivedPayloads(of: IsolatedHelper.imageDecode.name).count, 0)
        for failure in [.failure(.resourceLimit), .crash] as [HeadlessIsolatedHelpers.Answer] {
            (refusals, answer) = ([], { _ in failure })
            attachments.add([lake], to: chat, asPhotos: true)
            wait("the helper gives no photo") { refusals == [.notAPhoto(lake)] }
        }
        XCTAssertTrue(attachments.items(chat).isEmpty)
        XCTAssertEqual(waiting, [])
        XCTAssertEqual(refusedChats, [chat])
        attachments.add([lake], to: chat, asPhotos: false)
        settled(1)
        XCTAssertEqual(refusals.count, 1)
    }

    func testAPictureWithoutAFileBecomesAPhoto() throws {
        attachments.add(picture: { Data("picture".utf8) }, to: chat)
        XCTAssertEqual(attachments.items(chat).map(\.name), ["image.png"])
        settled(1)
        let made = try XCTUnwrap(attachments.items(chat).first?.ready)
        XCTAssertEqual(made.photo, PixelDimensions(width: 1280, height: 720))
        XCTAssertEqual(waiting, [String(made.id)])
        attachments.add(picture: { nil }, to: chat)
        wait("nothing to read") { refusals == [.unreadable("image.png")] }
        XCTAssertEqual(attachments.items(chat).count, 1)
    }

    func testAPictureWithoutAFileCanBeSentAsAFile() throws {
        answer = { _ in .failure(.resourceLimit) }
        attachments.add(picture: { Data("long picture".utf8) }, to: chat)
        wait("the question") { refusals.count == 1 }
        guard case let .notAPhoto(file)? = refusals.first else { return XCTFail("\(refusals)") }
        XCTAssertEqual(file.lastPathComponent, "image.png")
        let own = try self.file("own.txt", "kept")
        attachments.add([file], to: chat, asPhotos: false)
        for used in [file, own] { attachments.drop(used) }
        settled(1)
        let made = try XCTUnwrap(attachments.items(chat).first?.ready)
        XCTAssertEqual(try Data(contentsOf: attachments.previewFile(made)), Data("long picture".utf8))
        wait("only the copy is left") { waiting == [String(made.id)] }
        XCTAssertTrue(FileManager.default.fileExists(atPath: own.path))
    }

    func testAPictureIsReadWhileAnotherFileIsPrepared() throws {
        let read = DispatchSemaphore(value: 0)
        answer = { $0.input == Data("slow".utf8) && read.wait(timeout: .now() + 10) == .timedOut ? .crash : .failure(.unsupportedInput) }
        attachments.add([try file("first.png", "slow")], to: chat, asPhotos: true)
        attachments.add(picture: {
            read.signal()
            return Data("second".utf8)
        }, to: chat)
        settled(2)
        XCTAssertEqual(refusals, [])
    }

    func testUnusableFilesAreRefused() throws {
        let folder = root.appendingPathComponent("folder", isDirectory: true), empty = try file("empty.txt", ""), good = try file("good.txt", "1")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        attachments.add([root.appendingPathComponent("missing.txt"), folder, empty, good], to: chat, asPhotos: true)
        settled(1)
        XCTAssertEqual(refusals, [.unreadable("missing.txt"), .unreadable("folder"), .unreadable("empty.txt")])
        XCTAssertEqual(attachments.items(chat).map(\.name), ["good.txt"])
    }

    func testTheSizeLimitCountsTheSentBytes() throws {
        attachments.maximumBytes = 10
        attachments.add([try file("ten.bin", "0123456789"), try file("eleven.bin", "0123456789a"), try file("big.jpg", "picture larger than the limit")], to: chat, asPhotos: true)
        settled(2)
        XCTAssertEqual(refusals, [.tooLarge(10)])
        XCTAssertEqual(attachments.items(chat).map(\.name), ["ten.bin", "big.jpg"])
    }

    func testALinkIsFollowedAndTheOriginalStays() throws {
        let notes = try file("notes.txt", "hello"), link = root.appendingPathComponent("link.txt")
        do {
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: notes)
        } catch {
            throw XCTSkip("links need a privilege on Windows")
        }
        attachments.add([link], to: chat, asPhotos: false)
        settled(1)
        let taken = attachments.take(chat)?.first
        wait("the copy moves") { stored(taken) == Data("hello".utf8) }
        XCTAssertEqual(try Data(contentsOf: notes), Data("hello".utf8))
        XCTAssertEqual(taken?.name, "link.txt")
    }

    func testRemovingDeletesTheCopies() throws {
        attachments.add([try file("a.txt", "a"), try file("b.jpg", "picture"), try file("c.txt", "c")], to: chat, asPhotos: true)
        settled(3)
        let held = attachments.items(chat)
        XCTAssertEqual(waiting.count, 3)
        attachments.remove(held[0].id, from: chat)
        XCTAssertEqual(attachments.items(chat).map(\.name), ["b.jpg", "c.txt"])
        attachments.clear(chat)
        wait("nothing is left") { waiting.isEmpty }
    }

    func testAFileRemovedWhileItIsPreparedLeavesNothing() throws {
        let gate = DispatchSemaphore(value: 0)
        answer = { [jpeg] _ in
            gate.wait()
            return EncodedPhoto(width: 4, height: 4, jpeg: jpeg).map { .reply($0.encode()) } ?? .crash
        }
        attachments.add([try file("lake.jpg", "picture")], to: chat, asPhotos: true)
        let id = try XCTUnwrap(attachments.items(chat).first?.id)
        attachments.remove(id, from: chat)
        gate.signal()
        attachments.add([try file("next.txt", "1")], to: chat, asPhotos: true)
        settled(1)
        wait("the late photo is dropped") { waiting == attachments.items(chat).map { String($0.id) } }
        XCTAssertEqual(attachments.items(chat).map(\.name), ["next.txt"])
    }

    func testCopiesFromAnEarlierRunAreRemoved() throws {
        attachments.add([try file("lake.jpg", "picture"), try file("a.txt", "a")], to: chat, asPhotos: true)
        settled(2)
        XCTAssertEqual(waiting.count, 2)
        attachments = make()
        attachments.add([try file("b.txt", "b")], to: chat, asPhotos: false)
        settled(1)
        XCTAssertEqual(waiting, [String(attachments.items(chat)[0].id)])
    }

    func testForgettingAnUnsentMessageDeletesItsCopies() throws {
        attachments.add([try file("lake.jpg", "picture"), try file("a.txt", "a"), try file("b.txt", "b")], to: chat, asPhotos: true)
        settled(3)
        let taken = try XCTUnwrap(attachments.take(chat))
        wait("the copies move") { taken.allSatisfy { stored($0) != nil } }
        attachments.forget(taken.dropLast().map(\.media))
        wait("two copies are gone") { stored(taken[0]) == nil && stored(taken[1]) == nil }
        XCTAssertEqual(stored(taken[2]), Data("b".utf8))
    }

    func testThePickedFilesGoToTheChatThatAsked() throws {
        attachments.choose(for: chat, asPhotos: true)
        attachments.choose(for: other, asPhotos: false)
        XCTAssertEqual(panels.requests.count, 1)
        XCTAssertEqual(panels.requests[0].allowedContentTypeIdentifiers, ["public.image", "public.movie"])
        XCTAssertTrue(panels.requests[0].allowsMultipleSelection)
        panels.finish(.chosen([try file("a.txt", "a"), try file("b.txt", "b")]))
        settled(2)
        XCTAssertTrue(attachments.items(other).isEmpty)
        attachments.choose(for: other, asPhotos: false)
        XCTAssertNil(panels.requests[1].allowedContentTypeIdentifiers)
        panels.finish(.cancelled)
        settled(2)
        XCTAssertEqual(refusals, [])
    }

    func testOnePhotoIsPickedBesideTheFilesOfTheChats() throws {
        var results: [Result<Attachment, Attachments.Refusal>] = []
        func choose(_ result: PlatformPanelResult<[URL]>) {
            attachments.choosePhoto { results.append($0) }
            panels.finish(result)
        }
        choose(.chosen([try file("a.jpg", "picture")]))
        wait("photo") { results.count == 1 }
        let photo = try XCTUnwrap(try results[0].get())
        XCTAssertEqual([panels.requests[0].allowsMultipleSelection, photo.photo == PixelDimensions(width: 1280, height: 720)], [false, true])
        XCTAssertEqual(waiting, [String(photo.id)])
        attachments.keep(photo)
        wait("kept") { stored(photo) == jpeg && waiting.isEmpty }
        let text = try file("a.txt", "a")
        choose(.chosen([text]))
        wait("not a photo") { results.count == 2 && waiting.isEmpty }
        choose(.cancelled)
        wait("no picker") {
            if results.count == 2 { choose(.failed) }
            return results.count == 3
        }
        XCTAssertEqual(results.dropFirst().map { result -> Attachments.Refusal? in if case let .failure(reason) = result { return reason } else { return nil } }, [.notAPhoto(text), .noPicker])
        XCTAssertTrue(attachments.items(chat).isEmpty && refusals.isEmpty)
    }

    func testAMissingPickerIsReportedAndCanBeTriedAgain() {
        panels.immediate = .failed
        for count in 1 ... 2 {
            attachments.choose(for: chat, asPhotos: false)
            wait("reported") { refusals == Array(repeating: .noPicker, count: count) }
        }
    }

    func testTheMessagesCarryTheCaptionAndReplyOnce() throws {
        attachments.add([try file("lake.jpg", "picture"), try file("Отчёт.PDF", "pdf"), try file("data", "?")], to: chat, asPhotos: true)
        settled(3)
        let reply = MessageId(peerId: Self.peer, namespace: Namespaces.Message.Cloud, id: 12)
        let messages = Attachments.messages(try XCTUnwrap(attachments.take(chat)), caption: "Look", threadId: 3, reply: reply)
        var texts: [String] = [], replies: [MessageId?] = [], media: [Media] = [], threads: [Int64?] = []
        for case let .message(text, _, _, reference, thread, subject, _, group, _, _) in messages {
            texts.append(text)
            threads.append(thread)
            replies.append(subject?.messageId)
            media += (reference?.media).map { [$0] } ?? []
            XCTAssertNil(group)
        }
        XCTAssertEqual(texts, ["Look", "", ""])
        XCTAssertEqual(replies, [reply, nil, nil])
        XCTAssertEqual(threads, [3, 3, 3])
        let photo = try XCTUnwrap(media[0] as? TelegramMediaImage), files = media.dropFirst().compactMap { $0 as? TelegramMediaFile }
        XCTAssertEqual(photo.representations.map(\.dimensions), [PixelDimensions(width: 1280, height: 720)])
        XCTAssertEqual(files.map(\.fileName), ["Отчёт.PDF", "data"])
        XCTAssertEqual(files.map(\.mimeType), ["application/pdf", "application/octet-stream"])
        XCTAssertEqual(files.map(\.size), [3, 1])
    }

    func testAlbumsKeepTheirOrderReplyAndCaptionAcrossAFile() throws {
        acceptVideos()
        let photo = try file("lake.jpg", "picture"), video = try file("movie.mp4", "movie")
        attachments.add([photo, video], to: chat, asPhotos: true)
        attachments.add([video], to: chat, asPhotos: false)
        attachments.add([video, photo], to: chat, asPhotos: true)
        settled(5)
        let files = try XCTUnwrap(attachments.take(chat)), reply = MessageId(peerId: Self.peer, namespace: Namespaces.Message.Cloud, id: 12)
        XCTAssertTrue(Attachments.exceedsSlowMode(files, forwards: 0))
        let bold = MessageTextEntity(range: 0 ..< 4, type: .Bold)
        let messages = Attachments.messages(files, caption: "Lake", entities: [bold], threadId: nil, reply: reply)
        XCTAssertEqual(messages.count, files.count)
        var groups: [Int64?] = []
        for (index, (message, file)) in zip(messages, files).enumerated() {
            guard case let .message(text, attributes, _, reference, _, subject, _, group, _, _) = message else { return XCTFail("Expected an attachment") }
            let resource = (reference?.media as? TelegramMediaImage)?.representations.first?.resource ?? (reference?.media as? TelegramMediaFile)?.resource
            XCTAssertEqual(resource?.id, file.resource.id)
            XCTAssertEqual(text, index == 0 ? "Lake" : "")
            XCTAssertEqual(attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.flatMap(\.entities), index == 0 ? [bold] : [])
            XCTAssertEqual(subject?.messageId, index < 2 ? reply : nil)
            groups.append(group)
        }
        let first = try XCTUnwrap(groups.first ?? nil), last = try XCTUnwrap(groups.last ?? nil)
        XCTAssertNotEqual(first, last)
        XCTAssertEqual(groups, [first, first, nil, last, last])
    }

    func testSlowModeCountsAnAlbumOnceAndKeepsForwardsSeparate() throws {
        acceptVideos()
        attachments.add([try file("movie.mp4", "movie")] + Array(repeating: try file("lake.jpg", "picture"), count: 10), to: chat, asPhotos: true)
        settled(11)
        let files = try XCTUnwrap(attachments.take(chat)), album = Array(files.prefix(10))
        XCTAssertFalse(Attachments.exceedsSlowMode(album, forwards: 0))
        XCTAssertTrue(Attachments.exceedsSlowMode(album, forwards: 1))
        XCTAssertTrue(Attachments.exceedsSlowMode(files, forwards: 0))
        var groups: [Int64?] = []
        for case let .message(_, _, _, _, _, _, _, group, _, _) in Attachments.messages(files, caption: "", threadId: nil, reply: nil) { groups.append(group) }
        let first = try XCTUnwrap(groups.first ?? nil)
        XCTAssertEqual(groups, Array<Int64?>(repeating: first, count: 10) + [nil])
    }

    func testEveryTopicHoldsItsOwnFilesUntilTheChatIsLeft() throws {
        attachments.add([try file("a.txt", "a")], to: chat, asPhotos: false)
        attachments.add([try file("b.txt", "b")], to: other, asPhotos: false)
        wait("both are ready") { [chat, other].allSatisfy { attachments.items($0).first?.ready != nil } }
        XCTAssertEqual(attachments.items(other).map(\.name), ["b.txt"])
        attachments.clear(other)
        XCTAssertEqual(attachments.items(chat).map(\.name), ["a.txt"])
        attachments.add([try file("c.txt", "c")], to: other, asPhotos: false)
        attachments.clear(Self.peer)
        XCTAssertTrue([chat, other].allSatisfy { attachments.items($0).isEmpty })
        wait("no copies are left") { waiting.isEmpty }
    }

    func testUploadSharesStayFullUntilTheMessageIsSent() {
        let active = ValuePromise<[MessageId: Float]>([:]), uploads = Uploads(active.get()), id = MessageId(peerId: Self.peer, namespace: Namespaces.Message.Local, id: 1)
        var settled: [Bool] = []
        uploads.changed = { settled.append($0) }
        XCTAssertEqual(uploads.share(id), 0)
        active.set([id: 0.25])
        wait("a quarter") { uploads.share(id) == 0.25 }
        for part in [0.2501, 0.2599, 0.5] as [Float] { active.set([id: part]) }
        wait("half") { uploads.share(id) == 0.5 }
        active.set([:])
        wait("full") { uploads.share(id) == 1 }
        active.set([id: 0.25])
        wait("again") { uploads.share(id) == 0.25 }
        XCTAssertEqual(settled, [true, false, true, true])
    }
}

private final class FakePanels: PlatformFilePanels, PlatformPanel {
    var immediate: PlatformPanelResult<[URL]>?
    var requests: [PlatformOpenPanelRequest] = []
    private var pending: ((PlatformPanelResult<[URL]>) -> Void)?

    func finish(_ result: PlatformPanelResult<[URL]>) {
        pending?(result)
        pending = nil
    }

    func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        requests.append(request)
        pending = completion
        immediate.map(finish)
        return self
    }

    func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel { self }
    func cancel() {}
}
