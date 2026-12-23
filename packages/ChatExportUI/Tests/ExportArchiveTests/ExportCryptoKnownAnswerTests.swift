import ContentDigest
import XCTest
@testable import ExportArchive

private func sha256Hex(_ bytes: [UInt8]) -> String {
    return SHA256Digest.hexadecimal(SHA256Digest.hash(bytes))
}

private func pattern(_ count: Int, seed: UInt32) -> [UInt8] {
    var state = seed
    var bytes = [UInt8](repeating: 0, count: count)
    for index in 0 ..< count {
        state = state &* 1_664_525 &+ 1_013_904_223
        bytes[index] = UInt8(truncatingIfNeeded: state >> 24)
    }
    return bytes
}

private let fixedKeys = ExportKeys(encryption: [UInt8](0 ..< 32), authentication: [UInt8](32 ..< 64))
private let fixedExportId = [UInt8](repeating: 0xAB, count: 16)
private let fixedFileId: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
private let fixedNonce: [UInt8] = [9, 8, 7, 6, 5, 4, 3, 2]

private func seal(_ plaintext: [UInt8], index: Int = 7, isLast: Bool = true, nonce: [UInt8]? = fixedNonce) throws -> [UInt8] {
    return try ExportCrypto.seal(plaintext, keys: fixedKeys, exportId: fixedExportId, fileId: fixedFileId, index: index, isLast: isLast, nonce: nonce)
}

final class ExportCryptoKnownAnswerTests: XCTestCase {
    func testKeyDerivationKnownAnswers() throws {
        let salt = [UInt8](0 ..< 16)
        let keys = try ExportCrypto.deriveKeys(password: "Kp7=mXq2!r", salt: salt, iterations: 1_000)
        XCTAssertEqual(ExportCrypto.hex(keys.encryption + keys.authentication), "99d842f997eae17b1b77dba145f66e4f7db070f904ba3ed9bccff4aae79c6259bb97d8b47d17d228fd35488d64b388579ec7ab5c30ff2ac8c66f39ec84ad0817")
        let composed = try ExportCrypto.deriveKeys(password: "Caf\u{E9} \u{1F30D}", salt: salt, iterations: 3)
        let decomposed = try ExportCrypto.deriveKeys(password: "Cafe\u{301} \u{1F30D}", salt: salt, iterations: 3)
        XCTAssertEqual(composed.encryption, decomposed.encryption)
        XCTAssertEqual(composed.authentication, decomposed.authentication)
        XCTAssertEqual(ExportCrypto.hex(composed.encryption + composed.authentication), "f2211b071fc6ca1cc1ba0fcd6380028c562f7adeaea6b1dfcd646f710057dfe24c59235659e07497286589c269091a0a50bfaaec57528c9c5d30cfa87646cd8a")
        XCTAssertThrowsError(try ExportCrypto.deriveKeys(password: "", salt: salt, iterations: 1))
        XCTAssertThrowsError(try ExportCrypto.deriveKeys(password: "x", salt: [], iterations: 1))
        XCTAssertThrowsError(try ExportCrypto.deriveKeys(password: "x", salt: salt, iterations: 0))
    }

    func testAuthenticationMatchesRFC4231() {
        let message = Array("what do ya want for nothing?".utf8)
        let expected = "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
        XCTAssertEqual(ExportCrypto.hex(ExportCrypto.hmac(key: Array("Jefe".utf8), [ExportCrypto.MessagePart(message)])), expected)
        XCTAssertEqual(ExportCrypto.hex(ExportCrypto.hmac(key: Array("Jefe".utf8), [ExportCrypto.MessagePart(message, count: 5), ExportCrypto.MessagePart(Array(message[5...]))])), expected)
        let longKey = [UInt8](repeating: 0xaa, count: 131)
        XCTAssertEqual(ExportCrypto.hex(ExportCrypto.hmac(key: longKey, [ExportCrypto.MessagePart(Array("Test Using Larger Than Block-Size Key - Hash Key First".utf8))])), "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54")
    }

    func testExpandAndPasswordCheckKnownAnswers() {
        let master = [UInt8](100 ..< 132)
        XCTAssertEqual(ExportCrypto.hex(ExportCrypto.expand(master: master, label: ExportCrypto.encryptionKeyLabel)), "0582602bc7b54d538efd77ff756ad835a319f0484a0103ab8cc4b5a61fb1c391")
        XCTAssertEqual(ExportCrypto.hex(ExportCrypto.passwordCheck(keys: fixedKeys, exportId: fixedExportId)), "f821ba4ccbda563b4531fbd6e230a139385a8c138202be37e1e7e3866584ce1d")
    }

    func testSealKnownAnswersAndRoundTrips() throws {
        var fingerprints: [String] = []
        for size in [0, 1, 15, 16, 17, 4_099, 100_003, 1 << 20] {
            let plaintext = pattern(size, seed: UInt32(size))
            let sealed = try seal(plaintext)
            XCTAssertEqual(sealed.count, size + ExportCrypto.overhead)
            XCTAssertEqual(Array(sealed[0 ..< 16]), fixedNonce + [UInt8](repeating: 0, count: 8))
            fingerprints.append("\(size) \(sha256Hex(sealed))")
        }
        XCTAssertEqual(fingerprints, [
            "0 29580d18defe12a99089b4b46107ee4bc638aa710a6deaa9ed6934935c119b7f",
            "1 081d09d402aa00cbe410421375b3793d5830eed57510c9668aa6f9a048357f91",
            "15 2d870687a8a9da7ad9edd242ab9cf3d936260b77b5fa64fcf6f441b09a67c1d5",
            "16 07d11c81c65a501f48d9a02f4fa9c18bb5613d54ac806b55f3415dc4a26efb4a",
            "17 b7a6e366c701f50b76084362a0ee9134aae78372856389c2f434824fc9bf7753",
            "4099 428be8152b9e1c6c6be4352bc6f7e0f78bf81ef410d239726a176a6467e09223",
            "100003 a8bd20ff1a1590b9aa9065c39fb5ab855a1fabce9e148601e914684ade460884",
            "1048576 8f40078d9efd3999f546bdd475b252f3c791bbcdede389b0d533fad73997562a",
        ])
        XCTAssertEqual(sha256Hex(try seal(pattern(5_000, seed: 1), index: 0, isLast: false)), "583aa17df57af2d1f325c89647c8153577c1b432267aa9f54c2cc63fa01193cf")
        XCTAssertEqual(sha256Hex(try seal(pattern(5_000, seed: 1), index: Int(UInt32.max), isLast: true)), "854b2e61ae6b84cbe992615a79440695cedc7abdbe4001962677e1d736827f52")
        let fresh = try seal([1, 2, 3], nonce: nil)
        XCTAssertEqual(fresh.count, 3 + ExportCrypto.overhead)
        XCTAssertEqual(Array(fresh[8 ..< 16]), [UInt8](repeating: 0, count: 8))
    }

    func testChunkScriptAndRandomBytes() throws {
        XCTAssertEqual(String(decoding: ExportCrypto.chunkScript(fileId: "00ff", index: 3, sealed: [0, 1, 2, 255]), as: UTF8.self), "tgx(\"00ff\",3,\"AAEC/w==\");\n")
        XCTAssertEqual(String(decoding: ExportCrypto.chunkScript(fileId: "ab", index: 0, sealed: []), as: UTF8.self), "tgx(\"ab\",0,\"\");\n")
        XCTAssertEqual(try ExportPassword.secureRandomBytes(0), [])
        XCTAssertEqual(try ExportPassword.secureRandomBytes(1).count, 1)
        let random = try ExportPassword.secureRandomBytes(4_096)
        XCTAssertEqual(random.count, 4_096)
        XCTAssertGreaterThan(Set(random).count, 200)
        XCTAssertNotEqual(try ExportPassword.secureRandomBytes(16), try ExportPassword.secureRandomBytes(16))
    }
}

final class EncryptedWebExportWriterBoundsTests: XCTestCase {
    private var workspace: URL!

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory.appendingPathComponent("ExportWriterBounds-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workspace)
    }

    private func makeWriter(chunkSize: Int) throws -> EncryptedWebExportWriter {
        let root = workspace.appendingPathComponent("out-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return try EncryptedWebExportWriter(root: root, keys: fixedKeys, exportId: fixedExportId, chunkSize: chunkSize, isCancelled: { false }, spaceCheckInterval: 1 << 20, checkSpace: {})
    }

    private func reassemble(_ writer: EncryptedWebExportWriter, fileId: [UInt8], chunks: Int) throws -> [UInt8] {
        let idText = ExportCrypto.hex(fileId)
        var result: [UInt8] = []
        for index in 0 ..< chunks {
            let script = String(decoding: try Data(contentsOf: URL(fileURLWithPath: try writer.chunkPath(fileId: idText, index: index))), as: UTF8.self)
            let prefix = "tgx(\"\(idText)\",\(index),\""
            XCTAssertTrue(script.hasPrefix(prefix))
            XCTAssertTrue(script.hasSuffix("\");\n"))
            let encoded = String(script.dropFirst(prefix.count).dropLast(4))
            let sealed = Array(try XCTUnwrap(Data(base64Encoded: encoded)))
            let bodyLength = sealed.count - ExportCrypto.tagLength
            let header = ExportCrypto.header(exportId: fixedExportId, fileId: fileId, index: index, isLast: index == chunks - 1)
            let tag = ExportCrypto.hmac(key: fixedKeys.authentication, [ExportCrypto.MessagePart(header), ExportCrypto.MessagePart(sealed, count: bodyLength)])
            XCTAssertEqual(Array(sealed[bodyLength...]), tag)
            result += try ExportCrypto.ctr(key: fixedKeys.encryption, iv: Array(sealed[0 ..< ExportCrypto.ivLength]), input: Array(sealed[ExportCrypto.ivLength ..< bodyLength]), count: bodyLength - ExportCrypto.ivLength)
        }
        return result
    }

    func testFilesAndDataOfEverySizeRoundTrip() throws {
        let chunkSize = 4_099
        let writer = try makeWriter(chunkSize: chunkSize)
        for size in [0, 1, chunkSize - 1, chunkSize, chunkSize + 1, 3 * chunkSize, 3 * chunkSize + 17] {
            let content = pattern(size, seed: UInt32(size) &+ 9)
            let file = workspace.appendingPathComponent("file-\(size).bin")
            try Data(content).write(to: file)
            let fileId = try writer.newFileId()
            var reported = 0
            let chunks = try writer.encryptFile(at: file, expectedSize: UInt64(size), fileId: fileId, progress: { reported += $0 })
            XCTAssertEqual(chunks, max(1, (size + chunkSize - 1) / chunkSize), "\(size)")
            XCTAssertEqual(reported, size)
            XCTAssertEqual(try reassemble(writer, fileId: fileId, chunks: chunks), content, "\(size)")
            let dataId = try writer.newFileId()
            var padded = Data([0xEE, 0xEE])
            padded.append(contentsOf: content)
            let dataChunks = try writer.encryptData(padded[2...], fileId: dataId)
            XCTAssertEqual(dataChunks, chunks, "\(size)")
            XCTAssertEqual(try reassemble(writer, fileId: dataId, chunks: dataChunks), content, "\(size)")
        }
    }

    func testChangedSizesAreRejected() throws {
        let writer = try makeWriter(chunkSize: 1_000)
        let file = workspace.appendingPathComponent("changing.bin")
        try Data(pattern(2_500, seed: 3)).write(to: file)
        for expected in [UInt64(0), 2_499, 2_501] {
            XCTAssertThrowsError(try writer.encryptFile(at: file, expectedSize: expected, fileId: try writer.newFileId(), progress: { _ in })) { error in
                guard case ExportArchiveError.sizeChanged = error else {
                    return XCTFail("\(error)")
                }
            }
        }
        XCTAssertThrowsError(try writer.encryptFile(at: workspace.appendingPathComponent("missing.bin"), expectedSize: 0, fileId: try writer.newFileId(), progress: { _ in }))
        let path = try writer.chunkPath(fileId: "aa00", index: 0)
        try writer.writeFile(at: path, bytes: Array("first".utf8))
        XCTAssertThrowsError(try writer.writeFile(at: path, bytes: Array("second".utf8)))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), Data("first".utf8))
        let emptyPath = try writer.chunkPath(fileId: "aa01", index: 0)
        try writer.writeFile(at: emptyPath, bytes: [])
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: emptyPath)), Data())
    }
}
