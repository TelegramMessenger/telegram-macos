import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsFileIconsTests: XCTestCase {
    private let shell = IconShell()
    private let base = FakeBaseWorkspace()
    private lazy var workspace = WindowsWorkspace(shell: FakeShellBus(), base: base, fileIcons: shell)
    private let size = CGSize(width: 24, height: 20)

    func testLocalFilesAndDirectories() {
        XCTAssertEqual(workspace.iconImage(forFile: "C:\\a.txt", pixelSize: size)?.width, 32)
        XCTAssertNotNil(workspace.iconImage(forFile: "C:\\Docs\\", pixelSize: size))
        XCTAssertEqual(shell.items, [.file("C:\\a.txt"), .directory("C:\\Docs")])
        for path in ["\\\\host\\share\\a", "C:\\a:stream", "C:\\NUL.pdf", "C:\\COM1", "C:\\x\0", "C:\\a\n", "C:\\Docs\\a\u{7f}b.html", "relative"] {
            XCTAssertNil(workspace.iconImage(forFile: path, pixelSize: size))
        }
        XCTAssertEqual(shell.paths, ["C:\\a.txt", "C:\\Docs"])
        XCTAssertTrue(base.iconRequests.isEmpty)
    }

    func testExtensionLookupAndCache() {
        shell.value = "\"%ProgramFiles%\\A,B\\icons.dll\", -42"
        for ext in [".PdF", "PDF"] {
            XCTAssertEqual(workspace.iconImage(forFileExtension: ext, pixelSize: size)?.width, 32)
        }
        XCTAssertEqual(shell.extensions, [".pdf", ".pdf"])
        XCTAssertEqual(shell.ids, ["Reader", "Reader"])
        XCTAssertEqual(shell.sources, [.resource(path: "C:\\Program Files\\A,B\\icons.dll", index: -42)])
        shell.value = "%SystemRoot%\\shell.dll,3"
        XCTAssertNotNil(workspace.iconImage(forFileExtension: "pdf", pixelSize: size))
        XCTAssertEqual(shell.sources.last, .resource(path: "C:\\Windows\\shell.dll", index: 3))
        shell.value = "\"C:\\A,B\\doc.ico\""
        XCTAssertNotNil(workspace.iconImage(forFileExtension: "pdf", pixelSize: size))
        XCTAssertEqual(shell.sources.last, .resource(path: "C:\\A,B\\doc.ico", index: 0))
        shell.value = "%1"
        XCTAssertNotNil(workspace.iconImage(forFileExtension: "pdf", pixelSize: size))
        XCTAssertEqual(shell.items, [.useFileAttributes(".pdf")])
        shell.registration = .unregistered
        XCTAssertNotNil(workspace.iconImage(forFileExtension: "xyz", pixelSize: size))
        XCTAssertEqual(shell.sources.last, .genericDocument)
        shell.registration = nil
        XCTAssertNil(workspace.iconImage(forFileExtension: "txt", pixelSize: size))
    }

    func testInvalidInputsNeverReachShell() {
        for ext in ["", ".", "..txt", "a/b", "a\\b", "a:b", "a\0", "a b", String(repeating: "z", count: 256)] {
            XCTAssertNil(workspace.iconImage(forFileExtension: ext, pixelSize: size))
        }
        for edge in [CGFloat.zero, -1, .nan, .infinity] {
            XCTAssertNil(workspace.iconImage(forFile: "C:\\x", pixelSize: CGSize(width: 16, height: edge)))
            XCTAssertNil(workspace.iconImage(forFileExtension: "txt", pixelSize: CGSize(width: edge, height: 16)))
        }
        XCTAssertTrue(shell.extensions.isEmpty && shell.paths.isEmpty)
    }

    func testListThresholdsAndClosestRaster() {
        for (edge, expected) in [(16, 16), (17, 16), (24, 32), (32, 32), (48, 48), (49, 48), (512, 256)] {
            let pixels = CGSize(width: 10, height: CGFloat(edge))
            XCTAssertEqual(workspace.iconImage(forFile: "C:\\x", pixelSize: pixels)?.width, expected)
        }
        XCTAssertEqual(shell.lists, [.small, .large, .extraLarge, .jumbo])
    }

    func testNoIconTransportDelegatesBothRequests() {
        let plain = WindowsWorkspace(shell: FakeShellBus(), base: base)
        _ = plain.iconImage(forFile: "file", pixelSize: size)
        _ = plain.iconImage(forFileExtension: ".TXT", pixelSize: size)
        XCTAssertEqual(base.iconRequests, ["file", ".TXT"])
    }
}

private final class IconShell: WindowsFileIconShell {
    var registration: WindowsIconAssociation? = .registered(progID: "Reader")
    var value: String?
    var paths: [String] = []
    var items: [WindowsIconItem] = []
    var extensions: [String] = []
    var ids: [String] = []
    var sources: [WindowsIconSource] = []
    var lists: [WindowsIconList] = []

    func isLocalDirectory(at path: String) -> Bool? {
        paths.append(path)
        return path == "C:\\Docs"
    }

    func systemIconIndex(for item: WindowsIconItem) -> Int32? {
        items.append(item)
        return 7
    }

    func association(forExtension ext: String) -> WindowsIconAssociation? {
        extensions.append(ext)
        return registration
    }

    func defaultIcon(forProgID id: String) -> String? {
        ids.append(id)
        return value
    }

    func expandEnvironmentStrings(_ path: String) -> String? {
        path.replacingOccurrences(of: "%ProgramFiles%", with: "C:\\Program Files")
            .replacingOccurrences(of: "%SystemRoot%", with: "C:\\Windows")
    }

    func rasters(for source: WindowsIconSource, list: WindowsIconList) -> [PlatformImage] {
        sources.append(source)
        lists.append(list)
        return [16, 32, 48, 256].compactMap { edge in
            let pixels = PlatformPixels(premultipliedRGBA: Data(count: edge * edge * 4))
            return PlatformImage(width: edge, height: edge, pixels: pixels)
        }
    }
}
