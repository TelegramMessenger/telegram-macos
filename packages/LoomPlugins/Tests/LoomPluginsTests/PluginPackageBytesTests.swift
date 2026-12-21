import Foundation
import XCTest
@testable import LoomPlugins

final class PluginPackageBytesTests: XCTestCase {
    static let knownDigests: [(Int, String)] = [
        (0, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
        (1, "ca358758f6d27e6cf45272937977a748fd88391db679ceda7dc7bf1f005ee879"),
        (4095, "e22f185103f5d75f22898e979206334d51aa47b9a01b6d835df0ec9000aac2e5"),
        (4096, "d41d438c379110c7f7b2c561b1f04f26c1b4549110791f8e022f48974280c13e"),
        (4097, "bb37fb3430fb3bc003f70512ee0189aec84b029b221885c8f16280d1b935483e"),
        (12293, "add90652edf16ff954dfe2dc7ebcb7c9c83a75088d0f9b0f86c05bd205e3e8b9"),
        (1048576, "06b7bbfb7824aa03382051691630eb26de85102d1b08a81e907ec0744cd8a286"),
    ]
    static let knownFilesHash = "e3554da27084f41a2016a6cad3556d5af238434cbdad5608b6db67e4ed25e283"
    static let knownEmptyHash = "747604e477105ddb4ce426da9a2f3742daf1476e390bd1a8051a947d0944400a"

    static func pattern(_ count: Int) -> Data {
        Data((0 ..< count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
    }

    static var hashedFiles: [String: Data] {
        ["plugin.json": Data("{}".utf8), "documents/main.loom": Data("Text(\"hi\")".utf8), "integrity.sha256": Data("x".utf8),
         "signature.json": Data("y".utf8), "assets/a.png": pattern(5000), "l10n/en.json": Data()]
    }

    func testDigestsAndCommonCryptoFallbackMatchKnownAnswers() {
        for (size, digest) in Self.knownDigests {
            let data = Self.pattern(size)
            let slice = (Data([9, 9, 9]) + data + Data([9])).dropFirst(3).dropLast()
            XCTAssertEqual(LoomPluginPackage.sha256Hex(data), digest, "size \(size)")
            XCTAssertEqual(LoomPluginPackage.sha256Hex(slice), digest, "slice \(size)")
            XCTAssertEqual(LoomPluginPackage.commonCryptoSHA256Hex(data), digest, "cc size \(size)")
            XCTAssertEqual(LoomPluginPackage.commonCryptoSHA256Hex(slice), digest, "cc slice \(size)")
        }
        XCTAssertEqual(LoomPluginPackage.sha256Hex(Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(LoomPluginPackage.hash(Self.hashedFiles), Self.knownFilesHash)
        XCTAssertEqual(LoomPluginPackage.hash([:]), Self.knownEmptyHash)
        XCTAssertEqual(LoomPluginPackage.commonCryptoHash(Self.hashedFiles), Self.knownFilesHash)
        XCTAssertEqual(LoomPluginPackage.commonCryptoHash([:]), Self.knownEmptyHash)
        var withoutIntegrity = Self.hashedFiles
        withoutIntegrity["integrity.sha256"] = nil
        withoutIntegrity["signature.json"] = nil
        XCTAssertEqual(LoomPluginPackage.hash(withoutIntegrity), Self.knownFilesHash)
        let whole = Self.pattern(12293)
        var hash = CommonCryptoSHA256(), offset = 0
        for size in [0, 1, 4094, 1, 0, 4097, 4100] { hash.update(whole[offset ..< offset + size]); offset += size }
        XCTAssertEqual(offset, whole.count)
        XCTAssertEqual(hash.finalize().map { String(format: "%02x", $0) }.joined(), "add90652edf16ff954dfe2dc7ebcb7c9c83a75088d0f9b0f86c05bd205e3e8b9")
    }

    private func writeFolder(_ files: [String: Data]) throws -> URL {
        let root = try pluginTestDirectory(prefix: "loom-plugin-folder-names-")
        for (path, data) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        return root
    }

    private var folderFiles: [String: Data] {
        ["plugin.json": Data("{}".utf8), "documents/main.loom": Data("Text(\"hi\")".utf8), "documents/a-b_c.9.loom": Data(),
         "assets/x.png": Self.pattern(4097), "l10n/en.json": Data("{}".utf8)]
    }

    func testFolderNamesAreReadExactlyAndFinderFilesAreSkipped() throws {
        let root = try writeFolder(folderFiles)
        try Data([1]).write(to: root.appendingPathComponent(".DS_Store"))
        try Data([1]).write(to: root.appendingPathComponent("documents/.DS_Store"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".git/objects"), withIntermediateDirectories: true)
        try Data([1]).write(to: root.appendingPathComponent(".git/HEAD"))
        XCTAssertEqual(try LoomPluginPackage.readFiles(root), folderFiles)
    }

    func testFolderRejectsHiddenUnicodeAndLinkedNames() throws {
        let unsafeNames = [".hidden", "documents/.env", "documents/caf\u{e9}.loom", "assets/\u{65E5}\u{672C}.png", "documents/line\nbreak.loom", "l10n/sp ace.json"]
        for name in unsafeNames {
            var files = folderFiles
            files[name] = Data([1])
            let root = try writeFolder(files)
            XCTAssertThrowsError(try LoomPluginPackage.readFiles(root), name) { error in
                guard case LoomPluginError.invalid = error else { return XCTFail("\(name): \(error)") }
            }
        }
        let root = try writeFolder(folderFiles)
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("documents/link.loom").path, withDestinationPath: "main.loom")
        XCTAssertThrowsError(try LoomPluginPackage.readFiles(root))
        let longName = "documents/" + String(repeating: "x", count: 240) + ".loom"
        let longRoot = try writeFolder(folderFiles.merging([longName: Data([2])]) { $1 })
        XCTAssertThrowsError(try LoomPluginPackage.readFiles(longRoot))
    }

    func testFolderReadsTheLongestAllowedName() throws {
        let longestName = "documents/" + String(repeating: "x", count: 185) + ".loom"
        XCTAssertEqual(longestName.utf8.count, 200)
        let files = folderFiles.merging([longestName: Data([2])]) { $1 }
        XCTAssertEqual(try LoomPluginPackage.readFiles(try writeFolder(files)), files)
    }
}
