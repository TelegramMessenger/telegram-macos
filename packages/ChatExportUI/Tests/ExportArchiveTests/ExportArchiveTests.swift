import XCTest
#if os(Windows)
import WinSDK
#endif
@testable import ExportArchive

final class ExportArchiveTests: XCTestCase {
    private var workspace: URL!
    private let fastIterations = 2_000

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory.appendingPathComponent("ExportArchiveTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let workspace = workspace {
            _ = chmodTree(workspace)
            try? FileManager.default.removeItem(at: workspace)
        }
    }

    private func tool(_ name: String) throws -> String {
        #if os(Windows)
        let path = ProcessInfo.processInfo.environment.first { $0.key.uppercased() == "PATH" }?.value ?? ""
        let folders = path.split(separator: ";").map(String.init) + ["C:\\Program Files\\Git\\usr\\bin", "C:\\Program Files\\Git\\mingw64\\bin"]
        let found = folders.filter { !$0.contains("WindowsApps") }.map { $0 + "\\" + name + ".exe" }.first { FileManager.default.isExecutableFile(atPath: $0) }
        return try XCTUnwrap(found, name)
        #else
        return "/usr/bin/" + (name == "python" ? "python3" : name)
        #endif
    }

    private func setWritable(_ url: URL, _ writable: Bool) throws {
        #if os(Windows)
        let access = writable ? ["/remove:d", "*S-1-1-0"] : ["/deny", "*S-1-1-0:(WD,AD)"]
        let icacls = try run(try tool("icacls"), [url.path.replacingOccurrences(of: "/", with: "\\")] + access)
        XCTAssertEqual(icacls.status, 0, String(decoding: icacls.errors, as: UTF8.self))
        #else
        XCTAssertEqual(chmod(url.path, writable ? 0o755 : 0o500), 0)
        #endif
    }

    private func chmodTree(_ url: URL) -> Bool {
        #if !os(Windows)
        let enumerator = FileManager.default.enumerator(atPath: url.path)
        _ = chmod(url.path, 0o755)
        while let next = enumerator?.nextObject() as? String {
            _ = chmod(url.appendingPathComponent(next).path, 0o755)
        }
        #endif
        return true
    }

    private func createDirectoryLink(at link: URL, to target: URL) throws {
        do {
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        } catch {
            #if os(Windows)
            guard ExportFiles.windowsCode(error) == DWORD(ERROR_PRIVILEGE_NOT_HELD) else {
                throw error
            }
            let root = ProcessInfo.processInfo.environment.first { $0.key.uppercased() == "SYSTEMROOT" }?.value ?? "C:\\Windows"
            let result = try run(root + "\\System32\\cmd.exe", ["/d", "/c", "mklink", "/J", link.path.replacingOccurrences(of: "/", with: "\\"), target.path.replacingOccurrences(of: "/", with: "\\")])
            XCTAssertEqual(result.status, 0, String(decoding: result.errors, as: UTF8.self))
            #else
            throw error
            #endif
        }
    }

    private func removeDirectoryLink(_ link: URL) {
        #if os(Windows)
        _ = RemoveDirectoryW(ExportFiles.extendedPath(link.path))
        #else
        try? FileManager.default.removeItem(at: link)
        #endif
    }

    private func directory(_ name: String) throws -> URL {
        let url = workspace.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func randomData(_ count: Int) throws -> Data {
        return Data(try ExportPassword.secureRandomBytes(count))
    }

    private func textData(_ count: Int) -> Data {
        var text = ""
        var line = 0
        while text.utf8.count < count {
            text += "<div class=\"message\" id=\"message\(line)\">Привет, line \(line) — hello</div>\n"
            line += 1
        }
        return Data(text.utf8.prefix(count))
    }

    @discardableResult
    private func makeTree(_ root: URL) throws -> [String: Data] {
        var expected: [String: Data] = [:]
        func put(_ relative: String, _ data: Data) throws {
            let url = root.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            expected[relative.precomposedStringWithCanonicalMapping] = data
        }
        try put("messages.html", textData(200_000))
        try put("empty.txt", Data())
        try put("css/style.css", textData(5_000))
        try put("photos/photo_1.jpg", randomData(300_017))
        try put("chats/0001_Привет 🌍/messages.html", textData(70_001))
        try put("chats/0001_Привет 🌍/files/Cafe\u{301} 日本語.pdf", randomData(1_234))
        try put("chats/0001_Привет 🌍/files/one byte.bin", Data([0x42]))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("video_files"), withIntermediateDirectories: true)
        return expected
    }

    private func readTree(_ root: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            if (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true {
                let relative = String(url.standardizedFileURL.resolvingSymlinksInPath().path.dropFirst(base.count + 1))
                result[relative.precomposedStringWithCanonicalMapping] = try Data(contentsOf: url)
            }
        }
        return result
    }

    private var decryptorPath: String {
        if let path = ProcessInfo.processInfo.environment["TGX_DECRYPTOR"], !path.isEmpty {
            return path
        }
        let source = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        return source.deletingLastPathComponent().appendingPathComponent("../../../../tools/tests/encrypted-export/decrypt_export.py").standardized.path
    }

    private struct Decrypted {
        let status: Int32
        let files: [String: Data]
        let report: [String: Any]
        let errors: String
    }

    private func run(_ tool: String, _ arguments: [String], input: Data? = nil) throws -> (status: Int32, output: Data, errors: Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        #if os(Windows)
        process.environment = ProcessInfo.processInfo.environment.merging(["TGX_OPENSSL": try self.tool("openssl"), "PYTHONUTF8": "1"]) { $1 }
        #endif
        let output = Pipe()
        let errors = Pipe()
        let stdin = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = stdin
        try process.run()
        let writer = DispatchQueue(label: "stdin")
        writer.async {
            if let input = input {
                stdin.fileHandleForWriting.write(input)
            }
            stdin.fileHandleForWriting.closeFile()
        }
        var errorData = Data()
        let reader = DispatchGroup()
        reader.enter()
        DispatchQueue.global().async {
            errorData = errors.fileHandleForReading.readDataToEndOfFile()
            reader.leave()
        }
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        reader.wait()
        process.waitUntilExit()
        return (process.terminationStatus, outputData, errorData)
    }

    private func decrypt(_ export: URL, password: String) throws -> Decrypted {
        XCTAssertTrue(FileManager.default.fileExists(atPath: decryptorPath), decryptorPath)
        let target = try directory("decrypted-\(UUID().uuidString)")
        let result = try run(try tool("python"), ["-I", decryptorPath, export.path, password, target.path])
        let report = (try? JSONSerialization.jsonObject(with: result.output)) as? [String: Any] ?? [:]
        return Decrypted(status: result.status, files: result.status == 0 ? try readTree(target) : [:], report: report, errors: String(decoding: result.errors, as: UTF8.self))
    }

    private func export(_ source: URL, into destination: URL, password: String, chunkSize: Int = 64 * 1024, removesSourceFiles: Bool = false, progress: @escaping (Double) -> Void = { _ in }) throws -> URL {
        return try EncryptedWebExport.write(folder: source, destinationDirectory: destination, baseName: "Telegram Export 2026-11-14 03.50", password: password, removesSourceFiles: removesSourceFiles, chunkSize: chunkSize, iterations: fastIterations, isCancelled: { false }, progress: progress)
    }

    private func configuration(_ export: URL) throws -> [String: Any] {
        let html = try String(contentsOf: export.appendingPathComponent(EncryptedWebExport.viewerFileName), encoding: .utf8)
        let start = html.range(of: "<script type=\"application/json\" id=\"tgx-config\">")!
        let end = html.range(of: "</script>", range: start.upperBound ..< html.endIndex)!
        return try JSONSerialization.jsonObject(with: Data(html[start.upperBound ..< end.lowerBound].utf8)) as! [String: Any]
    }

    private func chunkFiles(_ export: URL) -> [String: [URL]] {
        var result: [String: [URL]] = [:]
        let enumerator = FileManager.default.enumerator(at: export.appendingPathComponent("data"), includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            let parts = url.lastPathComponent.split(separator: ".")
            guard parts.count == 3, parts[2] == "js", let index = Int(parts[1]) else {
                continue
            }
            var list = result[String(parts[0]), default: []]
            while list.count <= index {
                list.append(url)
            }
            list[index] = url
            result[String(parts[0])] = list
        }
        return result
    }

    private func hexBytes(_ text: String) -> [UInt8] {
        var bytes: [UInt8] = []
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            bytes.append(UInt8(text[index ..< next], radix: 16)!)
            index = next
        }
        return bytes
    }

    func testPasswordShapeClassesAndEntropy() throws {
        var seen = Set<String>()
        var counts: [UInt8: Int] = [:]
        for _ in 0 ..< 3000 {
            let password = try ExportPassword.generate()
            XCTAssertEqual(password.count, 10)
            for group in [ExportPassword.uppercase, ExportPassword.lowercase, ExportPassword.digits, ExportPassword.symbols] {
                XCTAssertTrue(password.utf8.contains(where: { group.contains($0) }), password)
            }
            XCTAssertTrue(seen.insert(password).inserted)
            for byte in password.utf8 {
                counts[byte, default: 0] += 1
            }
        }
        XCTAssertEqual(Set(ExportPassword.alphabet).count, ExportPassword.alphabet.count)
        XCTAssertEqual(counts.count, ExportPassword.alphabet.count)
        for ambiguous in "0O1lIo".utf8 {
            XCTAssertFalse(ExportPassword.alphabet.contains(ambiguous))
        }
        for hard in "\"'`\\^~@#$&|<>{}[]/ ".utf8 {
            XCTAssertFalse(ExportPassword.symbols.contains(hard))
        }
    }

    func testPasswordSamplingRejectsBiasedBytes() throws {
        let alphabet = ExportPassword.alphabet
        XCTAssertEqual(ExportPassword.samplingLimit, 252)
        var stream: [UInt8] = [255, 0, 252, 24, 253, 48, 254, 56, 1, 2, 3, 4, 5, 6, 7]
        let password = try ExportPassword.generate(randomBytes: { count in
            let slice = Array(stream.prefix(count))
            stream.removeFirst(min(count, stream.count))
            return slice + [UInt8](repeating: 255, count: count - slice.count)
        })
        let expected = [0, 24, 48, 56, 1, 2, 3, 4, 5, 6].map { alphabet[$0] }
        XCTAssertEqual(Array(password.utf8), expected)
        var attempts = 0
        let retried = try ExportPassword.generate(randomBytes: { count in
            attempts += 1
            if attempts == 1 {
                return [UInt8](repeating: 0, count: count)
            }
            return [0, 24, 48, 56] + [UInt8](repeating: 1, count: count - 4)
        })
        XCTAssertEqual(Array(retried.utf8.prefix(4)), [alphabet[0], alphabet[24], alphabet[48], alphabet[56]])
        XCTAssertGreaterThan(attempts, 1)
        XCTAssertThrowsError(try ExportPassword.generate(randomBytes: { [UInt8](repeating: 0, count: $0) }, maximumAttempts: 5))
    }

    func testKeyDerivationMatchesIndependentImplementations() throws {
        let rfc = try ExportCrypto.deriveKeys(password: "password", salt: Array("salt".utf8), iterations: 1)
        let rfcMaster: [UInt8] = stride(from: 0, to: 64, by: 2).map { offset in
            let hex = "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b"
            let start = hex.index(hex.startIndex, offsetBy: offset)
            return UInt8(hex[start ..< hex.index(start, offsetBy: 2)], radix: 16)!
        }
        XCTAssertEqual(rfc.encryption, ExportCrypto.expand(master: rfcMaster, label: ExportCrypto.encryptionKeyLabel))
        XCTAssertEqual(rfc.authentication, ExportCrypto.expand(master: rfcMaster, label: ExportCrypto.authenticationKeyLabel))
        XCTAssertNotEqual(rfc.encryption, rfc.authentication)
        let salt = [UInt8](0 ..< 16)
        for (password, iterations) in [("Kp7=mXq2!r", 1_000), ("Ab3!efghij", 600_000)] {
            let keys = try ExportCrypto.deriveKeys(password: password, salt: salt, iterations: iterations)
            let script = "import hashlib,hmac,sys;m=hashlib.pbkdf2_hmac('sha256',sys.argv[1].encode(),bytes(range(16)),int(sys.argv[2]),32);sys.stdout.write((hmac.new(m,b'TGX1 encryption key\\x01',hashlib.sha256).digest()+hmac.new(m,b'TGX1 authentication key\\x01',hashlib.sha256).digest()).hex())"
            let result = try run(try tool("python"), ["-I", "-c", script, password, "\(iterations)"])
            XCTAssertEqual(result.status, 0)
            XCTAssertEqual(ExportCrypto.hex(keys.encryption + keys.authentication), String(decoding: result.output, as: UTF8.self))
        }
        XCTAssertThrowsError(try ExportCrypto.deriveKeys(password: "", salt: salt, iterations: 10))
    }

    func testSealedChunkMatchesOpensslAndPythonHmac() throws {
        let keys = ExportKeys(encryption: [UInt8](0 ..< 32), authentication: [UInt8](32 ..< 64))
        let exportId = [UInt8](repeating: 0xAB, count: 16)
        let fileId: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
        let nonce: [UInt8] = [9, 8, 7, 6, 5, 4, 3, 2]
        let plaintext = Array(textData(100_003))
        let sealed = try ExportCrypto.seal(plaintext, keys: keys, exportId: exportId, fileId: fileId, index: 7, isLast: true, nonce: nonce)
        XCTAssertEqual(sealed.count, plaintext.count + 48)
        XCTAssertEqual(Array(sealed[0 ..< 16]), nonce + [UInt8](repeating: 0, count: 8))
        let ciphertext = Data(sealed[16 ..< sealed.count - 32])
        let openssl = try run(try tool("openssl"), ["enc", "-d", "-aes-256-ctr", "-K", ExportCrypto.hex(keys.encryption), "-iv", ExportCrypto.hex(Array(sealed[0 ..< 16])), "-nopad"], input: ciphertext)
        XCTAssertEqual(openssl.status, 0)
        XCTAssertEqual(openssl.output, Data(plaintext))
        let header = Array("TGX1".utf8) + exportId + fileId + [0, 0, 0, 7, 1]
        XCTAssertEqual(ExportCrypto.header(exportId: exportId, fileId: fileId, index: 7, isLast: true), header)
        let script = "import hmac,hashlib,sys;d=sys.stdin.buffer.read();sys.stdout.write(hmac.new(bytes(range(32,64)),d,hashlib.sha256).hexdigest())"
        let mac = try run(try tool("python"), ["-I", "-c", script], input: Data(header + sealed[0 ..< sealed.count - 32]))
        XCTAssertEqual(String(decoding: mac.output, as: UTF8.self), ExportCrypto.hex(Array(sealed[sealed.count - 32 ..< sealed.count])))
        var nonces = Set<[UInt8]>()
        for _ in 0 ..< 64 {
            let fresh = try ExportCrypto.seal([UInt8](repeating: 1, count: 16), keys: keys, exportId: exportId, fileId: fileId, index: 0, isLast: true)
            XCTAssertEqual(Array(fresh[8 ..< 16]), [UInt8](repeating: 0, count: 8))
            nonces.insert(Array(fresh[0 ..< 8]))
        }
        XCTAssertEqual(nonces.count, 64)
    }

    func testRoundTripThroughIndependentDecryptor() throws {
        let source = try directory("staging").appendingPathComponent("ChatExport_Тест", isDirectory: true)
        let expected = try makeTree(source)
        let destination = try directory("out")
        let password = try ExportPassword.generate()
        var reports: [Double] = []
        let url = try export(source, into: destination, password: password, chunkSize: 4099, progress: { reports.append($0) })
        XCTAssertEqual(url.lastPathComponent, "Telegram Export 2026-11-14 03.50")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [url.lastPathComponent])
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: url.path)), [EncryptedWebExport.viewerFileName, EncryptedWebExport.dataFolderName])
        let decrypted = try decrypt(url, password: password)
        XCTAssertEqual(decrypted.status, 0, decrypted.errors)
        XCTAssertEqual(decrypted.files, expected)
        XCTAssertEqual(decrypted.report["entry"] as? String, "messages.html")
        XCTAssertEqual(decrypted.report["unreferenced"] as? [String], [])
        XCTAssertEqual(reports.first, 0)
        XCTAssertEqual(reports.last, 1)
        XCTAssertEqual(reports, reports.sorted())
        let config = try configuration(url)
        XCTAssertEqual((config["kdf"] as? [String: Any])?["iterations"] as? Int, fastIterations)
        XCTAssertEqual((config["kdf"] as? [String: Any])?["name"] as? String, "PBKDF2-HMAC-SHA256+HKDF-Expand")
        XCTAssertEqual(config["chunk"] as? Int, 4099)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.appendingPathComponent("messages.html").path))
    }

    func testDefaultParametersAndLargeFileChunking() throws {
        XCTAssertEqual(EncryptedWebExport.defaultIterations, 600_000)
        XCTAssertEqual(EncryptedWebExport.defaultChunkSize, 4 * 1024 * 1024)
        let source = try directory("staging/Big")
        let big = try randomData(9 * 1024 * 1024 + 7)
        try big.write(to: source.appendingPathComponent("video.mp4"))
        try Data().write(to: source.appendingPathComponent("empty.bin"))
        let password = try ExportPassword.generate()
        let url = try EncryptedWebExport.write(folder: source, destinationDirectory: try directory("out"), baseName: "Telegram Export", password: password, removesSourceFiles: false, isCancelled: { false }, progress: { _ in })
        let config = try configuration(url)
        XCTAssertEqual((config["kdf"] as? [String: Any])?["iterations"] as? Int, 600_000)
        XCTAssertEqual(((config["kdf"] as? [String: Any])?["salt"] as? String).flatMap { Data(base64Encoded: $0) }?.count, 16)
        let chunks = chunkFiles(url)
        let indexId = (config["index"] as? [String: Any])?["id"] as? String
        let counts = chunks.filter { $0.key != indexId }.map { $0.value.count }.sorted()
        XCTAssertEqual(counts, [1, 3])
        for (id, files) in chunks {
            for file in files {
                XCTAssertEqual(file.deletingLastPathComponent().lastPathComponent, String(id.prefix(2)))
                let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
                XCTAssertLessThanOrEqual(size, (EncryptedWebExport.defaultChunkSize + 48 + 2) / 3 * 4 + 64)
            }
        }
        let decrypted = try decrypt(url, password: password)
        XCTAssertEqual(decrypted.status, 0, decrypted.errors)
        XCTAssertEqual(decrypted.files["video.mp4"], big)
        XCTAssertEqual(decrypted.files["empty.bin"], Data())
        XCTAssertTrue(decrypted.report["entry"] is NSNull)
    }

    func testWrongPasswordFailsAtTheIndex() throws {
        let source = try directory("staging/Export")
        try makeTree(source)
        let password = try ExportPassword.generate()
        let url = try export(source, into: try directory("out"), password: password)
        var other = try ExportPassword.generate()
        while other == password {
            other = try ExportPassword.generate()
        }
        for wrong in [other, password.lowercased(), String(password.dropLast()), password + "x"] where wrong != password {
            let result = try decrypt(url, password: wrong)
            XCTAssertEqual(result.status, 3, wrong)
            XCTAssertTrue(result.files.isEmpty)
        }
        let config = try configuration(url)
        let kdf = config["kdf"] as! [String: Any]
        let salt = Array(Data(base64Encoded: kdf["salt"] as! String)!)
        let exportId = hexBytes(config["export"] as! String)
        let rightKeys = try ExportCrypto.deriveKeys(password: password, salt: salt, iterations: fastIterations)
        let wrongKeys = try ExportCrypto.deriveKeys(password: other, salt: salt, iterations: fastIterations)
        XCTAssertEqual(ExportCrypto.hex(ExportCrypto.passwordCheck(keys: rightKeys, exportId: exportId)), kdf["check"] as? String)
        XCTAssertNotEqual(ExportCrypto.hex(ExportCrypto.passwordCheck(keys: wrongKeys, exportId: exportId)), kdf["check"] as? String)
    }

    func testTamperingReorderingAndTruncationAreRejected() throws {
        let source = try directory("staging/Export")
        try randomData(10_000).write(to: source.appendingPathComponent("video.mp4"))
        try randomData(10_000).write(to: source.appendingPathComponent("photo.jpg"))
        try textData(3_000).write(to: source.appendingPathComponent("messages.html"))
        let password = try ExportPassword.generate()
        let original = try export(source, into: try directory("out"), password: password, chunkSize: 2048)
        XCTAssertEqual(try decrypt(original, password: password).status, 0)
        let config = try configuration(original)
        let indexId = (config["index"] as! [String: Any])["id"] as! String
        let files = chunkFiles(original).filter { $0.key != indexId && $0.value.count == 5 }
        XCTAssertEqual(files.count, 2)
        let ids = files.keys.sorted()

        func variant(_ name: String, _ change: (URL, [String: [URL]]) throws -> Void) throws -> Int32 {
            let copy = workspace.appendingPathComponent("variant-\(name)", isDirectory: true)
            try FileManager.default.copyItem(at: original, to: copy)
            try change(copy, chunkFiles(copy))
            return try decrypt(copy, password: password).status
        }

        XCTAssertEqual(try variant("flip") { _, chunks in
            let file = chunks[ids[0]]![2]
            var text = Array(try Data(contentsOf: file))
            text[text.count / 2] = text[text.count / 2] == UInt8(ascii: "A") ? UInt8(ascii: "B") : UInt8(ascii: "A")
            try Data(text).write(to: file)
        }, 4)
        XCTAssertEqual(try variant("reorder") { _, chunks in
            let first = chunks[ids[0]]![1]
            let second = chunks[ids[0]]![2]
            let a = try Data(contentsOf: first)
            let b = try Data(contentsOf: second)
            try Data(String(decoding: b, as: UTF8.self).replacingOccurrences(of: ",2,", with: ",1,").utf8).write(to: first)
            try Data(String(decoding: a, as: UTF8.self).replacingOccurrences(of: ",1,", with: ",2,").utf8).write(to: second)
        }, 4)
        XCTAssertEqual(try variant("swap-files") { _, chunks in
            let mine = chunks[ids[0]]![3]
            let theirs = chunks[ids[1]]![3]
            let text = String(decoding: try Data(contentsOf: theirs), as: UTF8.self).replacingOccurrences(of: ids[1], with: ids[0])
            try Data(text.utf8).write(to: mine)
        }, 4)
        XCTAssertEqual(try variant("truncate-file") { _, chunks in
            try FileManager.default.removeItem(at: chunks[ids[0]]![4])
        }, 4)
        XCTAssertEqual(try variant("truncate-chunk") { _, chunks in
            let file = chunks[ids[1]]![0]
            let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
            let cut = text.index(text.endIndex, offsetBy: -40)
            try Data((String(text[..<cut]) + "\");\n").utf8).write(to: file)
        }, 4)
        XCTAssertEqual(try variant("index-missing") { copy, _ in
            try FileManager.default.removeItem(at: chunkFiles(copy)[indexId]![0])
        }, 4)
        XCTAssertEqual(try variant("config-weakened") { copy, _ in
            let viewer = copy.appendingPathComponent(EncryptedWebExport.viewerFileName)
            let html = try String(contentsOf: viewer, encoding: .utf8).replacingOccurrences(of: "\"iterations\":\(fastIterations)", with: "\"iterations\":1")
            try html.write(to: viewer, atomically: true, encoding: .utf8)
        }, 3)
    }

    func testMultiChunkIndexDetectsDroppedTail() throws {
        let source = try directory("staging/Many")
        for index in 0 ..< 40 {
            try Data([UInt8(index)]).write(to: source.appendingPathComponent("file_with_a_fairly_long_name_\(index).txt"))
        }
        let password = try ExportPassword.generate()
        let url = try export(source, into: try directory("out"), password: password, chunkSize: 256)
        let config = try configuration(url)
        let index = config["index"] as! [String: Any]
        let chunks = index["chunks"] as! Int
        XCTAssertGreaterThan(chunks, 2)
        XCTAssertEqual(try decrypt(url, password: password).status, 0)
        let viewer = url.appendingPathComponent(EncryptedWebExport.viewerFileName)
        let html = try String(contentsOf: viewer, encoding: .utf8).replacingOccurrences(of: "\"chunks\":\(chunks)", with: "\"chunks\":\(chunks - 1)")
        try html.write(to: viewer, atomically: true, encoding: .utf8)
        XCTAssertEqual(try decrypt(url, password: password).status, 4)
    }

    func testNoNamesOrContentLeakIntoTheOutput() throws {
        let root = workspace.appendingPathComponent("ExportStaging.noindex", isDirectory: true)
        let destination = try directory("Downloads")
        let chatTitle = "Secret Ops 🕵️ Чат"
        let folderName = "ChatExport_" + chatTitle
        var secrets: Set<String> = [chatTitle, folderName, "line 1 — hello", "Привет"]
        let password = try ExportPassword.generate()
        let outcome = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: destination, folderName: folderName, password: password, iterations: fastIterations, isCancelled: { false }, produce: { folder in
            guard let tree = try? self.makeTree(folder) else {
                return false
            }
            try? self.textData(3_000).write(to: folder.appendingPathComponent("photos/passport_scan_holiday.pdf"))
            for path in tree.keys {
                for component in path.split(separator: "/") {
                    secrets.insert(String(component))
                }
            }
            secrets.insert("passport_scan_holiday.pdf")
            return true
        }, progress: { _ in })
        guard case let .exported(url) = outcome else {
            return XCTFail("\(outcome)")
        }
        var blobs: [Data] = []
        var names: [String] = []
        let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
        while let item = enumerator?.nextObject() as? URL {
            names.append(item.lastPathComponent)
            if let data = try? Data(contentsOf: item) {
                blobs.append(data)
            }
        }
        XCTAssertGreaterThan(blobs.count, 8)
        var checked = 0
        for secret in secrets {
            for form in Set([secret, secret.precomposedStringWithCanonicalMapping, secret.decomposedStringWithCanonicalMapping]) where form.utf8.count >= 6 {
                for blob in blobs {
                    XCTAssertNil(blob.range(of: Data(form.utf8)), "\(form) leaked")
                }
                XCTAssertFalse(names.contains { $0.contains(form) })
                XCTAssertFalse(url.path.contains(form))
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 8)
        for name in names {
            XCTAssertNotNil(name.range(of: "^(Telegram Export\\.html|data|[0-9a-f]{2}|[0-9a-f]{16}\\.[0-9]+\\.js)$", options: .regularExpression), name)
        }
        let decrypted = try decrypt(url, password: password)
        XCTAssertNotNil(decrypted.files["photos/passport_scan_holiday.pdf"])
    }

    func testViewerPageIsSelfContained() throws {
        let source = try directory("staging/Export")
        try makeTree(source)
        let url = try export(source, into: try directory("out"), password: try ExportPassword.generate())
        let html = try String(contentsOf: url.appendingPathComponent(EncryptedWebExport.viewerFileName), encoding: .utf8)
        XCTAssertFalse(html.contains("http://"))
        XCTAssertFalse(html.contains("https://"))
        XCTAssertFalse(html.contains("fetch("))
        XCTAssertFalse(html.contains("XMLHttpRequest"))
        XCTAssertFalse(html.contains(ExportViewerPage.configurationPlaceholder))
        XCTAssertTrue(html.contains("<title>Telegram Export</title>"))
        XCTAssertTrue(html.contains("Content-Security-Policy"))
        XCTAssertEqual(html.components(separatedBy: "<script").count - 1, 2)
        let injected = ExportViewerPage.html(configuration: "{\"x\":\"</script><script>alert(1)</script>\"}")
        XCTAssertFalse(injected.contains("</script><script>alert(1)"))
        let config = try configuration(url)
        XCTAssertEqual(config["format"] as? Int, 1)
        XCTAssertNotNil((config["export"] as? String)?.range(of: "^[0-9a-f]{32}$", options: .regularExpression))
    }

    func testStagingDirectoryIsPrivateAndSweptByLock() throws {
        let root = workspace.appendingPathComponent("Container/ExportStaging.noindex", isDirectory: true)
        let staging = try ExportStagingDirectory.create(in: root)
        #if !os(Windows)
        var info = stat()
        XCTAssertEqual(lstat(staging.url.path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o700)
        XCTAssertEqual(lstat(root.path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o700)
        #endif
        XCTAssertFalse(ExportLock.isFree(staging.url.appendingPathComponent(".lock").path))

        let destination = try directory("Downloads")
        let leftoverPartial = destination.appendingPathComponent(".Telegram Export.\(UUID().uuidString).partial", isDirectory: true)
        try FileManager.default.createDirectory(at: leftoverPartial.appendingPathComponent("data/ab"), withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: leftoverPartial.appendingPathComponent("data/ab/abababababababab.0.js"))
        try Data().write(to: leftoverPartial.appendingPathComponent(".lock"))
        let legacyPartial = destination.appendingPathComponent(".Telegram Export.\(UUID().uuidString).partial")
        try Data([1, 2, 3]).write(to: legacyPartial)
        let crashed = try makeCrashedStaging(root, recordedPartial: leftoverPartial)
        let crashedLegacy = try makeCrashedStaging(root, recordedPartial: legacyPartial)
        let precious = destination.appendingPathComponent("important.txt")
        try Data("keep".utf8).write(to: precious)
        let crashedWithBadRecord = try makeCrashedStaging(root, recordedPartial: precious)
        let preciousFolder = try directory("Downloads/Telegram Export 2026-11-01 10.00")
        let crashedWithFolderRecord = try makeCrashedStaging(root, recordedPartial: preciousFolder)

        let held = try makeCrashedStaging(root, recordedPartial: nil)
        let holder = try ExportLock(held.appendingPathComponent(".lock").path, creates: false)
        defer {
            holder.discard(held)
        }

        let unlockedFresh = root.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: unlockedFresh, withIntermediateDirectories: false)
        let unrelated = root.appendingPathComponent("keep-me", isDirectory: true)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: false)

        let removed = Set(ExportStagingDirectory.sweep(root: root))
        XCTAssertEqual(removed, [crashed.lastPathComponent, crashedLegacy.lastPathComponent, crashedWithBadRecord.lastPathComponent, crashedWithFolderRecord.lastPathComponent])
        XCTAssertFalse(FileManager.default.fileExists(atPath: crashed.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftoverPartial.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyPartial.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: precious.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: preciousFolder.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: staging.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: held.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unlockedFresh.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))

        let later = Set(ExportStagingDirectory.sweep(root: root, now: Date().addingTimeInterval(3600)))
        XCTAssertEqual(later, [unlockedFresh.lastPathComponent])
        XCTAssertTrue(FileManager.default.fileExists(atPath: staging.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: held.path))

        staging.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.url.path))
    }

    private func makeCrashedStaging(_ root: URL, recordedPartial: URL?) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let directory = root.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("ChatExport_Secret"), withIntermediateDirectories: true)
        try Data("plaintext".utf8).write(to: directory.appendingPathComponent("ChatExport_Secret/messages.html"))
        try Data().write(to: directory.appendingPathComponent(".lock"))
        if let recordedPartial = recordedPartial {
            try Data(recordedPartial.path.utf8).write(to: directory.appendingPathComponent(".partial-path"))
        }
        return directory
    }

    private func stagingEntries(_ root: URL) -> [String] {
        return ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { ExportStagingDirectory.isStagingName($0) }
    }

    private func produceTree(into folder: URL) -> Bool {
        return (try? makeTree(folder)) != nil
    }

    private func isNeutralName(_ name: String) -> Bool {
        return name.range(of: "^Telegram Export [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}\\.[0-9]{2}( [0-9]+)?$", options: .regularExpression) != nil
    }

    func testCrashedStagingIsSweptRegardlessOfProcessIds() throws {
        let root = workspace.appendingPathComponent("ExportStaging.noindex", isDirectory: true)
        let crashed = try makeCrashedStaging(root, recordedPartial: nil)
        XCTAssertEqual(ExportStagingDirectory.sweep(root: root), [crashed.lastPathComponent])
        let destination = try directory("Downloads")
        let outcome = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: destination, folderName: "Export", password: try ExportPassword.generate(), iterations: fastIterations, isCancelled: { false }, produce: { folder in
            return self.produceTree(into: folder)
        }, progress: { _ in })
        guard case .exported = outcome else {
            return XCTFail("\(outcome)")
        }
        XCTAssertEqual(stagingEntries(root), [])
    }

    func testJobSuccessLeavesOnlyTheExport() throws {
        let root = workspace.appendingPathComponent("ExportStaging.noindex", isDirectory: true)
        let destination = try directory("Downloads")
        var stagedFolder: URL?
        var expected: [String: Data] = [:]
        var recorded: [String] = []
        let password = try ExportPassword.generate()
        let outcome = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: destination, folderName: "ChatExport_Test", password: password, chunkSize: 8192, iterations: fastIterations, isCancelled: { false }, produce: { folder in
            stagedFolder = folder
            expected = (try? self.makeTree(folder)) ?? [:]
            return !expected.isEmpty
        }, progress: { _ in
            if let staging = stagedFolder?.deletingLastPathComponent(), let record = try? String(contentsOf: staging.appendingPathComponent(".partial-path"), encoding: .utf8) {
                recorded.append(record)
            }
        })
        guard case let .exported(url) = outcome else {
            return XCTFail("\(outcome)")
        }
        XCTAssertTrue(stagedFolder!.path.hasPrefix(root.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagedFolder!.path))
        XCTAssertEqual(stagingEntries(root), [])
        XCTAssertFalse(recorded.isEmpty)
        XCTAssertTrue(recorded.allSatisfy { EncryptedWebExport.isPartialName(URL(fileURLWithPath: $0).lastPathComponent) && $0.hasPrefix(destination.path) })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [url.lastPathComponent])
        XCTAssertTrue(isNeutralName(url.lastPathComponent), url.lastPathComponent)
        let decrypted = try decrypt(url, password: password)
        XCTAssertEqual(decrypted.status, 0, decrypted.errors)
        XCTAssertEqual(decrypted.files, expected)
    }

    func testSourceFilesAreRemovedAsTheyAreEncrypted() throws {
        let source = try directory("staging/Export")
        try makeTree(source)
        _ = try export(source, into: try directory("out"), password: try ExportPassword.generate(), removesSourceFiles: true)
        XCTAssertEqual(try readTree(source), [:])
    }

    func testJobFailureAndCancelCleanUp() throws {
        let root = workspace.appendingPathComponent("ExportStaging.noindex", isDirectory: true)
        let destination = try directory("Downloads")
        let password = try ExportPassword.generate()

        let failed = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: destination, folderName: "Failed", password: password, iterations: fastIterations, isCancelled: { false }, produce: { folder in
            _ = self.produceTree(into: folder)
            return false
        }, progress: { _ in })
        XCTAssertEqual(failed, .exportFailed)
        XCTAssertEqual(stagingEntries(root), [])

        var cancelled = false
        let cancelledDuringExport = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: destination, folderName: "Cancelled", password: password, iterations: fastIterations, isCancelled: { cancelled }, produce: { folder in
            _ = self.produceTree(into: folder)
            cancelled = true
            return false
        }, progress: { _ in })
        XCTAssertEqual(cancelledDuringExport, .cancelled)
        XCTAssertEqual(stagingEntries(root), [])

        cancelled = false
        var sawPartial = false
        let cancelledDuringWriting = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: destination, folderName: "CancelledWriting", password: password, chunkSize: 4096, iterations: fastIterations, isCancelled: { cancelled }, produce: { folder in
            return self.produceTree(into: folder)
        }, progress: { fraction in
            if fraction > 0.3 && !cancelled {
                sawPartial = ((try? FileManager.default.contentsOfDirectory(atPath: destination.path)) ?? []).contains { EncryptedWebExport.isPartialName($0) }
                cancelled = true
            }
        })
        XCTAssertEqual(cancelledDuringWriting, .cancelled)
        XCTAssertTrue(sawPartial)
        XCTAssertEqual(stagingEntries(root), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [])

        let missing = workspace.appendingPathComponent("does-not-exist", isDirectory: true)
        let noDestination = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: missing, folderName: "Missing", password: password, iterations: fastIterations, isCancelled: { false }, produce: { folder in
            return self.produceTree(into: folder)
        }, progress: { _ in })
        guard case let .failed(error) = noDestination, case .io(_, _, ENOENT) = error else {
            return XCTFail("\(noDestination)")
        }
        XCTAssertEqual(stagingEntries(root), [])

        let readOnly = try directory("ReadOnly")
        try setWritable(readOnly, false)
        defer {
            try? setWritable(readOnly, true)
        }
        let denied = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: readOnly, folderName: "Denied", password: password, iterations: fastIterations, isCancelled: { false }, produce: { folder in
            return self.produceTree(into: folder)
        }, progress: { _ in })
        guard case let .failed(deniedError) = denied else {
            return XCTFail("\(denied)")
        }
        XCTAssertTrue(deniedError.isPermissionDenied, "\(deniedError)")
        XCTAssertEqual(stagingEntries(root), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: readOnly.path), [])

        XCTAssertEqual(EncryptedExportJob.run(stagingRoot: root, destinationDirectory: destination, folderName: "Empty", password: "", isCancelled: { false }, produce: { _ in
            XCTFail("must not export without a password")
            return true
        }, progress: { _ in }), .failed(.invalidPassword))
    }

    func testTwoExportsAreIndependent() throws {
        let root = workspace.appendingPathComponent("ExportStaging.noindex", isDirectory: true)
        let destination = try directory("Downloads")
        var results: [(URL, String)] = []
        for _ in 0 ..< 2 {
            let password = try ExportPassword.generate()
            let outcome = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: destination, folderName: "Same", password: password, iterations: fastIterations, isCancelled: { false }, produce: { folder in
                return self.produceTree(into: folder)
            }, progress: { _ in })
            guard case let .exported(url) = outcome else {
                return XCTFail("\(outcome)")
            }
            results.append((url, password))
        }
        XCTAssertNotEqual(results[0].1, results[1].1)
        XCTAssertNotEqual(results[0].0, results[1].0)
        XCTAssertTrue(results.allSatisfy { isNeutralName($0.0.lastPathComponent) })
        let first = try configuration(results[0].0)
        let second = try configuration(results[1].0)
        XCTAssertNotEqual((first["kdf"] as! [String: Any])["salt"] as? String, (second["kdf"] as! [String: Any])["salt"] as? String)
        XCTAssertNotEqual(first["export"] as? String, second["export"] as? String)
        XCTAssertTrue(Set(chunkFiles(results[0].0).keys).isDisjoint(with: Set(chunkFiles(results[1].0).keys)))
        XCTAssertEqual(try decrypt(results[0].0, password: results[0].1).status, 0)
        XCTAssertEqual(try decrypt(results[1].0, password: results[1].1).status, 0)
        XCTAssertEqual(try decrypt(results[0].0, password: results[1].1).status, 3)
        XCTAssertEqual(try decrypt(results[1].0, password: results[0].1).status, 3)
    }

    func testNeutralNamesAndNoOverwrite() throws {
        var components = DateComponents()
        components.year = 2026
        components.month = 11
        components.day = 4
        components.hour = 3
        components.minute = 7
        let date = Calendar.current.date(from: components)!
        XCTAssertEqual(EncryptedWebExport.neutralBaseName(date: date), "Telegram Export 2026-11-04 03.07")
        XCTAssertEqual(EncryptedWebExport.finalName("Telegram Export 2026-11-04 03.07", attempt: 1), "Telegram Export 2026-11-04 03.07")
        XCTAssertEqual(EncryptedWebExport.finalName("Telegram Export 2026-11-04 03.07", attempt: 3), "Telegram Export 2026-11-04 03.07 3")

        let destination = try directory("Downloads")
        let taken = try directory("Downloads/Telegram Export 2026-11-14 03.50")
        try Data("mine".utf8).write(to: taken.appendingPathComponent("notes.txt"))
        let takenEmpty = try directory("Downloads/Telegram Export 2026-11-14 03.50 2")
        try Data("file".utf8).write(to: destination.appendingPathComponent("Telegram Export 2026-11-14 03.50 3"))
        let source = try directory("staging/Export")
        try makeTree(source)
        let url = try export(source, into: destination, password: try ExportPassword.generate())
        XCTAssertEqual(url.lastPathComponent, "Telegram Export 2026-11-14 03.50 4")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: taken.path), ["notes.txt"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: takenEmpty.path), [])
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("Telegram Export 2026-11-14 03.50 3"), encoding: .utf8), "file")
    }

    func testPublishFallbackNeverReplacesAFolder() throws {
        let destination = try directory("Downloads")
        #if !os(Windows)
        let empty = try directory("Downloads/Telegram Export")
        let partial = try directory("Downloads/.Telegram Export.\(UUID().uuidString).partial")
        try Data("x".utf8).write(to: partial.appendingPathComponent("Telegram Export.html"))
        let unsupported: (String, String) -> Int32 = { _, _ in ENOTSUP }
        let url = try EncryptedWebExport.publish(partial, in: destination, base: "Telegram Export", rename: unsupported)
        XCTAssertEqual(url.lastPathComponent, "Telegram Export 2")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: empty.path), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.path), ["Telegram Export.html"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
        #endif
        let second = try directory("Downloads/.Telegram Export.\(UUID().uuidString).partial")
        XCTAssertThrowsError(try EncryptedWebExport.publish(second, in: destination, base: "Telegram Export", rename: { _, _ in EACCES })) { error in
            XCTAssertTrue((error as? ExportArchiveError)?.isPermissionDenied == true)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }

    func testLeftoverPartialsAreRemovedOnlyWhenStale() throws {
        let destination = try directory("Downloads")
        func partialFolder(lock: Bool) throws -> URL {
            let url = destination.appendingPathComponent(".Telegram Export.\(UUID().uuidString).partial", isDirectory: true)
            try FileManager.default.createDirectory(at: url.appendingPathComponent("data"), withIntermediateDirectories: true)
            if lock {
                try Data().write(to: url.appendingPathComponent(".lock"))
            }
            return url
        }
        let stale = try partialFolder(lock: true)
        let live = try partialFolder(lock: true)
        let fresh = try partialFolder(lock: false)
        let legacy = destination.appendingPathComponent(".Telegram Export.\(UUID().uuidString).partial")
        try Data([7]).write(to: legacy)
        let link = destination.appendingPathComponent(".Telegram Export.\(UUID().uuidString).partial")
        let target = try directory("precious")
        try Data("keep".utf8).write(to: target.appendingPathComponent("keep.txt"))
        try createDirectoryLink(at: link, to: target)
        defer {
            removeDirectoryLink(link)
        }
        let lookalikes = [".Telegram Export.\(UUID().uuidString.lowercased()).partial", ".Telegram Export.123.\(UUID().uuidString).partial", ".Other.\(UUID().uuidString).partial", "Telegram Export.\(UUID().uuidString).partial", ".Telegram Export.not-a-uuid.partial"]
        for name in lookalikes {
            try FileManager.default.createDirectory(at: destination.appendingPathComponent(name).appendingPathComponent("data"), withIntermediateDirectories: true)
            try Data().write(to: destination.appendingPathComponent(name).appendingPathComponent(".lock"))
        }
        let holder = try ExportLock(live.appendingPathComponent(".lock").path, creates: false)
        defer {
            holder.discard(live)
        }
        let removed = Set(EncryptedWebExport.removeLeftoverPartials(in: destination))
        XCTAssertEqual(removed, [stale.lastPathComponent, legacy.lastPathComponent])
        XCTAssertTrue(FileManager.default.fileExists(atPath: live.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.appendingPathComponent("keep.txt").path))
        for name in lookalikes {
            XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent(name).path), name)
        }
        let later = Set(EncryptedWebExport.removeLeftoverPartials(in: destination, now: Date().addingTimeInterval(3600)))
        XCTAssertEqual(later, [fresh.lastPathComponent])
        XCTAssertTrue(FileManager.default.fileExists(atPath: live.path))

        let source = try directory("staging/Export")
        try Data("x".utf8).write(to: source.appendingPathComponent("a.txt"))
        _ = try export(source, into: destination, password: try ExportPassword.generate())
        XCTAssertTrue(FileManager.default.fileExists(atPath: live.path))
    }

    func testFreeSpaceCountsTheWholeExport() throws {
        let source = try directory("staging/Export")
        for index in 0 ..< 20 {
            try randomData(50_000).write(to: source.appendingPathComponent("photo_\(index).jpg"))
        }
        let destination = try directory("Downloads")
        XCTAssertThrowsError(try EncryptedWebExport.write(folder: source, destinationDirectory: destination, baseName: "Telegram Export", password: try ExportPassword.generate(), removesSourceFiles: true, iterations: fastIterations, availableCapacity: { _ in 100 * 1024 * 1024 }, isCancelled: { false }, progress: { _ in })) { error in
            guard case let .insufficientSpace(required, available)? = error as? ExportArchiveError else {
                return XCTFail("\(error)")
            }
            XCTAssertGreaterThanOrEqual(required, 1_000_000 * 4 / 3 + EncryptedWebExport.safetyMargin)
            XCTAssertEqual(available, 100 * 1024 * 1024)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: source.path).count, 20)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [])
    }

    func testWritingStopsWhenFreeSpaceRunsLow() throws {
        let source = try directory("staging/Export")
        try randomData(400_000).write(to: source.appendingPathComponent("video.mp4"))
        try textData(400_000).write(to: source.appendingPathComponent("messages.html"))
        let destination = try directory("Downloads")
        var calls = 0
        XCTAssertThrowsError(try EncryptedWebExport.write(folder: source, destinationDirectory: destination, baseName: "Telegram Export", password: try ExportPassword.generate(), chunkSize: 4096, iterations: fastIterations, spaceCheckInterval: 16 * 1024, availableCapacity: { _ in
            calls += 1
            return calls == 1 ? 10 * 1024 * 1024 * 1024 : EncryptedWebExport.safetyMargin - 1
        }, isCancelled: { false }, progress: { _ in })) { error in
            XCTAssertEqual(error as? ExportArchiveError, .lowDiskSpace(available: EncryptedWebExport.safetyMargin - 1))
        }
        XCTAssertGreaterThan(calls, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [])
    }

    func testCancelRacingCompletionDiscardsTheExport() throws {
        let root = workspace.appendingPathComponent("ExportStaging.noindex", isDirectory: true)
        let destination = try directory("Downloads")
        let finishedExportExists: () -> Bool = {
            return ((try? FileManager.default.contentsOfDirectory(atPath: destination.path)) ?? []).contains { $0.hasPrefix("Telegram Export ") }
        }
        let outcome = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: destination, folderName: "Raced", password: try ExportPassword.generate(), iterations: fastIterations, isCancelled: finishedExportExists, produce: { folder in
            return self.produceTree(into: folder)
        }, progress: { _ in })
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [])
        XCTAssertEqual(stagingEntries(root), [])
    }

    func testStagingSideFailureIsReportedAsStaging() throws {
        let root = workspace.appendingPathComponent("ExportStaging.noindex", isDirectory: true)
        let destination = try directory("Downloads")
        let outcome = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: destination, folderName: "Nothing", password: try ExportPassword.generate(), iterations: fastIterations, isCancelled: { false }, produce: { _ in
            return true
        }, progress: { _ in })
        guard case let .stagingFailed(error) = outcome, case .notADirectory = error else {
            return XCTFail("\(outcome)")
        }
        let missing = workspace.appendingPathComponent("gone", isDirectory: true)
        let destinationOutcome = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: missing, folderName: "Export", password: try ExportPassword.generate(), iterations: fastIterations, isCancelled: { false }, produce: { folder in
            return self.produceTree(into: folder)
        }, progress: { _ in })
        guard case .failed = destinationOutcome else {
            return XCTFail("\(destinationOutcome)")
        }
        XCTAssertEqual(stagingEntries(root), [])
    }

    func testFileChangingDuringExportIsDetected() throws {
        let source = try directory("staging/Export")
        let file = source.appendingPathComponent("grow.bin")
        try randomData(10_000).write(to: file)
        let partial = try directory("partial")
        let keys = try ExportCrypto.deriveKeys(password: "Ab3!efghij", salt: [UInt8](repeating: 1, count: 16), iterations: 10)
        let writer = try EncryptedWebExportWriter(root: partial, keys: keys, exportId: [UInt8](repeating: 2, count: 16), chunkSize: 4096, isCancelled: { false }, spaceCheckInterval: .max, checkSpace: {})
        XCTAssertThrowsError(try writer.encryptFile(at: file, expectedSize: 9_999, fileId: try writer.newFileId(), progress: { _ in })) { error in
            XCTAssertEqual(error as? ExportArchiveError, .sizeChanged(file.path))
        }
        XCTAssertEqual(try writer.encryptFile(at: file, expectedSize: 10_000, fileId: try writer.newFileId(), progress: { _ in }), 3)
    }

    func testRequiredSpace() {
        let twentyGigabytes: UInt64 = 20 * 1024 * 1024 * 1024
        let required = EncryptedWebExport.requiredSpace(fileSizes: [twentyGigabytes / 2, twentyGigabytes / 2])
        XCTAssertGreaterThanOrEqual(required, Int64(twentyGigabytes / 3 * 4) + EncryptedWebExport.safetyMargin)
        XCTAssertLessThan(required, Int64(Double(twentyGigabytes) * 1.36) + EncryptedWebExport.safetyMargin)
        let small = EncryptedWebExport.requiredSpace(fileSizes: [UInt64](repeating: 10, count: 1000))
        XCTAssertGreaterThanOrEqual(small, 1000 * 4096 + EncryptedWebExport.safetyMargin)
        XCTAssertEqual(EncryptedWebExport.requiredSpace(fileSizes: []), 4096 + EncryptedWebExport.viewerBudget + EncryptedWebExport.safetyMargin)
    }

    #if os(Windows)
    func testPublishingWaitsForAnotherReaderOfTheExport() throws {
        let destination = try directory("Downloads")
        let partial = try directory("Downloads/.Telegram Export.\(UUID().uuidString).partial")
        let page = partial.appendingPathComponent("Telegram Export.html")
        try Data("x".utf8).write(to: page)
        let reader = try ExportFile(reading: page.path)
        let released = DispatchSemaphore(value: 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            released.signal()
            _ = reader.close()
        }
        let url = try EncryptedWebExport.publish(partial, in: destination, base: "Telegram Export")
        XCTAssertEqual(released.wait(timeout: .now()), .success)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.path), ["Telegram Export.html"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
    }

    func testRemovingStagedFilesWaitsForAnotherReader() throws {
        let staging = try ExportStagingDirectory.create(in: workspace.appendingPathComponent("ExportStaging.noindex", isDirectory: true))
        let page = staging.url.appendingPathComponent("messages.html")
        try Data("plaintext".utf8).write(to: page)
        let reader = CreateFileW(ExportFiles.extendedPath(page.path), GENERIC_READ, DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), 0, nil)
        XCTAssertNotEqual(reader, INVALID_HANDLE_VALUE)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            CloseHandle(reader)
        }
        staging.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.url.path))
    }

    func testExportsPastTheClassicPathLimit() throws {
        var source = try directory("staging")
        for _ in 0 ..< 6 {
            source = source.appendingPathComponent(String(repeating: "long folder ", count: 5) + "x", isDirectory: true)
            XCTAssertEqual(ExportFiles.makeDirectory(source.path, isPrivate: false), 0)
        }
        source = source.appendingPathComponent("export", isDirectory: true)
        let prepared = try directory("prepared"), expected = try makeTree(prepared)
        XCTAssertEqual(ExportFiles.exclusiveRename(prepared.path, source.path), 0)
        defer { XCTAssertEqual(ExportFiles.exclusiveRename(source.path, prepared.path), 0) }
        XCTAssertGreaterThan(source.path.utf16.count, 260)
        let password = try ExportPassword.generate()
        let url = try export(source, into: try directory("out"), password: password, removesSourceFiles: true)
        let decrypted = try decrypt(url, password: password)
        XCTAssertEqual(decrypted.status, 0, decrypted.errors)
        XCTAssertEqual(decrypted.files, expected)
        XCTAssertEqual(try EncryptedWebExport.scan(source).count, 0)
    }

    func testNativePaths() {
        func native(_ path: String) -> String {
            return String(decoding: ExportFiles.extendedPath(path).dropLast(), as: UTF16.self)
        }
        XCTAssertEqual(native("C:/Users/Alice/./a//b/../Чат"), "\\\\?\\C:\\Users\\Alice\\a\\Чат")
        XCTAssertEqual(native("//server/share/a.txt"), "\\\\?\\UNC\\server\\share\\a.txt")
        XCTAssertEqual(native("\\\\?\\D:\\a"), "\\\\?\\D:\\a")
        for path in ["C:/a", "c:\\a", "\\\\server\\share", "//server/share"] {
            XCTAssertTrue(ExportFiles.isAbsolute(path), path)
        }
        for path in ["", "a", "C:a", "/a", "\\a", "1:/a"] {
            XCTAssertFalse(ExportFiles.isAbsolute(path), path)
        }
        XCTAssertFalse(ExportFiles.isValidName("a:b"))
        XCTAssertTrue(ExportFiles.isValidName("Telegram Export 2026-11-14 03.50"))
    }

    func testFoundationFileErrorsMapToPOSIXCodes() throws {
        let missing = workspace.appendingPathComponent("missing-folder")
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: missing.path)
            XCTFail("expected missing folder error")
        } catch {
            XCTAssertEqual(ExportFiles.code(error), ENOENT)
        }
        let readOnly = try directory("Unlistable")
        let denied = try run(try tool("icacls"), [readOnly.path.replacingOccurrences(of: "/", with: "\\"), "/deny", "*S-1-1-0:(RD)"])
        XCTAssertEqual(denied.status, 0, String(decoding: denied.errors, as: UTF8.self))
        defer {
            _ = try? run(try tool("icacls"), [readOnly.path.replacingOccurrences(of: "/", with: "\\"), "/remove:d", "*S-1-1-0"])
        }
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: readOnly.path)
            XCTFail("expected permission denied error")
        } catch {
            XCTAssertEqual(ExportFiles.code(error), EACCES)
        }
    }
    #endif

    func testEmptyExportStillOpens() throws {
        let source = try directory("staging/Empty")
        let password = try ExportPassword.generate()
        let url = try export(source, into: try directory("out"), password: password)
        let decrypted = try decrypt(url, password: password)
        XCTAssertEqual(decrypted.status, 0, decrypted.errors)
        XCTAssertEqual(decrypted.files, [:])
    }
}
