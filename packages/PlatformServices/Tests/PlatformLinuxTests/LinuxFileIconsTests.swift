import Foundation
import PlatformServices
@testable import PlatformLinux
import XCTest

final class LinuxFileIconsTests: XCTestCase {
    private let theme = TestIconTheme()
    private let size = CGSize(width: 24.5, height: 32)

    func testWorkspaceReturnsThemeImageForBothLookups() throws {
        let image = try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data([0, 0, 0, 255]))))
        theme.image = image
        let workspace = PortalWorkspace(bus: theme, base: Platform.current.workspace)
        XCTAssertEqual(workspace.iconImage(forFile: "/missing/icon.png", pixelSize: size), image)
        XCTAssertEqual(workspace.iconImage(forFileExtension: "png", pixelSize: size), image)
        XCTAssertEqual(theme.loads, ["fallback:32", "fallback:32"])
    }

    func testCompoundExtensionAndPathUseTheSameMIMEIcon() {
        theme.mime = "Application/X-Compressed-Tar"
        theme.entries["application-x-compressed-tar"] = [LinuxThemeIcon(identifier: "archive", pixels: 32...32)]
        XCTAssertEqual(image(.fileExtension(".tar.gz")), "archive")
        XCTAssertEqual(image(.path("/missing/Отчёт #1.tar.gz")), "archive")
        XCTAssertEqual(theme.files, ["file.tar.gz", "Отчёт #1.tar.gz"])
    }

    func testDirectoryBypassesMIMEAndEmptyPathUsesUnknown() {
        theme.entries["folder"] = [LinuxThemeIcon(identifier: "blue", pixels: 16...256)]
        XCTAssertEqual(image(.path(FileManager.default.temporaryDirectory.path)), "blue")
        XCTAssertEqual(image(.path("")), "fallback")
        XCTAssertTrue(theme.files.isEmpty)
    }

    func testPreferMatchingRangeThenNearestSizeWithStableThemeOrder() {
        theme.entries["image-png"] = [LinuxThemeIcon(identifier: "small", pixels: 16...16),
                                      LinuxThemeIcon(identifier: "first", pixels: 40...40),
                                      LinuxThemeIcon(identifier: "second", pixels: 26...26),
                                      LinuxThemeIcon(identifier: "vector", pixels: 32...96)]
        theme.unavailable = ["vector", "first"]
        XCTAssertEqual(image(.fileExtension("png"), CGSize(width: 32.1, height: 16)), "second")
        XCTAssertEqual(theme.loads, ["vector:33", "first:33", "second:33"])
    }

    func testGenericAndUnknownFallbackSkipRepeatedFailedAssets() {
        let failed = LinuxThemeIcon(identifier: "broken", pixels: 32...32)
        theme.entries["image-png"] = [failed]
        theme.entries["image-x-generic"] = [failed, LinuxThemeIcon(identifier: "photo", pixels: 48...48)]
        theme.unavailable = ["broken", "photo"]
        XCTAssertEqual(image(.fileExtension("png")), "fallback")
        XCTAssertEqual(theme.loads, ["broken:32", "photo:32", "fallback:32"])
        theme.entries.removeAll()
        XCTAssertNil(image(.fileExtension("png")))
    }

    func testTypesWithoutTheirOwnIconUseTheGenericIconOfTheMIMEDatabase() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: root) }
        for (name, icons) in [("own", "application/pdf:x-office-drawing\n"),
                              ("system", "application/pdf:x-office-document\nApplication/Zip:package-x-generic\napplication/x-bad:../icon\nbroken\n")] {
            try FileManager.default.createDirectory(atPath: "\(root)/\(name)/mime", withIntermediateDirectories: true)
            try Data(icons.utf8).write(to: URL(fileURLWithPath: "\(root)/\(name)/mime/generic-icons"))
        }
        let generic = LinuxFileIcons.genericIcons(["XDG_DATA_HOME": root + "/own", "XDG_DATA_DIRS": "relative:\(root)/missing:\(root)/system"], home: "/none")
        XCTAssertEqual(generic, ["application/pdf": "x-office-drawing", "application/zip": "package-x-generic"])
        for name in ["package-x-generic", "x-office-drawing", "application-x-generic"] { theme.entries[name] = [LinuxThemeIcon(identifier: name, pixels: 32...32)] }
        theme.mime = "application/zip"
        XCTAssertEqual(image(.fileExtension("zip"), generic: generic), "package-x-generic")
        XCTAssertEqual(theme.lookups, ["application-zip", "package-x-generic"])
        theme.mime = "application/pdf"
        XCTAssertEqual(image(.path("/missing/a.pdf"), generic: generic), "x-office-drawing")
        theme.entries["application-pdf"] = [LinuxThemeIcon(identifier: "pdf", pixels: 32...32)]
        XCTAssertEqual(image(.path("/missing/a.pdf"), generic: generic), "pdf")
        theme.mime = "application/x-other"
        XCTAssertEqual(image(.fileExtension("other"), generic: generic), "application-x-generic")
    }

    func testMalformedMIMECannotSupplyAnIconPath() {
        for mime in [nil, "../bad/path", "text/", "image/../../x", "image/png\0"] {
            theme.mime = mime
            XCTAssertEqual(image(.fileExtension("png")), "fallback")
        }
        XCTAssertEqual(theme.lookups, Array(repeating: "unknown", count: 5))
    }

    func testRejectInvalidSizesAndExtensionPathsBeforeLookup() {
        for value in [CGFloat.nan, .infinity, -1, 0, 1025] {
            XCTAssertNil(image(.fileExtension("png"), CGSize(width: value, height: 32)))
        }
        for ext in ["../png", "x\\png", "x\0png", String(repeating: "a", count: 256)] {
            XCTAssertNil(image(.fileExtension(ext)))
        }
        XCTAssertTrue(theme.files.isEmpty && theme.lookups.isEmpty)
    }

    private func image(_ input: LinuxFileIcons.Input, _ requested: CGSize? = nil, generic: [String: String] = [:]) -> String? {
        LinuxFileIcons.image(for: input, size: requested ?? size, theme: theme, genericIcons: generic) { icon, pixels in
            self.theme.loads.append("\(icon.identifier):\(pixels)")
            return self.theme.unavailable.contains(icon.identifier) ? nil : icon.identifier
        }
    }
}

private final class TestIconTheme: LinuxFileIconBus {
    var image: PlatformImage?
    func loadIcon(_ icon: LinuxThemeIcon, pixels: Int) -> PlatformImage? {
        loads.append("\(icon.identifier):\(pixels)")
        return image
    }
    func openURI(_ uri: String) -> Bool { false }
    func openFile(_ path: String) -> Bool { false }
    func showItems(_ uris: [String]) -> Bool { false }
    func openDirectory(containing path: String) {}
    var mime: String? = "image/png"
    var files: [String] = []
    var lookups: [String] = []
    var loads: [String] = []
    var unavailable = Set<String>()
    var entries = ["unknown": [LinuxThemeIcon(identifier: "fallback", pixels: 16...128)]]

    func mimeType(forFileName name: String) -> String? {
        files.append(name)
        return mime
    }

    func icons(named name: String) -> [LinuxThemeIcon] {
        lookups.append(name)
        return entries[name] ?? []
    }
}
