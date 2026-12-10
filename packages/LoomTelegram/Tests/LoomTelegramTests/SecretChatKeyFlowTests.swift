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
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("secretChatKey.state") { _, _, push in
            update(push)
            return {}
        }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let binary = try XCTUnwrap(LoomScreenBuild.compile(file: path, prelude: prelude, libraries: libraries).binary)
        let document = try Document(data: binary)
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
        push?(.record([
            "sha1": .list((0 ..< 16).map(Value.int)),
            "sha256": .list((240 ..< 272).map { .int($0 % 256) }),
            "peer": .record(["firstName": .string("Alice")]),
            "scale": .double(2),
        ]))
        _ = runtime.flush()
        XCTAssertEqual(element(runtime, "identicon")?.style.image, "secretChatKey:identicon:00 01 02 03 04 05 06 07F0 F1 F2 F3 F4 F5 F6 F7:2")
        XCTAssertEqual(element(runtime, "hex")?.style.text, "00 01 02 03 04 05 06 07\n08 09 0A 0B 0C 0D 0E 0F\nF0 F1 F2 F3 F4 F5 F6 F7\nF8 F9 FA FB FC FD FE FF")
        XCTAssertEqual(element(runtime, "description")?.style.text, "EncryptionKey.Description")
    }
}
