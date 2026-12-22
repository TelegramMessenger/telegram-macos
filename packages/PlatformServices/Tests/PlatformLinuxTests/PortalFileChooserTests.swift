import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class PortalFileChooserTests: XCTestCase {
    private let files = URL(fileURLWithPath: "/home/runner/portal/files", isDirectory: true)
    private let folder = URL(fileURLWithPath: "/home/runner/portal/Папка с файлами", isDirectory: true)

    func testRequestsMatchTheOnesTheRecordedPortalAccepted() throws {
        let recorded = try Recording.load()
        let plain = PlatformOpenPanelRequest(directoryURL: files)
        let requests = [
            "open_file": open(PlatformOpenPanelRequest(allowedFileExtensions: ["txt"], directoryURL: files), "open_file"),
            "open_files": open(PlatformOpenPanelRequest(allowsMultipleSelection: true, allowedFileExtensions: ["txt"], directoryURL: files), "open_files"),
            "open_folder": open(PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true, directoryURL: folder), "open_folder"),
            "save_file": save(PlatformSavePanelRequest(nameFieldStringValue: "Отчёт 2.txt", allowedFileExtensions: ["txt"], directoryURL: files), "save_file"),
            "cancel_button": open(plain, "cancel_button"),
            "escape": open(plain, "escape"),
            "closed_by_caller": open(plain, "closed_by_caller"),
        ]
        XCTAssertEqual(Set(recorded.exchanges.map(\.name)), Set(requests.keys))
        for exchange in recorded.exchanges {
            let request = try XCTUnwrap(requests[exchange.name])
            XCTAssertEqual(request.method.rawValue, exchange.method, exchange.name)
            XCTAssertEqual(request.options, exchange.options.mapValues(\.option), exchange.name)
        }
    }

    func testRecordedResponsesKeepOrderAndUnicodeNames() throws {
        let recorded = try Recording.load()
        let one = open(PlatformOpenPanelRequest(), "t")
        let many = open(PlatformOpenPanelRequest(allowsMultipleSelection: true), "t")
        let directory = open(PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true), "t")
        XCTAssertEqual(try recorded.response("open_file").files(for: one).value?.map(\.path), ["/home/runner/portal/files/Отчёт №1.txt"])
        XCTAssertEqual(try recorded.response("open_files").files(for: many).value?.map(\.lastPathComponent), ["a b.txt", "c#1%.txt", "Отчёт №1.txt"])
        XCTAssertEqual(try recorded.response("open_folder").files(for: directory).value, [folder])
        XCTAssertEqual(try recorded.response("save_file").file(for: save(PlatformSavePanelRequest(), "t")).value?.lastPathComponent, "Отчёт 2.txt")
        XCTAssertEqual(outcome(try recorded.response("cancel_button").files(for: one)), "cancelled")
        XCTAssertEqual(outcome(try recorded.response("escape").files(for: one)), "cancelled")
        XCTAssertNil(try XCTUnwrap(recorded.exchanges.first { $0.name == "closed_by_caller" }).response)
    }

    func testUnusableResponsesFail() {
        let one = open(PlatformOpenPanelRequest(), "t")
        let many = open(PlatformOpenPanelRequest(allowsMultipleSelection: true), "t")
        let rejected = ["https://example.com/a", "smb://host/a", "file://host/a", "file:relative", "file:///a?b", "file:///a#b", "file:///a%00b", "file:///%FF", "/a", ""]
        for uri in rejected {
            XCTAssertEqual(outcome(PortalFileChooserResponse(code: 0, uris: [uri]).files(for: one)), "failed", uri)
            XCTAssertEqual(outcome(PortalFileChooserResponse(code: 0, uris: ["file:///ok", uri]).files(for: many)), "failed", uri)
        }
        XCTAssertEqual(outcome(PortalFileChooserResponse(code: 0, uris: []).files(for: many)), "failed")
        XCTAssertEqual(outcome(PortalFileChooserResponse(code: 0, uris: ["file:///a", "file:///b"]).files(for: one)), "failed")
        XCTAssertEqual(outcome(PortalFileChooserResponse(code: 3, uris: ["file:///a"]).files(for: one)), "failed")
        XCTAssertEqual(PortalFileChooserResponse(code: 0, uris: ["FILE://localhost/a"]).files(for: one).value?.map(\.path), ["/a"])
    }

    func testParentsAndModality() {
        let window = Window()
        XCTAssertEqual(PortalFileChooserRequest(open: PlatformOpenPanelRequest(), host: .sheet(window: window), token: "t").parent, "x11:1a")
        XCTAssertEqual(PortalFileChooserRequest(open: PlatformOpenPanelRequest(), host: .sheet(window: NSObject()), token: "t").parent, "")
        let floating = PortalFileChooserRequest(open: PlatformOpenPanelRequest(), host: .floating, token: "t")
        XCTAssertEqual(floating.parent, "")
        XCTAssertEqual(floating.options["modal"], .flag(false))
        XCTAssertEqual(open(PlatformOpenPanelRequest(), "t").options["modal"], .flag(true))
        XCTAssertEqual(PortalFileChooserRequest.handlePath(sender: ":1.42", token: "t1"), "/org/freedesktop/portal/desktop/request/1_42/t1")
    }

    func testFilters() {
        let images = open(PlatformOpenPanelRequest(allowedContentTypeIdentifiers: ["public.image", "public.movie"]), "t")
        XCTAssertEqual(filter(images)?.rules, [.mimeType("image/*"), .mimeType("video/*")])
        XCTAssertNil(filter(open(PlatformOpenPanelRequest(allowedContentTypeIdentifiers: ["public.image", "org.example.unknown"]), "t")))
        XCTAssertNil(filter(open(PlatformOpenPanelRequest(allowedFileExtensions: []), "t")))
        XCTAssertNil(filter(open(PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true, allowedFileExtensions: ["png"]), "t")))
        let mixed = open(PlatformOpenPanelRequest(canChooseDirectories: true, allowedFileExtensions: ["png", "mp4"]), "t")
        XCTAssertEqual(mixed.options["directory"], .flag(false))
        XCTAssertEqual(filter(mixed)?.name, "*.png, *.mp4")
        XCTAssertEqual(filter(mixed)?.rules, [.glob("*.[pP][nN][gG]"), .glob("*.[mM][pP]4")])
    }

    func testExtensionsUseTheSameLiteralSuffixesForOpenAndSave() {
        let extensions = [".", "a/b", "bad\0ext", "*", ".png", "PNG", ".tar.gz"]
        let picker = open(PlatformOpenPanelRequest(allowedFileExtensions: extensions), "t")
        XCTAssertEqual(filter(picker)?.name, "*.png, *.tar.gz")
        XCTAssertEqual(filter(picker)?.rules, [.glob("*.[pP][nN][gG]"), .glob("*.[tT][aA][rR].[gG][zZ]")])
        for (name, expected) in ["photo": "photo.png", "photo.PNG": "photo.PNG", "archive.tar.gz": "archive.tar.gz"] {
            let request = save(PlatformSavePanelRequest(nameFieldStringValue: name, allowedFileExtensions: extensions), "t")
            XCTAssertEqual(request.options["current_name"], .string(expected))
            XCTAssertEqual(request.options["filters"], picker.options["filters"])
        }
        let invalid = save(PlatformSavePanelRequest(nameFieldStringValue: "photo", allowedFileExtensions: ["", "../bad"]), "t")
        XCTAssertEqual(invalid.options["current_name"], .string("photo"))
        XCTAssertNil(invalid.options["filters"])
    }

    func testSaveSuggestionsStayWithin255UTF8Bytes() throws {
        let cats = String(repeating: "\u{732B}", count: 85)
        let request = save(PlatformSavePanelRequest(nameFieldStringValue: cats, allowedFileExtensions: ["png"]), "t")
        guard case let .string(name)? = request.options["current_name"] else {
            return XCTFail("expected a current_name")
        }
        XCTAssertLessThanOrEqual(name.utf8.count, 255)
        XCTAssertTrue(name.hasSuffix(".png"))
        XCTAssertEqual(String(name.dropLast(4)).last, "\u{732B}")
        let directory = NSTemporaryDirectory() + "/" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let target = directory + "/" + name
        FileManager.default.createFile(atPath: target, contents: Data())
        XCTAssertTrue(FileManager.default.fileExists(atPath: target))
    }

    func testExactBoundaryAndCompoundExtensionPreserved() {
        let stem = String(repeating: "a", count: 248)
        let exact = save(PlatformSavePanelRequest(nameFieldStringValue: stem + ".tar.gz", allowedFileExtensions: ["tar.gz", "gz"]), "t")
        XCTAssertEqual(exact.options["current_name"], .string(stem + ".tar.gz"))
        let over = save(PlatformSavePanelRequest(nameFieldStringValue: stem + "b.tar.gz", allowedFileExtensions: ["tar.gz", "gz"]), "t")
        guard case let .string(fitted)? = over.options["current_name"] else {
            return XCTFail("expected a current_name")
        }
        XCTAssertLessThanOrEqual(fitted.utf8.count, 255)
        XCTAssertTrue(fitted.hasSuffix(".tar.gz"))
    }

    func testImpossibleSuggestionsAreOmitted() {
        let longExtension = String(repeating: "x", count: 260)
        let request = save(PlatformSavePanelRequest(nameFieldStringValue: "a", allowedFileExtensions: [longExtension]), "t")
        XCTAssertNil(request.options["current_name"])
    }

    func testFiltersPreserveDistinctUnicodeSuffixes() throws {
        let extensions = [".é", "É", "e\u{301}", "é", "é.tar", "é.TAR", "É.tar"]
        let expectedGlobs = ["*.é", "*.É", "*.e\u{301}", "*.é.[tT][aA][rR]", "*.É.[tT][aA][rR]"]
        let picker = open(PlatformOpenPanelRequest(allowedFileExtensions: extensions), "t")
        let existingName = save(PlatformSavePanelRequest(nameFieldStringValue: "archive.É.TAR", allowedFileExtensions: extensions), "t")
        let newName = save(PlatformSavePanelRequest(nameFieldStringValue: "archive", allowedFileExtensions: extensions), "t")

        for request in [picker, existingName, newName] {
            let fileFilter = try XCTUnwrap(filter(request))
            XCTAssertEqual(Array(fileFilter.name.utf8), Array("*.é, *.É, *.e\u{301}, *.é.tar, *.É.tar".utf8))
            let globs = fileFilter.rules.compactMap { rule -> [UInt8]? in
                guard case let .glob(pattern) = rule else { return nil }
                return Array(pattern.utf8)
            }
            XCTAssertEqual(globs, expectedGlobs.map { Array($0.utf8) })
        }
        XCTAssertEqual(existingName.options["current_name"], .string("archive.É.TAR"))
        XCTAssertEqual(newName.options["current_name"], .string("archive.é"))
    }

    func testInitialFolderRequiresAnAbsoluteLocalFilePath() throws {
        for value in ["file://server/share", "file:///tmp/a%00b", "file:///tmp/a?b", "file:///tmp/a#b", "file://user@localhost/tmp"] {
            let url = try XCTUnwrap(URL(string: value))
            XCTAssertNil(open(PlatformOpenPanelRequest(directoryURL: url), "t").options["current_folder"], value)
            XCTAssertNil(save(PlatformSavePanelRequest(directoryURL: url), "t").options["current_folder"], value)
        }
        let local = try XCTUnwrap(URL(string: "file://localhost/tmp/a%23b%2500"))
        XCTAssertEqual(save(PlatformSavePanelRequest(directoryURL: local), "t").options["current_folder"], .path(Array("/tmp/a#b%00".utf8) + [0]))
    }

    func testEmbeddedNulDoesNotReachPortalStrings() {
        let request = open(PlatformOpenPanelRequest(message: "Pick\0file", prompt: "Use\0_it"), "open")
        XCTAssertEqual(request.title, "")
        XCTAssertNil(request.options["accept_label"])
        let suggested = save(PlatformSavePanelRequest(nameFieldStringValue: "été\0a/b.TXT", allowedFileExtensions: ["txt"]), "save")
        XCTAssertEqual(suggested.options["current_name"], .string("été_a_b.TXT"))
    }

    func testLabelsAndSuggestedNames() {
        let labelled = open(PlatformOpenPanelRequest(directoryURL: URL(string: "https://example.com/a"), message: "Pick", prompt: "Use_it"), "t")
        XCTAssertEqual(labelled.title, "Pick")
        XCTAssertEqual(labelled.options["accept_label"], .string("Use__it"))
        XCTAssertNil(labelled.options["current_folder"])
        let names = ["theme": "theme.tgskin", "theme.TGSKIN": "theme.TGSKIN", "a/b": "a_b.tgskin"]
        for (suggested, expected) in names {
            let request = save(PlatformSavePanelRequest(nameFieldStringValue: suggested, allowedFileExtensions: ["tgskin"]), "t")
            XCTAssertEqual(request.options["current_name"], .string(expected))
        }
        XCTAssertNil(save(PlatformSavePanelRequest(allowedFileExtensions: ["tgskin"]), "t").options["current_name"])
    }

    private func open(_ request: PlatformOpenPanelRequest, _ name: String) -> PortalFileChooserRequest {
        PortalFileChooserRequest(open: request, host: .modal, token: "tg_" + name)
    }

    private func save(_ request: PlatformSavePanelRequest, _ name: String) -> PortalFileChooserRequest {
        PortalFileChooserRequest(save: request, host: .modal, token: "tg_" + name)
    }

    private func filter(_ request: PortalFileChooserRequest) -> PortalFileFilter? {
        guard case let .filters(filters)? = request.options["filters"] else { return nil }
        return filters.first
    }

    private func outcome<Value>(_ result: PlatformPanelResult<Value>) -> String {
        switch result {
        case .chosen: return "chosen"
        case .cancelled: return "cancelled"
        case .failed: return "failed"
        }
    }
}

private final class Window: PortalParentWindow {
    let portalIdentifier = "x11:1a"
    func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
}

private struct Recording: Decodable {
    struct Response: Decodable {
        let code: UInt32
        let uris: [String]
    }

    struct Exchange: Decodable {
        let name: String
        let method: String
        let options: [String: Option]
        let response: Response?
    }

    struct Option: Decodable {
        let option: PortalOption

        private enum Key: CodingKey {
            case string, flag, path, filters
        }

        private struct Filter: Decodable {
            let name: String
            let rules: [Rule]
        }

        private struct Rule: Decodable {
            let rule: PortalFileFilter.Rule

            init(from decoder: Decoder) throws {
                var values = try decoder.unkeyedContainer()
                let kind = try values.decode(UInt32.self)
                let text = try values.decode(String.self)
                rule = kind == 0 ? .glob(text) : .mimeType(text)
            }
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            if let text = try values.decodeIfPresent(String.self, forKey: .string) {
                option = .string(text)
            } else if let flag = try values.decodeIfPresent(Bool.self, forKey: .flag) {
                option = .flag(flag)
            } else if let path = try values.decodeIfPresent(String.self, forKey: .path) {
                option = .path(Array(URL(fileURLWithPath: path, isDirectory: true).path.utf8) + [0])
            } else {
                option = .filters(try values.decode([Filter].self, forKey: .filters).map { PortalFileFilter(name: $0.name, rules: $0.rules.map(\.rule)) })
            }
        }
    }

    let exchanges: [Exchange]

    static func load() throws -> Recording {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/file-chooser-portal.json")
        return try JSONDecoder().decode(Recording.self, from: Data(contentsOf: file))
    }

    func response(_ name: String) throws -> PortalFileChooserResponse {
        let response = try XCTUnwrap(exchanges.first { $0.name == name }?.response)
        return PortalFileChooserResponse(code: response.code, uris: response.uris)
    }
}
