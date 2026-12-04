import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class SecretChatKeyFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "nothing until the secret chat has a key fingerprint",
        "the 264 pt identicon from the SHA-1 and SHA-256 fingerprints, the four hex lines in the code font, centred",
        "EncryptionKey.Description with the participant's short name twice, bold names, grey",
        "title Telegram.SecretChatKeyViewController; pushed with a back button; analytics screen peer_info.encryption_key",
    ]

    private func runtime(update: @escaping (@escaping (Value) -> Void) -> Void) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.secretkey.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("secretChatKey.state") { _, _, push in
            update(push)
            return {}
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.encryption_key"))
        XCTAssertEqual(document.title, "Telegram.SecretChatKeyViewController")
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    func testShowsKeyOnceReady() throws {
        var push: ((Value) -> Void)?
        let runtime = try runtime(update: { push = $0 })
        XCTAssertNil(element(runtime, "identicon"))
        push?(.record(["ready": .bool(true), "image": .string("secretChatKey:identicon:ab"), "hex": .string("a\nb\nc\nd"), "title": .string("Alice")]))
        _ = runtime.flush()
        XCTAssertEqual(element(runtime, "identicon")?.style.image, "secretChatKey:identicon:ab")
        XCTAssertEqual(element(runtime, "hex")?.style.text, "a\nb\nc\nd")
        XCTAssertEqual(element(runtime, "description")?.style.text, "EncryptionKey.Description")
    }
}
