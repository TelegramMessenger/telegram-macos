import Foundation
import PlatformServices
@testable import PlatformLinux
import XCTest

final class LinuxFileIconsTests: XCTestCase {
    #if !os(Windows)
    func testMIMEQueriesUseSharedGlobs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home")
        let fallback = root.appendingPathComponent("fallback")
        try FileManager.default.createDirectory(at: home.appendingPathComponent("mime"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fallback.appendingPathComponent("mime"), withIntermediateDirectories: true)
        let globs = """
        50:application/pdf:*.pdf
        50:application/xml:*.xml
        50:audio/mpeg:*.mp3
        50:audio/mpeg:*.mpga
        60:application/x-compressed-tar:*.tar.gz
        50:application/gzip:*.gz
        50:text/cs:*.C:cs
        50:text/plain:*.txt
        50:text/plain:*.asc
        50:text/first:*.shared
        50:application/second:*.shared
        50:text/home:*.priority
        50:text/blocked:__NOGLOBS__
        """
        try Data(globs.utf8).write(to: home.appendingPathComponent("mime/globs2"))
        try Data("50:text/fallback:*.priority\n50:text/blocked:*.blocked\n".utf8).write(to: fallback.appendingPathComponent("mime/globs2"))
        try Data("application/x-pdf application/pdf\ntext/xml application/xml\n".utf8).write(to: home.appendingPathComponent("mime/aliases"))
        let database = LinuxFileIcons.Database(["XDG_DATA_HOME": home.path, "XDG_DATA_DIRS": fallback.path], home: "/none")
        XCTAssertEqual(database.mimeType(forExtension: "tar.gz"), "application/x-compressed-tar")
        XCTAssertEqual(database.mimeType(forExtension: ".C"), "text/cs")
        XCTAssertNil(database.mimeType(forExtension: "shared"))
        XCTAssertEqual(database.mimeType(forExtension: "priority"), "text/home")
        XCTAssertNil(database.mimeType(forExtension: "blocked"))
        XCTAssertNil(database.mimeType(forExtension: ""))
        XCTAssertNil(database.mimeType(forExtension: "a/b"))
        XCTAssertEqual(database.filenameExtension(forMIMEType: "audio/mpeg"), "mp3")
        XCTAssertEqual(database.filenameExtension(forMIMEType: "application/x-pdf"), "pdf")
        XCTAssertEqual(database.filenameExtension(forMIMEType: "text/xml"), "xml")
        XCTAssertEqual(database.filenameExtension(forMIMEType: "text/plain"), "txt")
        XCTAssertEqual(database.filenameExtension(forMIMEType: "text/cs"), "C")
        XCTAssertNil(database.filenameExtension(forMIMEType: "image/png; charset=binary"))
        XCTAssertNil(database.filenameExtension(forMIMEType: "application/unknown"))
    }

    func testDatabaseFilesAreRegularAndBounded() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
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
    func testMissingThemeTypeUsesSharedMimeNamesAndExtensions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for (folder, rules) in [
            ("own", "0:text/old:__NOGLOBS__\n50:text/old:*.new\n50:text/own:*.abc"),
            ("system", """
            50:text/old:*.old
            50:text/other:*.abc
            50:application/gzip:*.gz
            50:application/x-compressed-tar:*.tar.gz
            60:application/custom:*.pkg.gz
            30:text/build:Makefile.gz
            50:text/lower:*.c
            50:text/upper:*.C:cs,future:extra
            50:text/one:*.shared
            50:text/two:*.shared
            50:text/example:file.xyz
            50:text/bad:*.x?z
            50:application/x-trash:*~
            50:application/x-trash:*%
            50:text/plain:*,v
            50:text/saved:*.save~
            30:text/literal:Makefile~
            40:text/weak:*.log~
            60:text/strong:*draft~
            """)
        ] {
            let directory = root.appendingPathComponent(folder + "/mime")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(rules.utf8).write(to: directory.appendingPathComponent("globs2"))
        }
        try Data("application/x-compressed-tar:archive\n".utf8).write(to: root.appendingPathComponent("own/mime/icons"))
        let database = LinuxFileIcons.Database(["XDG_DATA_HOME": root.path + "/own", "XDG_DATA_DIRS": root.path + "/system"], home: root.path)
        func icon(_ input: LinuxFileIcons.Input) -> String? { input.names(in: theme, database: database).first }
        XCTAssertEqual(icon(.fileExtension("tar.gz")), "image-png")
        theme.mime = nil
        XCTAssertEqual(icon(.path("/missing/a.TAR.GZ")), "archive")
        XCTAssertEqual(icon(.fileExtension(".tar.gz")), "archive")
        XCTAssertEqual(icon(.fileExtension("pkg.gz")), "application-custom")
        XCTAssertEqual(icon(.path("/missing/Makefile.gz")), "text-build")
        XCTAssertEqual(icon(.fileExtension("C")), "text-upper")
        XCTAssertEqual(icon(.fileExtension("c")), "text-lower")
        XCTAssertEqual(icon(.fileExtension("abc")), "text-own")
        XCTAssertEqual(icon(.fileExtension("old")), "unknown")
        XCTAssertEqual(icon(.fileExtension("new")), "text-old")
        XCTAssertEqual(icon(.fileExtension("shared")), "unknown")
        XCTAssertEqual(icon(.fileExtension("xyz")), "unknown")
        XCTAssertEqual(icon(.path("/missing/file.xyz")), "text-example")
        XCTAssertEqual(icon(.path("/missing/notes.txt~")), "application-x-trash")
        XCTAssertEqual(icon(.path("/missing/draft%")), "application-x-trash")
        XCTAssertEqual(icon(.path("/missing/document,v")), "text-plain")
        XCTAssertEqual(icon(.path("/missing/document,V")), "text-plain")
        XCTAssertEqual(icon(.path("/missing/notes.save~")), "text-saved")
        XCTAssertEqual(icon(.path("/missing/Makefile~")), "text-literal")
        XCTAssertEqual(icon(.path("/missing/debug.log~")), "application-x-trash")
        XCTAssertEqual(icon(.path("/missing/a.draft~")), "text-strong")
        XCTAssertEqual(icon(.fileExtension("txt~")), "unknown")
        XCTAssertNil(database.filenameExtension(forMIMEType: "application/x-trash"))
    }
    #endif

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

    #if !os(Windows)
    func testTypesWithoutTheirOwnIconUseTheGenericIconOfTheMIMEDatabase() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: root) }
        for (name, icons) in [(".local/share", "application/pdf:x-office-drawing\n"),
                              ("system", "application/pdf:x-office-document\nApplication/Zip:package-x-generic\napplication/x-bad:../icon\nbroken\n")] {
            try FileManager.default.createDirectory(atPath: "\(root)/\(name)/mime", withIntermediateDirectories: true)
            try Data(icons.utf8).write(to: URL(fileURLWithPath: "\(root)/\(name)/mime/generic-icons"))
        }
        let dataDirs = "relative:\(root)/missing:\(root)/system"
        let generic = LinuxFileIcons.genericIcons(["XDG_DATA_HOME": root + "/.local/share", "XDG_DATA_DIRS": dataDirs], home: "/none")
        XCTAssertEqual(generic, ["application/pdf": "x-office-drawing", "application/zip": "package-x-generic"])
        XCTAssertEqual(LinuxFileIcons.genericIcons(["XDG_DATA_HOME": "local/share", "XDG_DATA_DIRS": dataDirs], home: root), generic)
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

    func testCanonicalIconOrderAcrossDataDirectories() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ path: String, _ value: String) throws {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(value.utf8).write(to: file)
        }
        try write("own/mime/aliases", "# aliases\r\nimage/old text/middle\r\ntext/middle text/new # chain\r\ntext/a text/b\ntext/b text/a")
        try write("system/mime/aliases", "image/old image/wrong\ntext/base text/plain")
        try write("own/mime/icons", "text/new:custom\r\ntext/plain:..\r\ntext/a:../bad")
        try write("system/mime/icons", "text/new:wrong\ntext/plain:document\napplication/root:base")
        try write("own/mime/subclasses", "text/new text/base\r\ntext/plain application/root\napplication/root image/old")
        try write("system/mime/subclasses", "text/new text/plain\ntext/new application/other\ntext/new ../bad")
        try write("own/mime/generic-icons", "text/new:generic # first\r\ntext/plain:generic\ntext/a:bad/path")
        try write("system/mime/generic-icons", "text/new:wrong\napplication/root:root-generic")
        let env = ["XDG_DATA_HOME": root.path + "/own", "XDG_DATA_DIRS": "relative:" + root.path + "/system"]
        let database = LinuxFileIcons.Database(env, home: "/none")
        let input = LinuxFileIcons.Input.fileExtension("old")
        theme.mime = "Image/Old"
        XCTAssertEqual(input.names(in: theme, database: database), [
            "custom", "text-new", "generic", "document", "text-plain", "application-other",
            "base", "application-root", "root-generic", "text-x-generic", "unknown",
        ])
        theme.mime = "text/a"
        XCTAssertEqual(input.names(in: theme, database: database), ["text-a", "text-x-generic", "unknown"])
    }

    func testMediaKeepsItsOwnGenericIconAheadOfItsParentTypes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let mime = root.appendingPathComponent("mime")
        try FileManager.default.createDirectory(at: mime, withIntermediateDirectories: true)
        let parents = "audio/ogg application/ogg\nimage/svg+xml application/xml\napplication/vnd.android.package-archive application/java-archive\n"
        try Data(parents.utf8).write(to: mime.appendingPathComponent("subclasses"))
        let generic = "application/ogg:video-x-generic\napplication/xml:text-html\napplication/java-archive:package-x-generic\n"
        try Data(generic.utf8).write(to: mime.appendingPathComponent("generic-icons"))
        let database = LinuxFileIcons.Database(["XDG_DATA_HOME": root.path, "XDG_DATA_DIRS": "/none"], home: "/none")
        for name in ["audio-x-generic", "image-x-generic", "video-x-generic", "text-html", "package-x-generic", "application-x-generic"] {
            theme.entries[name] = [LinuxThemeIcon(identifier: name, pixels: 32...32)]
        }
        for (type, icon) in [("audio/ogg", "audio-x-generic"), ("image/svg+xml", "image-x-generic"), ("application/vnd.android.package-archive", "package-x-generic")] {
            theme.mime = type
            XCTAssertEqual(LinuxFileIcons.image(for: .fileExtension("x"), size: size, theme: theme, database: database) { icon, _ in icon.identifier }, icon)
        }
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
