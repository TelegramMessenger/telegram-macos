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

    func testCombiningMarksBelongToTheFileName() {
        let path = "C:\\\u{301}NUL.txt"
        XCTAssertNotNil(workspace.iconImage(forFile: path, pixelSize: size))
        XCTAssertNil(workspace.iconImage(forFile: "C:\\bad.\\\u{301}photo.jpg", pixelSize: size))
        XCTAssertEqual(shell.paths, [path])
    }

    func testOnlyReservedDeviceSuffixesBlockIconLookup() {
        for name in ["COM四.txt", "LPT④.txt", "COM١.txt"] {
            XCTAssertNotNil(workspace.iconImage(forFile: "C:\\\(name)", pixelSize: size), name)
        }
        for name in ["com9.txt", "LPT².txt", "CONIN$", "conout$.txt"] {
            XCTAssertNil(workspace.iconImage(forFile: "C:\\\(name)", pixelSize: size), name)
        }
        XCTAssertEqual(shell.paths, ["C:\\COM四.txt", "C:\\LPT④.txt", "C:\\COM١.txt"])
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

    func testOptionalDotBeforeCombiningMark() {
        for ext in ["\u{301}PDF", ".\u{301}PDF"] {
            XCTAssertNotNil(workspace.iconImage(forFileExtension: ext, pixelSize: size))
        }
        XCTAssertEqual(shell.extensions, [".\u{301}pdf", ".\u{301}pdf"])
    }

    func testIconCacheDistinguishesResourcePathSpellings() throws {
        shell.value = "C:\\icons\\\u{e9}.dll,3"
        let first = try XCTUnwrap(workspace.iconImage(forFileExtension: "pdf", pixelSize: size))
        shell.value = "C:\\icons\\e\u{301}.dll,3"
        let second = try XCTUnwrap(workspace.iconImage(forFileExtension: "pdf", pixelSize: size))
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(workspace.iconImage(forFileExtension: "pdf", pixelSize: size), second)
        XCTAssertEqual(shell.sources.count, 2)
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

    #if os(Windows)
    func testNativeMissingDLLReturnsNoRasters() throws {
        let transport = try XCTUnwrap(WindowsWorkspace.systemFileIcons())
        let path = try XCTUnwrap(transport.expandEnvironmentStrings("%SystemRoot%\\System32\\\(UUID().uuidString).dll"))
        XCTAssertTrue(transport.rasters(for: .resource(path: path, index: 0), list: .large).isEmpty)
    }

    func testNativeShellIcons() throws {
        let native = WindowsWorkspace(shell: FakeShellBus(), base: base)
        let folder = FileManager.default.temporaryDirectory
        let file = folder.appendingPathComponent(UUID().uuidString + ".txt")
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        for edge in [16, 32, 48, 256] {
            let size = CGSize(width: edge, height: edge)
            for result in [native.iconImage(forFile: file.path, pixelSize: size),
                           native.iconImage(forFile: folder.path, pixelSize: size),
                           native.iconImage(forFileExtension: "png", pixelSize: size),
                           native.iconImage(forFileExtension: "unknownloomtype", pixelSize: size)] {
                let image = try XCTUnwrap(result)
                XCTAssertEqual(image.width, edge)
                let bytes = try XCTUnwrap(image.pixels?.premultipliedRGBA)
                let alpha = stride(from: 3, to: bytes.count, by: 4).map { bytes[$0] }
                XCTAssertTrue(alpha.contains(255))
                XCTAssertTrue(alpha.contains(0))
            }
        }
        XCTAssertTrue(base.iconRequests.isEmpty)
    }
    #endif

    func testMissingResourceUsesSystemIcon() {
        shell.value = "C:\\missing.dll,3"
        shell.missingResource = true
        XCTAssertNotNil(workspace.iconImage(forFileExtension: "PDF", pixelSize: size))
        XCTAssertEqual(shell.items, [.useFileAttributes(".pdf")])
        XCTAssertEqual(shell.sources, [.resource(path: "C:\\missing.dll", index: 3), .systemIndex(7)])
    }

    func testNoIconTransportDelegatesBothRequests() {
        let plain = WindowsWorkspace(shell: FakeShellBus(), base: base, fileIcons: nil)
        _ = plain.iconImage(forFile: "file", pixelSize: size)
        _ = plain.iconImage(forFileExtension: ".TXT", pixelSize: size)
        XCTAssertEqual(base.iconRequests, ["file", ".TXT"])
    }
}

private final class IconShell: WindowsFileIconShell {
    var registration: WindowsIconAssociation? = .registered(progID: "Reader")
    var value: String?
    var missingResource = false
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
        if missingResource, case .resource = source { return [] }
        return [16, 32, 48, 256].compactMap { edge in
            let pixels = PlatformPixels(premultipliedRGBA: Data(count: edge * edge * 4))
            return PlatformImage(width: edge, height: edge, pixels: pixels)
        }
    }
}
