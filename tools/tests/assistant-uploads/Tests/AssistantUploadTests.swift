import AppKit
import HarnessCore
import LocalAgent
import XCTest
import zlib

final class AssistantUploadTests: XCTestCase {
    private func image(jpeg: Bool, nearLimit: Bool) throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.setColor(.red, atX: 0, y: 0)
        let image = try XCTUnwrap(bitmap.representation(using: jpeg ? .jpeg : .png, properties: [:]))
        guard nearLimit else { return image }

        let padding = Data(repeating: 0, count: 65532)
        var chunk = Data()
        if jpeg {
            chunk.append(contentsOf: [0xff, 0xfe, 0xff, 0xfe])
            chunk.append(padding)
        } else {
            chunk.append(contentsOf: [0, 0, 0xff, 0xfc])
            let payload = Array("paDd".utf8) + padding
            chunk.append(contentsOf: payload)
            let checksum = UInt32(crc32(0, payload, UInt32(payload.count)))
            for shift in [24, 16, 8, 0] {
                chunk.append(UInt8(truncatingIfNeeded: checksum >> shift))
            }
        }
        let end = jpeg ? 2 : 12
        var data = Data(image.dropLast(end))
        while data.count + chunk.count + end <= LocalAgentUpload.maximumBytes {
            data.append(chunk)
        }
        data.append(image.suffix(end))
        XCTAssertGreaterThan(data.count, UploadStore.maximumBytes - chunk.count)
        return data
    }

    func testFloatingChatUploadsImagesOverTheClientSocket() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("sender")
        LocalAgentFileTransfer.folder = LocalAgentTransferFolder(url: folder)
        defer {
            LocalAgentFileTransfer.forgetPeers()
            LocalAgentFileTransfer.folder = nil
        }
        let journal = Journal(url: nil)
        let link = AgentLink(apiKey: "", sessions: AgentSessions(url: nil), journal: journal) { throw CocoaError(.userCancelled) }
        let pending = PendingRequests(url: nil, journal: journal)
        var hooks = ClientHooks(link: { link })
        hooks.pending = pending
        hooks.updating = { true }
        let uploads = UploadStore(capacity: UploadStore.maximumBytes)
        let socket = URL(fileURLWithPath: "/tmp/assistant-\(UUID().uuidString).sock")
        let server = ClientServer(socketURL: socket, hooks: hooks, journal: journal, uploads: uploads)
        var attempts = 0
        let lock = NSLock()
        server.peerRefusal = { _, _, path in
            if path == "/v1/message" {
                lock.lock()
                attempts += 1
                lock.unlock()
            }
            return nil
        }
        try server.start()
        defer { server.stop() }
        let client = LocalAgentClient(socketPath: socket.path, requirement: nil)
        for jpeg in [false, true] {
            let name = jpeg ? "photo.jpg" : "diagram.png"
            let mime = jpeg ? "image/jpeg" : "image/png"
            for nearLimit in [false, true] {
                let bytes = try image(jpeg: jpeg, nearLimit: nearLimit)
                let attachment = LocalAgentUpload(name: name, mimeType: mime, data: bytes)
                for receiver in [folder, root.appendingPathComponent("other")] {
                    server.transfer = FileTransfer(directory: receiver)
                    _ = try client.status().get()
                    let chat = "100-" + String(pending.all.count + 1)
                    let caption = "Look at " + name
                    let before = lock.withLock { attempts }
                    _ = try client.stream(chatKey: chat, text: caption, own: caption, files: [attachment], onDelta: { _ in }).get()
                    XCTAssertEqual(lock.withLock { attempts } - before, receiver != folder && nearLimit ? 2 : 1)
                    let entries = pending.all.filter { $0.chat == chat }
                    XCTAssertEqual(entries.count, 1)
                    let text = try XCTUnwrap(entries.first?.text)
                    XCTAssertTrue(text.hasPrefix(caption + "\n"))
                    let match = try XCTUnwrap(text.range(of: #"up_[0-9a-f]{16}"#, options: .regularExpression))
                    let upload = try XCTUnwrap(uploads.upload(id: String(text[match])))
                    XCTAssertEqual(upload.name, name)
                    XCTAssertEqual(upload.mimeType, mime)
                    XCTAssertTrue(upload.data == bytes)
                }
            }
        }
    }
}
