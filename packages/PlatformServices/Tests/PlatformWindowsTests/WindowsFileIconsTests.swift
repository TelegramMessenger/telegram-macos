import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsFileIconsTests: XCTestCase {
    private let shell = FakeIconShell()
    private lazy var workspace = WindowsWorkspace(shell: shell, base: Platform.headless().workspace, deliver: { $0() })
    private let size = CGSize(width: 32, height: 32)

    func testPathsAndExtensionsAskOnlyForTheFileType() {
        for path in ["C:\\Users\\Alice\\Secret plan.PDF", "C:/Users/Alice/Отчёт.PDF", "/C:/a.b/c.PDF", "\\\\server\\share\\x.PDF"] {
            XCTAssertNotNil(workspace.iconImage(forFile: path, pixelSize: size), path)
        }
        XCTAssertNotNil(workspace.iconImage(forFileExtension: "PDF", pixelSize: size))
        XCTAssertNotNil(workspace.iconImage(forFileExtension: ".tar.PDF", pixelSize: size))
        XCTAssertEqual(shell.names, Array(repeating: "file.PDF", count: 6))
        XCTAssertEqual(shell.directories, Array(repeating: false, count: 6))
    }

    func testUnknownAndUnsafeTypesUseTheGenericFileIcon() {
        for path in ["", "C:\\folder.d\\README", "C:\\a.txt:stream", "C:\\a.txt "] {
            XCTAssertNotNil(workspace.iconImage(forFile: path, pixelSize: size), path)
        }
        for ext in ["", ".", "a/b", "a\\b", "t\0t", "%s\n", String(repeating: "x", count: 201)] {
            XCTAssertNotNil(workspace.iconImage(forFileExtension: ext, pixelSize: size), ext)
        }
        XCTAssertEqual(shell.names, Array(repeating: "file", count: 11))
    }

    func testExistingFolderUsesTheFolderIcon() throws {
        #if os(Windows)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("icons.pdf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNotNil(workspace.iconImage(forFile: folder.path, pixelSize: size))
        XCTAssertEqual(shell.names, ["folder"])
        XCTAssertEqual(shell.directories, [true])
        #else
        throw XCTSkip("Drive paths exist only on Windows")
        #endif
    }

    func testSmallestCoveringSizeComesFirstThenLargerThenSmallerOnes() throws {
        XCTAssertEqual(workspace.iconImage(forFileExtension: "txt", pixelSize: CGSize(width: 32.1, height: 40))?.width, 33)
        XCTAssertEqual(shell.sides, [48])
        shell.sides = []
        shell.missing = [48, 256]
        XCTAssertEqual(workspace.iconImage(forFileExtension: "txt", pixelSize: CGSize(width: 40, height: 40))?.width, 32)
        XCTAssertEqual(shell.sides, [48, 256, 32])
        shell.missing = [16, 32, 48, 256]
        XCTAssertNil(workspace.iconImage(forFileExtension: "txt", pixelSize: size))
    }

    func testInvalidSizesNeverReachTheShell() {
        for value in [CGFloat.nan, .infinity, -1, 0, 1025] {
            XCTAssertNil(workspace.iconImage(forFileExtension: "txt", pixelSize: CGSize(width: value, height: 32)))
            XCTAssertNil(workspace.iconImage(forFileExtension: "txt", pixelSize: CGSize(width: 32, height: value)))
        }
        XCTAssertTrue(shell.names.isEmpty)
    }

    func testStraightAlphaBecomesPremultipliedRGBA() {
        shell.sides = []
        shell.available = [2]
        shell.bitmap = WindowsIconBitmap(side: 2, bgra: Data([10, 20, 30, 255, 200, 100, 50, 128, 255, 255, 255, 0, 0, 0, 0, 1]))
        XCTAssertEqual(pixels(2), [30, 20, 10, 255, 25, 50, 100, 128, 0, 0, 0, 0, 0, 0, 0, 1])
    }

    func testIconsWithoutAlphaUseTheirMaskWithPaddedRows() {
        shell.available = [2]
        let colors = Data([1, 2, 3, 0, 4, 5, 6, 0, 7, 8, 9, 0, 10, 11, 12, 0])
        shell.bitmap = WindowsIconBitmap(side: 2, bgra: colors, mask: Data([0x40, 0, 0, 0, 0x80, 0, 0, 0]))
        XCTAssertEqual(pixels(2), [3, 2, 1, 255, 0, 0, 0, 0, 0, 0, 0, 0, 12, 11, 10, 255])
        for broken in [WindowsIconBitmap(side: 2, bgra: colors), WindowsIconBitmap(side: 2, bgra: colors, mask: Data(count: 2)),
                       WindowsIconBitmap(side: 2, bgra: Data(count: 15)), WindowsIconBitmap(side: 0, bgra: Data())] {
            shell.bitmap = broken
            XCTAssertNil(pixels(2))
        }
    }

    func testShellWithoutIconsKeepsTheBaseWorkspace() {
        let plain = WindowsWorkspace(shell: PlainShell(), base: Platform.headless().workspace, deliver: { $0() })
        XCTAssertNil(plain.iconImage(forFile: "C:\\a.txt", pixelSize: size))
        XCTAssertNil(plain.iconImage(forFileExtension: "txt", pixelSize: size))
    }

    private func pixels(_ side: CGFloat) -> [UInt8]? {
        workspace.iconImage(forFileExtension: "txt", pixelSize: CGSize(width: side, height: side))?.pixels.map { [UInt8]($0.premultipliedRGBA) }
    }
}

private class PlainShell: WindowsShellBus {
    func openURI(_ uri: String) -> Bool { false }
    func openFile(_ path: String) -> Bool { false }
    func revealItems(_ paths: [String], inFolder folder: String) -> Bool { false }
    func openFolder(_ folder: String) {}
    func recycle(_ paths: [String], completion: @escaping (Result<[String: String], Error>) -> Void) {}
}

private final class FakeIconShell: PlainShell, WindowsFileIconShell {
    var available = [256, 16, 48, 32]
    var missing = Set<Int>()
    var bitmap: WindowsIconBitmap?
    var names: [String] = []
    var directories: [Bool] = []
    var sides: [Int] = []
    var iconSides: [Int] { available }

    func typeIcon(forFileName name: String, isDirectory: Bool, side: Int) -> WindowsIconBitmap? {
        names.append(name)
        directories.append(isDirectory)
        sides.append(side)
        if missing.contains(side) { return nil }
        return bitmap ?? WindowsIconBitmap(side: side, bgra: Data(repeating: 255, count: side * side * 4))
    }
}
