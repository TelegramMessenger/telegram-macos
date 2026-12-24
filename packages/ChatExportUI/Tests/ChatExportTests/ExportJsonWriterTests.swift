import Foundation
import XCTest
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
        var action = sigaction()
        #if os(macOS)
        action.__sigaction_u.__sa_handler = { _ in }
        #else
        action.__sigaction_handler.sa_handler = { _ in }
        #endif
        var previous = sigaction()
        XCTAssertEqual(sigaction(SIGURG, &action, &previous), 0)
        defer { sigaction(SIGURG, &previous, nil) }

        let text = String(repeating: "Ж字🌍é", count: 100_000)
        let pipe = Pipe()
        let started = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        var writer: pthread_t?
        var failure: Error?
        Thread.detachNewThread {
            writer = pthread_self()
            started.signal()
            do {
                try pipe.fileHandleForWriting.writeUTF8(text)
            } catch {
                failure = error
            }
            pipe.fileHandleForWriting.closeFile()
            finished.signal()
        }
        started.wait()
        let thread = try XCTUnwrap(writer)
        var received = Data()
        for _ in 0 ..< 20 {
            for _ in 0 ..< 3 {
                usleep(2_000)
                XCTAssertEqual(pthread_kill(thread, SIGURG), 0)
            }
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
        let output = try OpenOutput(url)

        output.makeUnwritable()
        writer.writeSection("contacts", object: ["name": "Ж🌍"])
        let first = try XCTUnwrap(writer.writeError as NSError?)
        XCTAssertEqual(first.domain, NSPOSIXErrorDomain)
        XCTAssertEqual(first.code, Int(EBADF))

        output.restore()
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

    private func makeDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ExportJsonWriterTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }
}

final class OpenOutput {
    private let descriptor: Int32
    private let original: Int32

    init(_ url: URL) throws {
        var file = stat()
        XCTAssertEqual(stat(url.path, &file), 0)
        let open = (0 ..< getdtablesize()).first { descriptor in
            var candidate = stat()
            return fstat(descriptor, &candidate) == 0 && candidate.st_dev == file.st_dev && candidate.st_ino == file.st_ino
        }
        descriptor = try XCTUnwrap(open)
        original = dup(descriptor)
        XCTAssertGreaterThanOrEqual(original, 0)
    }

    func makeUnwritable() {
        let readOnly = open("/dev/null", O_RDONLY)
        XCTAssertGreaterThanOrEqual(readOnly, 0)
        defer { close(readOnly) }
        XCTAssertEqual(dup2(readOnly, descriptor), descriptor)
    }

    func restore() {
        XCTAssertEqual(dup2(original, descriptor), descriptor)
    }

    deinit {
        close(original)
    }
}
