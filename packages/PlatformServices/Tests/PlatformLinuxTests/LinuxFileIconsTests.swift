import Foundation
import PlatformServices
@testable import PlatformLinux
import PlatformTestSupport
import XCTest

final class LinuxFileIconsTests: XCTestCase {
    #if !os(Windows)
    func testMIMEQueriesReadTheFilesOfEachDirectory() throws {
        let root = temporaryFolder()
        try writeFixture("50:application/pdf:*.pdf\n50:text/home:*.priority\n", to: "home/mime/globs2", in: root)
        try writeFixture("application/x-pdf application/pdf\n", to: "home/mime/aliases", in: root)
        try writeFixture("50:text/fallback:*.priority\n50:text/other:*.other\n", to: "fallback/mime/globs2", in: root)
        let database = LinuxFileIcons.Database(["XDG_DATA_HOME": root.path + "/home", "XDG_DATA_DIRS": root.path + "/fallback"], home: "/none")
        XCTAssertEqual(["priority", "other", ""].map(database.mimeType(forExtension:)), ["text/home", "text/other", nil])
        XCTAssertEqual(["application/x-pdf", "application/unknown"].map(database.filenameExtension(forMIMEType:)), ["pdf", nil])
    }

    func testDatabaseFilesAreRegularAndBounded() throws {
        let root = temporaryFolder()
        let file = root.appendingPathComponent("file"), link = root.appendingPathComponent("link")
        try Data([1, 2, 3]).write(to: file)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertEqual(LinuxFileIcons.Database.contents(file.path, limit: 3), Data([1, 2, 3]))
        XCTAssertEqual(LinuxFileIcons.Database.contents(link.path, limit: 3), Data([1, 2, 3]))
        XCTAssertNil(LinuxFileIcons.Database.contents(file.path, limit: 2))
        XCTAssertNil(LinuxFileIcons.Database.contents(root.path))
        XCTAssertNil(LinuxFileIcons.Database.contents("/dev/zero"))
        XCTAssertNil(LinuxFileIcons.Database.contents(root.path + "/missing"))
    }
    #endif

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

    #if !os(Windows)
    func testWithoutATypeFromTheThemeTheDatabaseIsAsked() throws {
        let root = temporaryFolder()
        try writeFixture("50:text/upper:*.C:cs\n50:text/example:file.xyz\n50:text/archive:*.tar.gz\n", to: "mime/globs2", in: root)
        try writeFixture("text/upper:custom\n", to: "mime/icons", in: root)
        try writeFixture("text/upper text/base\n", to: "mime/subclasses", in: root)
        let database = LinuxFileIcons.Database(["XDG_DATA_HOME": root.path, "XDG_DATA_DIRS": "/none"], home: root.path)
        func names(_ input: LinuxFileIcons.Input) -> [String] { input.names(in: theme, database: database) }
        XCTAssertEqual(["C", "tar.gz"].map { names(.fileExtension($0)).first }, ["image-png", "image-png"])
        theme.mime = nil
        XCTAssertEqual(names(.fileExtension("tar.gz")).first, "text-archive")
        XCTAssertEqual(names(.fileExtension("C")), ["custom", "text-upper", "text-x-generic", "text-base", "unknown"])
        XCTAssertEqual(names(.path("/missing/file.xyz")).first, "text-example")
        XCTAssertEqual(names(.fileExtension("xyz")), ["unknown"])
    }
    #endif

    func testCompoundExtensionAndPathUseTheSameMIMEIcon() {
        theme.mime = "Application/X-Compressed-Tar"
        theme.entries["application-x-compressed-tar"] = [LinuxThemeIcon(identifier: "archive", pixels: 32...32)]
        XCTAssertEqual(image(.fileExtension(".tar.gz")), "archive")
        XCTAssertEqual(image(.path("/missing/Отчёт #1.tar.gz")), "archive")
        XCTAssertEqual(theme.files, ["file.tar.gz", "Отчёт #1.tar.gz"])
    }

    func testRepeatedSlashesBeforeNonASCIINameDoNotCrash() {
        theme.mime = "image/png"
        theme.entries["image-png"] = [LinuxThemeIcon(identifier: "photo", pixels: 32...32)]
        XCTAssertEqual(image(.path("/missing//é")), "photo")
        XCTAssertEqual(image(.path("/missing//é/")), "photo")
        XCTAssertEqual(image(.path("a//é")), "photo")
        XCTAssertEqual(theme.files, ["é", "é", "é"])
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

    #if !os(Windows)
    func testTypesWithoutTheirOwnIconUseTheGenericIconOfTheMIMEDatabase() throws {
        let root = temporaryFolder().path
        for (name, icons) in [(".local/share", "application/pdf:x-office-drawing\n"),
                              ("system", "application/pdf:x-office-document\nApplication/Zip:package-x-generic\napplication/x-bad:../icon\nbroken\n")] {
            try FileManager.default.createDirectory(atPath: "\(root)/\(name)/mime", withIntermediateDirectories: true)
            try Data(icons.utf8).write(to: URL(fileURLWithPath: "\(root)/\(name)/mime/generic-icons"))
        }
        let dataDirs = "relative:\(root)/missing:\(root)/system"
        let database = LinuxFileIcons.Database(["XDG_DATA_HOME": root + "/.local/share", "XDG_DATA_DIRS": dataDirs], home: "/none")
        for name in ["package-x-generic", "x-office-drawing", "application-x-generic"] { theme.entries[name] = [LinuxThemeIcon(identifier: name, pixels: 32...32)] }
        theme.mime = "application/zip"
        XCTAssertEqual(image(.fileExtension("zip"), database: database), "package-x-generic")
        XCTAssertEqual(theme.lookups, ["application-zip", "package-x-generic"])
        theme.mime = "application/pdf"
        XCTAssertEqual(image(.path("/missing/a.pdf"), database: database), "x-office-drawing")
        theme.entries["application-pdf"] = [LinuxThemeIcon(identifier: "pdf", pixels: 32...32)]
        XCTAssertEqual(image(.path("/missing/a.pdf"), database: database), "pdf")
        theme.mime = "application/x-other"
        XCTAssertEqual(image(.fileExtension("other"), database: database), "application-x-generic")
    }
    #endif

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

    private func image(_ input: LinuxFileIcons.Input, _ requested: CGSize? = nil, database: LinuxFileIcons.Database = .init(["XDG_DATA_DIRS": "/none"], home: "/none")) -> String? {
        LinuxFileIcons.image(for: input, size: requested ?? size, theme: theme, database: database) { icon, pixels in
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
