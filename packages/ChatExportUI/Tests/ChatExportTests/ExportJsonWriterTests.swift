import ExportArchive
import Foundation
import XCTest
import TelegramCore
@testable import ChatExport

final class ExportJsonWriterTests: XCTestCase {
    func testEmptyLargeAndUnicodeTextIsWrittenWhole() throws {
        let directory = makeDirectory()
        let large = String(repeating: "Привет 🌍 \"q\" \\ / ", count: 120_000)
        let writer = ExportJsonWriter(baseURL: directory)
        try writer.begin(about: "")
        writer.writeSection("empty", object: [String: Any]())
        writer.beginChats(about: "Чаты")
        writer.beginChat(name: "", type: "personal_chat", id: 0)
        writer.appendMessage(["id": 1, "text": ""])
        writer.appendMessage(["id": 2, "text": large])
        writer.endChat()
        let url = writer.finish()
        XCTAssertNil(writer.writeError)
        let data = try Data(contentsOf: url)
        XCTAssertGreaterThan(data.count, large.utf8.count)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["about"] as? String, "")
        let chats = try XCTUnwrap(root["chats"] as? [String: Any])
        XCTAssertEqual(chats["about"] as? String, "Чаты")
        let list = try XCTUnwrap(chats["list"] as? [[String: Any]])
        let messages = try XCTUnwrap(list.first?["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["text"] as? String }, ["", large])
    }

    func testPackedRecordWritesTheSameBytesAsTheDictionaryWriter() throws {
        let old = ExportJsonWriter(baseURL: makeDirectory()), new = ExportJsonWriter(baseURL: makeDirectory())
        for writer in [old, new] {
            try writer.begin(about: "Fixture")
            writer.beginChats(about: "Chats")
            writer.beginChat(name: "Room", type: "private_group", id: 8)
        }
        let text = "Go 👍", entities = [
            MessageTextEntity(range: 0 ..< 2, type: .TextUrl(url: "https://example.com")),
            MessageTextEntity(range: 3 ..< 5, type: .CustomEmoji(stickerPack: nil, fileId: 77)),
        ]
        let model = ExportMessageModel(id: 17, timestamp: 0, authorName: "Ada", forwardedFrom: "", replyToId: -7, editedSuffix: "edited",
            media: [.photo(src: "a.jpg", width: 5, height: 6), .video(thumb: "b.jpg", src: "b.mp4", duration: "0:05", width: 7, height: 8),
                    .unavailable(.voice(src: nil, status: "0:04")), .webpage(siteName: nil, title: "", text: nil, url: nil, photo: "c.jpg", accent: nil)],
            signature: "署名")
        let prefix = "chats/0000_A/"
        let rich: (Bool, [(String, (String, String), ExportMediaRender)]) = (false, [("map", ("caption", "credit"), .location(latitude: 1.5, longitude: 2.5, title: "Location", address: nil))])
        new.appendPackedMessage(ChatExportRun.jsonRecord(model, body: ChatExportHtmlWriter.encodeEntities(text: text, entities: entities), prefix: prefix, rich: rich))
        old.appendMessage([
            "id": 17, "date": isoDate(0), "date_unixtime": "0", "type": "message", "from": "Ada", "forwarded_from": "",
            "reply_to_message_id": -7, "edited": true, "signature": "署名", "text": text,
            "text_entities": [["type": "text_link", "text": "Go", "href": "https://example.com"], ["type": "plain", "text": " "], ["type": "custom_emoji", "text": "👍", "document_id": 77]],
            "photo": prefix + "a.jpg", "width": 7, "height": 8, "file": "(File unavailable, please try again later)",
            "media_type": "voice_message", "thumbnail": prefix + "b.jpg", "duration": "0:05", "status": "0:04",
            "webpage": ["title": "", "photo": prefix + "c.jpg"],
            "rich_message": ["part": true, "blocks": [["type": "map", "caption": ["text": "caption", "credit": "credit"],
                 "location_information": ["latitude": 1.5, "longitude": 2.5, "title": "Location"]]]],
        ])
        new.appendPackedMessage(ChatExportRun.jsonHeader(id: 18, timestamp: 1, action: "left"))
        old.appendMessage(["id": 18, "date": isoDate(1), "date_unixtime": "1", "type": "service", "action": "left"])
        for writer in [old, new] { writer.endChat() }
        XCTAssertEqual(try Data(contentsOf: old.finish()), try Data(contentsOf: new.finish()))
        XCTAssertNil(old.writeError); XCTAssertNil(new.writeError)
    }

    func testLinkPreviewPhotoPathStartsAtTheChatFolder() {
        let render = ExportMediaRender.webpage(siteName: nil, title: nil, text: nil, url: nil, photo: "webpage_thumbs/a.jpg", accent: nil)
        let json = ChatExportRun.jsonMedia(render, prefix: "chats/0000_A/")
        XCTAssertEqual((json["webpage"] as? [String: Any])?["photo"] as? String, "chats/0000_A/webpage_thumbs/a.jpg")
    }

    func testMediaThatWasNotDownloadedIsStillDescribed() {
        let note = "(File not included. Change data exporting settings to download.)"
        let cases: [(ExportMediaRender, [String: Any])] = [
            (.photo(src: nil, width: 640, height: 480), ["photo": note, "width": 640, "height": 480]),
            (.photo(src: "photos/a.jpg", width: nil, height: nil), ["photo": "chats/0000_A/photos/a.jpg"]),
            (.video(thumb: "thumbs/a.jpg", src: nil, duration: "0:05", width: nil, height: nil), ["file": note, "media_type": "video_file", "thumbnail": "chats/0000_A/thumbs/a.jpg", "duration": "0:05"]),
            (.gif(thumb: nil, src: nil), ["file": note, "media_type": "animation"]),
            (.roundVideo(thumb: nil, src: nil, duration: nil), ["file": note, "media_type": "video_message"]),
            (.sticker(src: nil, thumb: nil, width: nil, height: nil, emoji: "🌍"), ["file": note, "media_type": "sticker", "sticker_emoji": "🌍"]),
            (.sticker(src: nil, thumb: "a.jpg", width: 32, height: 32, emoji: nil), ["file": note, "media_type": "sticker", "thumbnail": "chats/0000_A/a.jpg", "width": 32, "height": 32]),
            (.sticker(src: "a.webp", thumb: "a.jpg", width: nil, height: nil, emoji: nil), ["file": "chats/0000_A/a.webp", "media_type": "sticker"]),
            (.voice(src: nil, status: "0:05"), ["file": note, "media_type": "voice_message", "status": "0:05"]),
            (.audio(src: nil, title: "Song", status: "3 MB"), ["file": note, "media_type": "audio_file", "title": "Song", "status": "3 MB"]),
            (.file(src: nil, thumb: nil, title: "a.pdf", status: "9 MB"), ["file": note, "file_name": "a.pdf", "status": "9 MB"]),
        ]
        for (render, expected) in cases {
            XCTAssertEqual(ChatExportRun.jsonMedia(render, prefix: "chats/0000_A/") as NSDictionary, expected as NSDictionary)
        }
    }

    func testLargeMultibyteStringKeepsItsExactBytes() throws {
        let directory = makeDirectory()
        let text = String(repeating: "Ж字🌍é", count: 200_000)
        let writer = ExportJsonWriter(baseURL: directory)
        try writer.begin(about: text)
        let url = writer.finish()
        XCTAssertNil(writer.writeError)
        XCTAssertTrue(try Data(contentsOf: url) == Data("{\n\"about\": \"\(text)\"\n}\n".utf8))
    }

    func testInterruptedPartialWritesKeepEveryByteInOrder() throws {
        #if !os(Windows)
        var action = sigaction()
        #if os(macOS)
        action.__sigaction_u.__sa_handler = { _ in }
        #else
        action.__sigaction_handler.sa_handler = { _ in }
        #endif
        var previous = sigaction()
        XCTAssertEqual(sigaction(SIGURG, &action, &previous), 0)
        defer { sigaction(SIGURG, &previous, nil) }
        #endif

        let text = String(repeating: "Ж字🌍é", count: 100_000)
        let pipe = Pipe()
        let finished = DispatchSemaphore(value: 0)
        #if !os(Windows)
        let started = DispatchSemaphore(value: 0)
        var writer: pthread_t?
        #endif
        var failure: Error?
        Thread.detachNewThread {
            #if !os(Windows)
            writer = pthread_self()
            started.signal()
            #endif
            do {
                try ExportFiles.writeBytes(Array(text.utf8), to: pipe.fileHandleForWriting)
            } catch {
                failure = error
            }
            pipe.fileHandleForWriting.closeFile()
            finished.signal()
        }
        #if !os(Windows)
        started.wait()
        let thread = try XCTUnwrap(writer)
        #endif
        var received = Data()
        for _ in 0 ..< 20 {
            #if !os(Windows)
            for _ in 0 ..< 3 {
                usleep(2_000)
                XCTAssertEqual(pthread_kill(thread, SIGURG), 0)
            }
            #endif
            received.append(pipe.fileHandleForReading.readData(ofLength: 10_007))
        }
        received.append(pipe.fileHandleForReading.readDataToEndOfFile())
        finished.wait()
        XCTAssertNil(failure)
        XCTAssertTrue(received == Data(text.utf8))
    }

    func testFirstFailureStaysReportedAndStopsTheFile() throws {
        let directory = makeDirectory()
        let writer = ExportJsonWriter(baseURL: directory)
        try writer.begin(about: "Чаты")
        let url = directory.appendingPathComponent("result.json")
        let written = try Data(contentsOf: url)
        let original = try XCTUnwrap(writer.handle)
        let first = try writer.withReadOnlyOutput(at: url) {
            writer.writeSection("contacts", object: ["name": "Ж🌍"])
            return try XCTUnwrap(writer.writeError as NSError?)
        }
        assertExportWriteDenied(first)
        XCTAssertTrue(writer.handle === original)
        writer.beginChats(about: "Чаты")
        XCTAssertEqual(writer.finish().path, url.path)
        XCTAssertTrue(writer.writeError as NSError? === first)
        XCTAssertEqual(try Data(contentsOf: url), written)
    }

    func testMissingHandleIsIgnoredWithoutAnError() throws {
        let directory = makeDirectory()
        let writer = ExportJsonWriter(baseURL: directory)
        writer.writeSection("contacts", object: [String: Any]())
        XCTAssertNil(writer.writeError)
        try writer.begin(about: "")
        let written = try Data(contentsOf: writer.finish())
        writer.writeSection("contacts", object: [String: Any]())
        XCTAssertNil(writer.writeError)
        XCTAssertEqual(try Data(contentsOf: writer.finish()), written)
    }

    #if os(Windows)
    func testJsonWriterHandlesPathsPastClassicLimit() throws {
        var directory = makeDirectory()
        for _ in 0 ..< 6 {
            directory = directory.appendingPathComponent(String(repeating: "long folder ", count: 5) + "x", isDirectory: true)
        }
        XCTAssertGreaterThan(directory.appendingPathComponent("result.json").path.utf16.count, 260)
        let writer = ExportJsonWriter(baseURL: directory)
        try writer.begin(about: "Long path")
        let url = writer.finish()
        XCTAssertNil(writer.writeError)
        XCTAssertEqual(try Data(contentsOf: url), Data("{\n\"about\": \"Long path\"\n}\n".utf8))
    }
    #endif

    private func makeDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ExportJsonWriterTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }
}

protocol ExportTestWriter: AnyObject {
    var handle: FileHandle? { get set }
}

extension ExportJsonWriter: ExportTestWriter {}
extension ChatExportHtmlWriter: ExportTestWriter {}

extension ExportTestWriter {
    func withReadOnlyOutput<T>(at url: URL, _ write: () throws -> T) throws -> T {
        let output = try XCTUnwrap(handle)
        #if !os(Windows)
        var file = stat(), opened = stat()
        XCTAssertEqual(stat(url.path, &file), 0)
        XCTAssertEqual(fstat(output.fileDescriptor, &opened), 0)
        XCTAssertEqual(opened.st_dev, file.st_dev)
        XCTAssertEqual(opened.st_ino, file.st_ino)
        #endif
        let readOnly = try FileHandle(forReadingFrom: url)
        handle = readOnly
        defer {
            if handle === readOnly {
                readOnly.closeFile()
                handle = output
            } else {
                output.closeFile()
            }
        }
        return try write()
    }
}

func assertExportWriteDenied(_ error: Error, file: StaticString = #filePath, line: UInt = #line) {
    #if os(Windows)
    XCTAssertEqual((error as? CocoaError)?.code, .fileWriteNoPermission, file: file, line: line)
    #else
    XCTAssertEqual((error as NSError).domain, NSPOSIXErrorDomain, file: file, line: line)
    XCTAssertEqual((error as NSError).code, Int(EBADF), file: file, line: line)
    #endif
}

func packedMessages(_ records: [[UInt8]]) -> [[String: Any]] {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    do {
        let writer = ExportJsonWriter(baseURL: directory)
        try writer.begin(about: "")
        writer.beginChats(about: "")
        writer.beginChat(name: "", type: "personal_chat", id: 0)
        records.forEach(writer.appendPackedMessage)
        writer.endChat()
        let url = writer.finish()
        XCTAssertNil(writer.writeError)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let chats = try XCTUnwrap(root["chats"] as? [String: Any])
        let list = try XCTUnwrap(chats["list"] as? [[String: Any]])
        return try XCTUnwrap(list.first?["messages"] as? [[String: Any]])
    } catch { XCTFail("Could not read packed messages: \(error)"); return [] }
}

extension ChatExportRun {
    static func jsonMedia(_ render: ExportMediaRender, prefix: String) -> [String: Any] {
        let model = ExportMessageModel(id: 1, timestamp: 0, media: [render])
        let body = ChatExportHtmlWriter.encodeEntities(text: "", entities: [])
        let messages = packedMessages([jsonRecord(model, body: body, prefix: prefix)])
        XCTAssertEqual(messages.count, 1)
        return messages.first?.filter { !["id", "date", "date_unixtime", "type", "from", "text"].contains($0.key) } ?? [:]
    }
}

extension ChatExportHtmlWriter {
    static func checklistJSON(title: String, items: [(text: String, completed: Bool)]) -> [String: Any] {
        ChatExportRun.jsonMedia(.checklist(title: title, items: items), prefix: "")
    }

    static func unsupportedJSON(title: String, status: String?) -> [String: Any] {
        ChatExportRun.jsonMedia(.unsupported(title: title, status: status), prefix: "")
    }

    static func textEntitiesJSON(text: String, entities: [MessageTextEntity]) -> [[String: Any]] {
        let model = ExportMessageModel(id: 1, timestamp: 0)
        let messages = packedMessages([ChatExportRun.jsonRecord(model, body: encodeEntities(text: text, entities: entities))])
        XCTAssertEqual(messages.count, 1)
        return messages.first?["text_entities"] as? [[String: Any]] ?? []
    }
}
