import DocumentRecords
import DocumentXPC
#if os(Windows)
import DocumentWindowsPDFNative
#endif
import Foundation
import IsolatedProcess
import IsolatedServiceChecks
import PlatformServices
#if os(Windows)
import PlatformWindows
#endif
import XCTest
#if os(Linux)
@testable import DocumentRecognitionService
#endif

private final class RecordingBackend: IsolatedBackend {
    private let lock = NSLock()
    private var frames: [Data] = []
    private var started = 0

    var launches: Int { lock.withLock { started } }
    func sent(_ text: String) -> Int { lock.withLock { frames.filter { $0.range(of: Data(text.utf8)) != nil }.count } }

    func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
        let link = try ProcessIsolatedBackend(directory: DocumentProcessTests.programs).launch(helper, events: events)
        lock.withLock { started += 1 }
        return Connection(link) { [self] frame in lock.withLock { frames.append(frame) } }
    }

    private final class Connection: IsolatedConnection {
        private let link: IsolatedConnection
        private let record: (Data) -> Void

        init(_ link: IsolatedConnection, record: @escaping (Data) -> Void) {
            self.link = link
            self.record = record
        }

        func send(_ frame: Data) {
            record(frame)
            link.send(frame)
        }

        func terminate() { link.terminate() }
    }
}

final class DocumentProcessTests: XCTestCase {
    #if os(Windows)
    fileprivate static let programs = try! IsolatedHelperFolder.make(Dictionary(uniqueKeysWithValues: IsolatedHelper.documentHelpers.map { ($0.name, $0.name) }), files: Array(resources))
    private static let resources = Set(IsolatedHelper.documentHelpers.flatMap { $0.files(in: URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()) })

    override class func tearDown() { IsolatedHelperFolder.remove(programs) }
    #else
    fileprivate static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    #endif
    private static let card = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Иванов;Иван;;;\r\nFN:Иван Иванов\r\nTEL;TYPE=CELL:+14155552671\r\nEMAIL:ivan@example.org\r\nBDAY:1985-04-12\r\nEND:VCARD\r\n".utf8)
    private let backend = RecordingBackend()
    private var scratch = URL(fileURLWithPath: "")
    private var earlier: Set<HelperProcesses.ID> = []

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("documents-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        earlier = Set(IsolatedHelper.documentHelpers.flatMap { running($0) })
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: scratch) }

    private func service(_ helper: IsolatedHelper = .documentFast) -> IsolatedService {
        Platform.headless(isolatedHelpers: backend).isolatedService(helper)
    }

    private func client(_ service: IsolatedService) -> DocumentClient {
        DocumentClient(poisonFile: scratch.appendingPathComponent("poison")) { service }
    }

    private var poison: Data? { try? Data(contentsOf: scratch.appendingPathComponent("poison.keys")) }

    private func answer<Value>(_ start: (@escaping (Value?) -> Void) -> DocumentCancellation) -> Value? {
        let done = expectation(description: "answer")
        var result: Value?
        _ = start { value in
            result = value
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return result
    }

    private func html(_ client: DocumentClient, _ source: String) -> DocumentAttributedText? {
        answer { client.importSanitizedText(data: Data(source.utf8), format: .html, completion: $0) }
    }

    private func rich(_ client: DocumentClient, _ source: Data) -> DocumentAttributedText? {
        answer { client.importSanitizedText(data: source, format: .rtf, completion: $0) }
    }

    private func pieces(_ value: DocumentAttributedText, where matches: (DocumentTextRun) -> Bool) -> [String] {
        let units = Array(value.text.utf16)
        return value.runs.filter(matches).map { String(decoding: units[$0.location ..< $0.location + $0.length], as: UTF16.self) }
    }

    private func outcome(_ service: IsolatedService, _ request: DocumentRequest) throws -> Result<Data, IsolatedServiceError> {
        let message = try XCTUnwrap(request.message)
        do {
            return .success(try service.submitAndWait(request.operation.id, payload: message.data, timeout: 30))
        } catch {
            return .failure(try XCTUnwrap(error as? IsolatedServiceError))
        }
    }

    private func running(_ helper: IsolatedHelper = .documentFast) -> [HelperProcesses.ID] {
        HelperProcesses.running(helper.name).filter { !earlier.contains($0) }
    }

    private func awaitTrue(_ description: String, _ condition: () -> Bool) {
        let limit = Date(timeIntervalSinceNow: 30)
        while !condition() {
            guard Date() < limit else { return XCTFail("timed out: " + description) }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    private func stop() throws -> HelperProcesses.ID {
        let process = try XCTUnwrap(running().first)
        XCTAssertTrue(HelperProcesses.stop(process))
        return process
    }

    private func checkParsing(_ client: DocumentClient) throws {
        let page = try XCTUnwrap(html(client, "<p>web <b>page</b> 😀</p><script>alert(1)</script><img src=\"file:///etc/passwd\"><a href=\"https://example.org\">site</a>"))
        XCTAssertTrue(page.text.contains("web page 😀"))
        XCTAssertFalse(page.text.contains("alert"))
        XCTAssertEqual(page.runs.compactMap(\.link), ["https://example.org"])
        let code = try XCTUnwrap(html(client, "<div style=\"white-space: pre\"><div title=it's>if a {</div><div>    <span style=\"font: bold 12px Menlo\">return</span>  1</div><div hidden>secret</div></div>"))
        XCTAssertEqual(code.text, "if a {\n    return  1\n")
        XCTAssertEqual(code.runs.filter(\.bold).map(\.length), [6])
        let source = Data("**bold** [web](https://example.org)".utf8)
        for (arriving, display) in [(false, true), (true, true), (false, false)] {
            let markdown = try XCTUnwrap(answer { client.importInlineMarkdown(data: source, arriving: arriving, display: display, completion: $0) })
            XCTAssertEqual(markdown.text, "bold web")
            XCTAssertEqual(markdown.entities.map(\.type), [.Bold, .TextUrl(url: "https://example.org")])
        }
        let labels = DocumentMarkdownLockdown(imageWithAlt: "{alt}", image: "{host}")
        let locked = try XCTUnwrap(answer { client.importInlineMarkdown(data: source, lockdown: labels, completion: $0) })
        XCTAssertEqual(locked.entities.map(\.type).filter { $0 != .Bold }, [])
        let contact = try XCTUnwrap(answer { client.parseContact(data: Self.card, completion: $0) })
        XCTAssertEqual([contact.givenName, contact.familyName], ["Иван", "Иванов"])
        XCTAssertEqual(contact.fields.map(\.value), ["+1 415-555-2671", "ivan@example.org"])
        XCTAssertEqual([contact.birthday?.year, contact.birthday?.month, contact.birthday?.day], [1985, 4, 12])
    }

    private func drawQR(in pixels: inout Data, width: Int) {
        let rows = [0x1fca7f, 0x105941, 0x17425d, 0x17585d, 0x17555d, 0x105041, 0x1fd57f,
                    0x001c00, 0x090c55, 0x1922a5, 0x1bb3d4, 0x0a0433, 0x1bb265, 0x178d00,
                    0x19c87f, 0x02be41, 0x01cb5d, 0x0d425d, 0x13975d, 0x0b4041, 0x18d77f]
        for y in 20 ..< 104 {
            for x in 28 ..< 112 where rows[(y - 20) / 4] & (1 << ((x - 28) / 4)) != 0 {
                let offset = (y * width + x) * 4
                pixels[offset] = 0
                pixels[offset + 1] = 0
                pixels[offset + 2] = 0
            }
        }
    }

    func testQRRecognitionThroughTheHelper() throws {
        let width = 160, height = 144
        var pixels = Data(repeating: 255, count: width * height * 4)
        func image() throws -> PlatformImage {
            try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: pixels)))
        }
        let client = client(service(.documentRecognition))
        let blank = try image()
        XCTAssertEqual(answer { client.recognize(image: blank, mode: .qr, completion: $0) }?.count, 0)
        drawQR(in: &pixels, width: width)
        let picture = try image()
        let codes = try XCTUnwrap(answer { client.recognize(image: picture, mode: .qr, progress: { _ in }, completion: $0) })
        XCTAssertEqual(codes.map(\.text), ["tg://test"])
        let code = try XCTUnwrap(codes.first)
        XCTAssertEqual(code.kind, .qr)
        XCTAssertEqual(code.topLeft.x, 28.0 / 160, accuracy: 0.02)
        XCTAssertEqual(code.topLeft.y, 124.0 / 144, accuracy: 0.02)
        XCTAssertEqual(code.bottomRight.x, 112.0 / 160, accuracy: 0.02)
        XCTAssertEqual(code.bottomRight.y, 40.0 / 144, accuracy: 0.02)
        XCTAssertEqual(code.boundingBox.origin.x, code.topLeft.x, accuracy: 0.02)
        XCTAssertEqual(code.boundingBox.origin.y, code.bottomRight.y, accuracy: 0.02)
        XCTAssertEqual(code.boundingBox.size.width, 84.0 / 160, accuracy: 0.02)
        XCTAssertEqual(code.boundingBox.size.height, 84.0 / 144, accuracy: 0.02)
        XCTAssertNil(poison)
    }

    #if os(Windows)
    func testTextRecognitionThroughTheHelper() throws {
        guard !WindowsSystemTextHost().languages.isEmpty else { throw XCTSkip("Windows has no language for text recognition") }
        let ink = try XCTUnwrap(Data(base64Encoded: [
            "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAAAAAAAAAAAAAAAAAAAAAAAAAA",
            "B/+AADAAAAAAAAAAAAAAPgB8A+AD8AAAB/+AADAAAAAAAAAAAAAA/4H+D/gP8AAAADAAADAAAAAAAAAAAAAAwYGHDBgcEAAAADAAADAAAAAAAAAAAAABAMMDEAwYAAAAADAAADAAAAAAAAAAAAAAAMMDgAwwAAAA",
            "ADAB8DAfAPmGcPgZ4eAAAMYBgAwwAAAAADAH+DB/gf2G8/wb8/AAAMYBgAxgAAAAADAODDDgw4eHgw4cNjgAAYYBgBhnwAAAADAMBjDAYwOHAgYcHBgAA4YBgDh/8AAAADAYBjGAZgGGAAYYGBgABwYBgHB4cAAA",
            "ADAf/jH/5gGGAH4YGBgADAYBgMBwOAAAADAf/jH/5gGGA/4YGBgAOAYBg4BgGAAAADAYADGABgGGB4YYGBgAYAYBhgBgGAAAADAYADGABgGGBgYYGBgAwAcDDABgGAAAADAcADHABwOGBgYYGBgAgAMDCAAwOAAA",
            "ADAOBDDgQ4eGBx4YGBgBgAOGGAA4cAAAADAH/DB/wf2GA/YYGBgB/+H+H/4f4AAAADAD+DA/gPmGAeYYGBgB/+D4H/4HwAAAAAAAAAAAAAGAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGAAAAAAAAAAAAAAAAAAAAA",
            "AAAAAAAAAAMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgcAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/4AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAfgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        ].joined()))
        let width = 480, height = 300, left = 40, top = 60, columns = 192
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        func image() throws -> PlatformImage {
            try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(pixels))))
        }
        let client = client(service(.documentRecognition)), blank = try image()
        for mode in [DocumentRecognitionMode.text, .textAndQR] {
            XCTAssertEqual(answer { client.recognize(image: blank, mode: mode, completion: $0) }?.count, 0)
        }
        for index in 0 ..< ink.count * 8 where ink[index / 8] & (0x80 >> (index % 8)) != 0 {
            let start = ((top + index / columns) * width + left + index % columns) * 4
            for channel in start ..< start + 3 { pixels[channel] = 0 }
        }
        let picture = try image()
        for mode in [DocumentRecognitionMode.text, .textAndQR] {
            let lines = try XCTUnwrap(answer { client.recognize(image: picture, mode: mode, completion: $0) })
            XCTAssertEqual(lines.map(\.text), ["Telegram 2026"])
            let line = try XCTUnwrap(lines.first)
            XCTAssertEqual(line.kind, .text)
            XCTAssertEqual(line.topLeft.x, 44.0 / 480, accuracy: 0.02)
            XCTAssertEqual(line.topLeft.y, 232.0 / 300, accuracy: 0.03)
            XCTAssertEqual(line.bottomRight.x, 213.0 / 480, accuracy: 0.02)
            XCTAssertEqual(line.bottomRight.y, 207.0 / 300, accuracy: 0.03)
        }
        XCTAssertNil(poison)
        XCTAssertEqual(running(.documentRecognition).count, 1)
    }
    #endif

    #if os(Linux)
    func testTextAndQRThroughTheRecognitionHelper() throws {
        let service = service(.documentRecognition), client = client(service)
        let width = 186, height = 240
        var pixels = Data(repeating: 255, count: width * height * 4)
        func image() throws -> PlatformImage {
            try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: pixels)))
        }
        let blank = try image()
        let surface = try XCTUnwrap(DocumentSurface(width: width, height: height, bytesPerRow: width * 4, pixels: pixels))
        let probe = try outcome(service, DocumentRequest(.recognize(.text, reportsProgress: false), surface: surface))
        if case .failure(.rejected(.unsupportedInput)) = probe {
            XCTAssertEqual(try outcome(service, DocumentRequest(.recognize(.textAndQR, reportsProgress: false), surface: surface)),
                           .failure(.rejected(.unsupportedInput)))
            XCTAssertEqual(answer { client.recognize(image: blank, mode: .qr, completion: $0) }?.count, 0)
            throw XCTSkip("Tesseract 5 or language data unavailable")
        }
        XCTAssertEqual(answer { client.recognize(image: blank, mode: .text, completion: $0) }?.count, 0)
        try XCTSkipUnless(LinuxRecognitionService.directories.contains { FileManager.default.fileExists(atPath: $0 + "/eng.traineddata") },
                          "The text fixture needs English language data")
        let rows = ["##### ##### .#### #####", "..#.. #.... #.... ..#..", "..#.. #.... #.... ..#..",
                    "..#.. ####. .###. ..#..", "..#.. #.... ....# ..#..", "..#.. #.... ....# ..#..",
                    "..#.. ##### ####. ..#.."].map { Array($0.utf8) }
        for y in 0 ..< 42 {
            for x in 0 ..< 138 where rows[y / 6][x / 6] == UInt8(ascii: "#") {
                let offset = ((y + 156) * width + x + 24) * 4
                pixels[offset] = 0
                pixels[offset + 1] = 0
                pixels[offset + 2] = 0
            }
        }
        let text = try image()
        let lines = try XCTUnwrap(answer { client.recognize(image: text, mode: .text, completion: $0) })
        let line = try XCTUnwrap(lines.first { $0.kind == .text && $0.text == "TEST" })
        XCTAssertEqual(line.topLeft.x, 24.0 / 186, accuracy: 0.03)
        XCTAssertEqual(line.topLeft.y, 84.0 / 240, accuracy: 0.03)
        XCTAssertEqual(line.bottomRight.x, 162.0 / 186, accuracy: 0.03)
        XCTAssertEqual(line.bottomRight.y, 42.0 / 240, accuracy: 0.03)
        XCTAssertEqual(line.boundingBox.origin, line.bottomLeft)
        drawQR(in: &pixels, width: width)
        let mixed = try image()
        let values = try XCTUnwrap(answer { client.recognize(image: mixed, mode: .textAndQR, progress: { _ in }, completion: $0) })
        XCTAssertTrue(values.contains { $0.kind == .text && $0.text == "TEST" })
        XCTAssertEqual(values.filter { $0.kind == .qr }.map(\.text), ["tg://test"])
        XCTAssertEqual(answer { client.recognize(image: blank, mode: .textAndQR, completion: $0) }?.count, 0)
        XCTAssertEqual(backend.launches, 1)
        XCTAssertNil(poison)
    }
    #endif

    func testPhonesAreFormattedThroughBothPrograms() throws {
        let examples = [
            ("14155552671", "+1 415-555-2671"),
            ("+442079460018", "+44 20 7946 0018"),
            ("971501234567", "+971 50 123 4567"),
            ("+1 (415) 555-2671 ext. 42", "+1 415-555-2671 ext. 42"),
            ("not a phone", "not a phone"),
            (String(repeating: "1", count: 250), String(repeating: "1", count: 250)),
            (String(repeating: "😀", count: 2048), String(repeating: "😀", count: 2048))
        ]
        for helper in [IsolatedHelper.document, .documentFast] {
            let service = service(helper)
            for (source, expected) in examples {
                let result = try outcome(service, DocumentRequest(.native(.phone), data: Data(source.utf8)))
                let data = try result.get()
                let phone = try XCTUnwrap(DocumentWire.decode(DocumentPhone.self, data: data), source)
                XCTAssertTrue(phone.isValid)
                XCTAssertEqual(phone.formatted, expected, source)
            }
            XCTAssertEqual(running(helper).count, 1)
        }
    }

    func testDamagedAndOversizedPhonesAreRefusedAndTheHelperKeepsRunning() throws {
        XCTAssertNil(DocumentRequest(.native(.phone), data: Data()).message)
        for helper in [IsolatedHelper.document, .documentFast] {
            let service = service(helper)
            let invalid = [Data([0xff, 0xfe]), Data(repeating: 0x31, count: 16385),
                           Data(String(repeating: "1", count: 4097).utf8), Data(String(repeating: "😀", count: 2049).utf8)]
            for data in invalid {
                XCTAssertEqual(try outcome(service, DocumentRequest(.native(.phone), data: data)), .failure(.rejected(.malformedInput)))
            }
            let result = try outcome(service, DocumentRequest(.native(.phone), data: Data("14155552671".utf8)))
            XCTAssertEqual(DocumentWire.decode(DocumentPhone.self, data: try result.get())?.formatted, "+1 415-555-2671")
            XCTAssertEqual(running(helper).count, 1)
        }
    }

    func testContactPhonesUseTheSameFormattingAndKeepUnparseableValues() throws {
        let card = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nTEL;TYPE=CELL:14155552671\r\nTEL;TYPE=WORK:+442079460018\r\nTEL;TYPE=HOME:unlisted\r\nEMAIL:alice@example.org\r\nEND:VCARD\r\n".utf8)
        for helper in [IsolatedHelper.document, .documentFast] {
            let client = client(service(helper))
            let contact = try XCTUnwrap(answer { client.parseContact(data: card, completion: $0) })
            XCTAssertEqual(contact.fields.map(\.value), ["+1 415-555-2671", "+44 20 7946 0018", "unlisted", "alice@example.org"])
            XCTAssertEqual(contact.givenName, "Alice")
            XCTAssertEqual(contact.familyName, "Example")
            XCTAssertTrue(contact.isValid)
        }
    }

    func testTheClientReadsTextAndContactsThroughBothPrograms() throws {
        for helper in [IsolatedHelper.document, .documentFast] {
            let client = client(service(helper))
            XCTAssertEqual(answer { done in
                client.prewarm { done($0) }
                return DocumentCancellation()
            }, true)
            try checkParsing(client)
            XCTAssertEqual(running(helper).count, 1)
        }
    }

    private func page(_ client: DocumentClient, _ source: String) -> DocumentPreparedMarkdown? {
        answer { client.importPreparedMarkdown(data: Data(source.utf8), completion: $0) }
    }

    private static let page = "# Title\n\nText **bold** $x^2$ [site](<https://пример.рф/ё?q=a b>)\n\n$$\n\\frac{a}{b}\n$$\n\n| a |\n|--:|\n| $\\text{цена}$ |\n\n<b>raw</b>"

    private func pictures(_ page: DocumentPreparedMarkdown) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: page.formulas.map { ($0.latex, $0.image?.data.contains { $0 != 0 } == true) })
    }

    func testTheClientReadsMarkdownPagesWithFormulasThroughBothPrograms() throws {
        for helper in [IsolatedHelper.document, .documentFast] {
            let service = service(helper), page = try XCTUnwrap(page(client(service), Self.page))
            XCTAssertTrue(page.markdown.text.hasPrefix("TitleText bold TGMDMATH"), page.markdown.text)
            XCTAssertEqual(page.markdown.runs.compactMap(\.link), ["https://xn--e1afmkfd.xn--p1ai/%D1%91?q=a%20b"])
            XCTAssertEqual(page.markdown.runs.compactMap { $0.components.first { $0.kind == 8 }?.columns.first }, [2, 2])
            XCTAssertEqual(pictures(page), ["x^2": true, "\\frac{a}{b}": true, "\\text{цена}": false])
            XCTAssertEqual(page.formulas.first { $0.block }?.latex, "\\frac{a}{b}")
            withExtendedLifetime(service) { XCTAssertEqual(running(helper).count, 1) }
        }
    }

    func testHostileMarkdownPagesLeaveTheHelperRunning() throws {
        let service = service(), client = client(service)
        XCTAssertNotNil(page(client, "first"))
        let first = running()
        for source in [String(repeating: "- ", count: 200) + "a", String(repeating: "a\n\n", count: 30_000), String(repeating: "a", count: 40_000)] {
            XCTAssertEqual(try outcome(service, DocumentRequest(.text(.preparedMarkdown, nil), data: Data(source.utf8))), .failure(.rejected(.malformedInput)))
            XCTAssertNil(page(client, source))
        }
        for unit in ["[a](", "**a *b ", "<!-- ", "| a ", "> ", "`a``b"] {
            XCTAssertNotNil(page(client, String(repeating: String(repeating: unit, count: 20) + "\n", count: 200)), unit)
        }
        for (open, close) in [("{", "}"), ("\\sqrt{", "}"), ("x^{", "}"), ("\\left(", "\\right)"), ("\\frac{1}{", "}")] {
            let count = 4_000 / (open + close).utf8.count
            XCTAssertEqual(page(client, "$$\n" + String(repeating: open, count: count) + String(repeating: close, count: count) + "\n$$")?.formulas.count, 1, open)
        }
        XCTAssertEqual(running(), first)
    }

    func testTheSharedClientUsesTheInstalledHelper() throws {
        let previous = Platform.current
        defer { Platform.install(previous) }
        ProcessIsolatedBackend.install(directory: Self.programs)
        try checkParsing(.fast)
        XCTAssertEqual(running().count, 1)
    }

    func testRichTextKeepsItsStylesAndOnlySafeLinksInBothPrograms() throws {
        func field(_ address: String, _ shown: String) -> String { #"{\field{\*\fldinst{HYPERLINK "\#(address)"}}{\fldrslt \#(shown)}}"# }
        let head = #"{\rtf1\ansi\ansicpg1251\deff0{\fonttbl{\f0\fcharset204 Arial;}{\f1\fmodern Courier New;}}{\colortbl;\red255\green0\blue0;}"#
        let styles = #"\pard\qc\f0\fs28 {\b bold} {\i italic} {\ul under} {\strike gone} {\f1 code} {\cf1 red}\par"#
        let words = #"\pard \'cf\'f0\'e8\'e2\'e5\'f2 \uc1\u1084?\u1080?\u1088? "#
        let links = [field("https://example.org", "site"), field("javascript:alert(1)", "script"), field("file:///etc/passwd", "disk")].joined(separator: " ")
        let source = Data((head + styles + words + links + #"\par}"#).utf8)
        for helper in [IsolatedHelper.document, .documentFast] {
            let client = client(service(helper)), value = try XCTUnwrap(rich(client, source))
            XCTAssertEqual(value.text, "bold italic under gone code red\nПривет мир site script disk\n")
            XCTAssertEqual(pieces(value) { $0.bold }, ["bold"])
            XCTAssertEqual(pieces(value) { $0.italic }, ["italic"])
            XCTAssertEqual(pieces(value) { $0.underline != nil }, ["under"])
            XCTAssertEqual(pieces(value) { $0.strikethrough != nil }, ["gone"])
            XCTAssertEqual(pieces(value) { $0.monospaced }, ["code"])
            XCTAssertEqual(pieces(value) { $0.foreground == [1, 0, 0, 1] }, ["red"])
            XCTAssertEqual(pieces(value) { $0.alignment == 1 }.joined(), "bold italic under gone code red\n")
            XCTAssertEqual(pieces(value) { $0.link != nil }, ["site"])
            XCTAssertEqual(value.runs.compactMap(\.link), ["https://example.org"])
            withExtendedLifetime(client) { XCTAssertEqual(running(helper).count, 1) }
        }
        let japanese = Data(#"{\rtf1\ansi\ansicpg932 \'93\'fa\'96\'7b}"#.utf8)
        let reader = client(service())
        XCTAssertEqual(rich(reader, japanese)?.text, "日本")
        XCTAssertEqual(rich(reader, Data(#"{\rtf1 \u65279?marked}"#.utf8))?.text, "\u{feff}marked")
        XCTAssertNil(poison)
    }

    func testALibreOfficeExportWithAnUnusedSymbolFontAndAnUnnamedOneComesThrough() throws {
        let export = #"""
        {\rtf1\ansi\deff3\adeflang1025
        {\fonttbl{\f0\froman\fprq2\fcharset0 Times New Roman;}{\f1\froman\fprq2\fcharset2 Symbol;}{\f3\froman\fprq2\fcharset0 Liberation Serif{\*\falt Times New Roman};}{\f4\fnil\fprq2\fcharset0 ;}{\f6\fswiss\fprq0\fcharset128 Arial Unicode MS;}}
        {\colortbl;\red0\green0\blue0;\red0\green0\blue255;}
        {\stylesheet{\s0\snext0\loch\f3\fs24 Normal;}{\*\cs15\snext15\ulc0\cf2\ul Hyperlink;}}
        {\*\generator LibreOffice/26.2.4.2$MacOSX_AARCH64}\deftab709
        \pard\plain \s0\nowidctlpar\cf0\loch\f3\fs24\ql\ltrpar{\b
        \u1055\'3f\u1088\'3f\u1080\'3f\u1074\'3f\u1077\'3f\u1090\'3f}{
         }{\loch\hich\dbch\i
        \u26085\'3f\u26412\'3f\u-30050\'3f}{\loch\hich\dbch
         \uc0 \u-10179\uc1 \u-8704\'3f }{\f4
        plain }{{\field{\*\fldinst HYPERLINK "https://example.org/" }{\fldrslt {\ulc0\cf2\ul
        site}}}}
        \par }
        """#
        let value = try XCTUnwrap(rich(client(service()), Data(export.utf8)))
        XCTAssertEqual(value.text, "Привет 日本語 😀 plain site\n")
        XCTAssertEqual(pieces(value) { $0.bold }, ["Привет"])
        XCTAssertEqual(pieces(value) { $0.italic }, ["日本語"])
        XCTAssertEqual(pieces(value) { $0.fontName == nil }, ["plain "])
        XCTAssertFalse(value.runs.contains { $0.fontName == "Symbol" })
        XCTAssertEqual(pieces(value) { $0.link == "https://example.org/" }, ["site"])
        XCTAssertEqual(pieces(value) { $0.underline != nil }, ["site"])
        XCTAssertEqual(pieces(value) { $0.foreground == [0, 0, 1, 1] }, ["site"])
    }

    func testTextThatStartsWithAByteOrderMarkComesBackAndIsNotRememberedAsDamaged() throws {
        let client = client(service())
        let cases = [("<p>\u{feff}x</p>", "\u{feff}x"), ("<p>&#xFEFF;x</p>", "\u{feff}x"), ("<p>y\u{feff}x</p>", "y\u{feff}x"),
                     ("<p>&#xFEFF;</p>", "\u{feff}"), ("\u{feff}<p>x</p>", "x")]
        for (source, expected) in cases + cases {
            let value = try XCTUnwrap(html(client, source), source.debugDescription)
            XCTAssertEqual(Array(value.text.trimmingCharacters(in: .newlines).utf8), Array(expected.utf8), source.debugDescription)
        }
        XCTAssertNil(poison)
    }

    func testTheRichTextFilePreviewGetsItsTextFromTheProgram() throws {
        let client = client(service())
        let file = scratch.appendingPathComponent("note.rtf"), folder = scratch.appendingPathComponent("note.rtfd", isDirectory: true)
        let source = Data(#"{\rtf1 {\b bold} plain}"#.utf8)
        try source.write(to: file)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try source.write(to: folder.appendingPathComponent("TXT.rtf"))
        let flat = scratch.appendingPathComponent("flat.rtfd")
        var data = Data("rtfd".utf8)
        data.append(contentsOf: [0, 0, 0, 0, 3, 0, 0, 0, 1, 0, 0, 0, 7, 0, 0, 0])
        data.append(contentsOf: "TXT.rtf".utf8)
        data.append(contentsOf: [UInt8(source.count + 8), 0, 0, 0, 1, 0, 0, 0, UInt8(source.count), 0, 0, 0])
        data.append(source)
        try data.write(to: flat)
        for url in [file, folder, flat] {
            var shown: DocumentAttributedText?
            let preview: (data: Data, ext: String)? = answer { done in
                DocumentFilePreview.prepareDocument(at: url, client: client, pdf: { content in
                    guard case let .rich(value) = content else { return nil }
                    shown = value
                    return Data("page".utf8)
                }, completion: done)
            }
            XCTAssertEqual(preview?.ext, "pdf", url.lastPathComponent)
            let value = try XCTUnwrap(shown, url.lastPathComponent)
            XCTAssertEqual(value.text, "bold plain")
            XCTAssertEqual(pieces(value) { $0.bold }, ["bold"])
        }
        XCTAssertEqual(running().count, 1)
    }

    func testRichTextThatIsDamagedOrTooLargeIsRefusedAndTheHelperGoesOn() throws {
        let service = service(), client = client(service), head = "{\\rtf1 "
        XCTAssertEqual(rich(client, Data((head + "first}").utf8))?.text, "first")
        let first = running()
        XCTAssertEqual(first.count, 1)
        let pages = Data("{\\rtf1\\ansicpg932 ".utf8), units: [UInt8] = [0x93, 0xfa, 0xff]
        let slowest = pages + Data((pages.count ..< DocumentTextPolicy.maximumInputBytes).map { units[$0 % 3] })
        let deep = Data((head + String(repeating: "{", count: 10_000)).utf8)
        for damaged in [Data("{\\rt".utf8), Data([0, 0xff, 0xfe, 0x80]), deep, slowest] {
            XCTAssertEqual(try outcome(service, DocumentRequest(.text(.sanitizedRTF, nil), data: damaged)), .failure(.rejected(.malformedInput)))
            XCTAssertNil(rich(client, damaged))
        }
        XCTAssertEqual(rich(client, Data((head + "{\\b cut").utf8))?.text, "cut")
        let over = Data((head + String(repeating: "a", count: DocumentTextPolicy.maximumInputBytes - head.utf8.count + 1)).utf8)
        XCTAssertNil(rich(client, over))
        XCTAssertNil(DocumentRequest(.text(.sanitizedRTF, nil), data: over).message)
        let large = head + String(repeating: "\\b a\\b0 a", count: 8_000) + String(repeating: "b", count: 380_000) + "}"
        let value = try XCTUnwrap(rich(client, Data(large.utf8)))
        XCTAssertEqual([value.text.utf16.count, value.runs.count], [396_000, 16_000])
        XCTAssertEqual(running(), first)
    }

    func testDamagedInputIsRefusedAndTheHelperKeepsRunning() throws {
        let service = service(), client = client(service)
        XCTAssertNotNil(html(client, "<p>first</p>"))
        let first = running()
        XCTAssertEqual(first.count, 1)
        let damaged = [Data("BEGIN:VCARD".utf8), Data([0, 0xff, 0xfe, 0x80]), Self.card.prefix(60)]
        for card in damaged {
            XCTAssertEqual(try outcome(service, DocumentRequest(.native(.contact), data: Data(card))), .failure(.rejected(.malformedInput)))
            XCTAssertNil(answer { client.parseContact(data: Data(card), completion: $0) } as DocumentContact?)
        }
        XCTAssertNil(html(client, String(repeating: "<div>", count: 10_000)))
        XCTAssertNotNil(html(client, "<p>open <b>tags"))
        XCTAssertEqual(running(), first)
    }

    private func iconRequest(_ data: Data, kind: DocumentNativeKind = .favicon, size: CGSize = .zero) throws -> DocumentRequest {
        let input = DocumentFaviconInput(data: data, size: size, scale: 1, allowSVG: false)
        return DocumentRequest(.native(kind), data: try XCTUnwrap(DocumentWire.encode(input)))
    }

    func testFaviconKeepsNativePixelsThroughTheImageImporter() throws {
        let pixels: [UInt8] = [128, 0, 0, 128, 0, 0, 255, 255]
        let png = try XCTUnwrap(PlatformPNG.encode(width: 2, height: 1, premultipliedRGBA: pixels))
        let importer = DocumentImageImport<DocumentImagePreview>(faviconSize: CGSize(width: 20, height: 20), scale: 2, allowSVG: true, client: client(service(.documentFast))) { $0 }
        defer { importer.cancel() }
        let icon = try XCTUnwrap(answer { done in
            importer.load(png, completion: done)
            return DocumentCancellation()
        } as DocumentImagePreview?)
        XCTAssertEqual(icon.size, CGSize(width: 2, height: 1))
        XCTAssertEqual([icon.width, icon.height], [2, 1])
        XCTAssertEqual(icon.data, Data(pixels))
        XCTAssertEqual(icon.makeImage()?.pixels(width: 2, height: 1, colorSpace: .sRGB)?.premultipliedRGBA, Data(pixels))
        XCTAssertEqual(running(.documentFast).count, 1)
    }

    func testSizedIconSelectsOneFrameAndHonorsTheBitmapMask() throws {
        let png = try XCTUnwrap(PlatformPNG.encode(width: 1, height: 1, premultipliedRGBA: [0, 0, 255, 255]))
        var icon = Data([0, 0, 1, 0, 2, 0])
        icon += Data([2, 2, 0, 0, 1, 0, 32, 0, 64, 0, 0, 0, 38, 0, 0, 0])
        icon += Data([1, 1, 0, 0, 1, 0, 32, 0, try XCTUnwrap(UInt8(exactly: png.count)), 0, 0, 0, 102, 0, 0, 0])
        icon += Data([40, 0, 0, 0, 2, 0, 0, 0, 4, 0, 0, 0, 1, 0, 32, 0]) + Data(count: 24)
        icon += Data([0, 255, 0, 0, 255, 0, 0, 0, 0, 0, 255, 0, 255, 255, 255, 0])
        icon += Data([0, 0, 0, 0, 64, 0, 0, 0]) + png
        let helper = service(.document)
        func sized(_ side: Int) throws -> DocumentImagePreview {
            let size = CGSize(width: side, height: side)
            let reply = try outcome(helper, iconRequest(icon, kind: .sizedImage, size: size)).get()
            let preview = try XCTUnwrap(DocumentWire.decode(DocumentImagePreview.self, data: reply))
            XCTAssertEqual(preview.size, size)
            return preview
        }
        XCTAssertEqual(try sized(1).data, Data([0, 0, 255, 255]))
        let larger = try sized(20)
        XCTAssertEqual([larger.width, larger.height], [2, 2])
        XCTAssertEqual(larger.data, Data([255, 0, 0, 255, 0, 0, 0, 0, 0, 255, 0, 255, 0, 0, 255, 255]))
        icon[38 + 40 + 3] = 128
        XCTAssertEqual(try sized(2).data, Data(count: 8) + Data([0, 128, 0, 128, 0, 0, 0, 0]))
    }

    private func extendedBitmap(_ header: UInt8, compression: UInt8 = 3) -> Data {
        var bitmap = Data([header, 0, 0, 0, 2, 0, 0, 0, 4, 0, 0, 0, 1, 0, 32, 0, compression]) + Data(count: 23)
        bitmap += Data([0, 0, 255, 0, 0, 255, 0, 0, 255, 0, 0, 0, 0, 0, 0, 255, 66, 71, 82, 115])
        bitmap += Data(count: Int(header) - bitmap.count)
        bitmap += Data([0, 255, 0, 128, 255, 0, 0, 255, 0, 0, 255, 255, 255, 255, 255, 0])
        return bitmap + Data([128, 0, 0, 0, 0, 0, 0, 0])
    }

    private func iconFile(_ frames: Data...) -> Data {
        var file = Data([0, 0, 1, 0, UInt8(frames.count), 0])
        var offset = 6 + frames.count * 16
        for frame in frames {
            file += Data([2, 2, 0, 0, 1, 0, 32, 0, UInt8(frame.count), 0, 0, 0, UInt8(offset), 0, 0, 0])
            offset += frame.count
        }
        for frame in frames { file += frame }
        return file
    }

    func testExtendedIconAlphaAndMask() throws {
        let helper = service()
        func pixels(_ bitmap: Data) throws -> Data {
            let reply = try outcome(helper, iconRequest(iconFile(bitmap))).get()
            return try XCTUnwrap(DocumentWire.decode(DocumentImagePreview.self, data: reply)).data
        }
        let expected = Data([255, 0, 0, 255, 0, 0, 0, 0, 0, 128, 0, 128, 0, 0, 255, 255])
        var v4 = extendedBitmap(108, compression: 0), v5 = extendedBitmap(124)
        XCTAssertEqual(try pixels(v4), expected)
        XCTAssertEqual(try pixels(v5.dropLast(8)), expected)
        v4[55] = 0
        v5[55] = 0
        XCTAssertEqual(try pixels(v4), expected)
        let masked = Data([255, 0, 0, 255, 255, 255, 255, 255, 0, 0, 0, 0, 0, 0, 255, 255])
        XCTAssertEqual(try pixels(v5), masked)
        for offset in [3, 7, 11] { v4[108 + offset] = 0 }
        XCTAssertEqual(try pixels(v4), masked)
        v4[55] = 255
        XCTAssertEqual(try pixels(v4), Data(count: 16))
    }

    func testExtendedIconSelectionAndRecovery() throws {
        let helper = service(.document)
        let size = CGSize(width: 20, height: 20)
        func first(_ icon: Data) throws -> Data {
            let reply = try outcome(helper, iconRequest(icon, kind: .sizedImage, size: size)).get()
            let preview = try XCTUnwrap(DocumentWire.decode(DocumentImagePreview.self, data: reply))
            XCTAssertEqual(preview.size, size)
            return preview.data.prefix(4)
        }
        let v5 = extendedBitmap(124)
        let old = Data([40]) + v5[1 ..< 16] + Data(count: 24) + Data(repeating: 255, count: 24)
        let red = Data([255, 0, 0, 255]), white = Data(repeating: 255, count: 4)
        XCTAssertEqual(try first(iconFile(v5, old)), red)
        let before = running(.document)
        XCTAssertEqual(before.count, 1)
        XCTAssertEqual(try first(iconFile(old, v5)), white)
        var invalid: [Data] = [v5.prefix(108), v5.dropLast(), v5.dropLast(9)]
        for offset in [0, 4, 8, 12, 14, 16, 32, 40, 55, 56, 112, 116, 120] {
            var bad = v5
            bad[offset] ^= 1
            invalid.append(bad)
        }
        for bad in invalid {
            XCTAssertEqual(try outcome(helper, iconRequest(iconFile(bad))), .failure(.rejected(.malformedInput)))
            XCTAssertEqual(try first(iconFile(bad, old)), white)
        }
        XCTAssertEqual(try first(iconFile(v5)), red)
        XCTAssertEqual(running(.document), before)
    }

    func testPaletteIconRowsArePaddedAndIndicesMustExist() throws {
        var icon = Data([0, 0, 1, 0, 1, 0, 3, 1, 2, 0, 1, 0, 4, 0, 56, 0, 0, 0, 22, 0, 0, 0])
        icon += Data([40, 0, 0, 0, 3, 0, 0, 0, 2, 0, 0, 0, 1, 0, 4, 0]) + Data(count: 16)
        icon += Data([2, 0, 0, 0, 0, 0, 0, 0, 255, 0, 0, 0, 0, 0, 255, 0])
        icon += Data([0x10, 0x10, 0, 0, 0x20, 0, 0, 0])
        let helper = service()
        let reply = try outcome(helper, iconRequest(icon)).get()
        let preview = try XCTUnwrap(DocumentWire.decode(DocumentImagePreview.self, data: reply))
        XCTAssertEqual(preview.data, Data([255, 0, 0, 255, 0, 0, 255, 255, 0, 0, 0, 0]))
        icon[icon.count - 8] = 0x20
        XCTAssertEqual(try outcome(helper, iconRequest(icon)), .failure(.rejected(.malformedInput)))
    }

    private func decodedIcon(_ encoded: String, using helper: IsolatedService) throws -> DocumentImagePreview {
        let input = try XCTUnwrap(Data(base64Encoded: encoded))
        let reply = try outcome(helper, iconRequest(input)).get()
        return try XCTUnwrap(DocumentWire.decode(DocumentImagePreview.self, data: reply))
    }

    func testAdam7IconReconstructsFilteredPassesAndPackedPaletteRows() throws {
        let helper = service()
        let gray = try decodedIcon("iVBORw0KGgoAAAANSUhEUgAAAAkAAAAJCAAAAAGy/WlaAAAAV0lEQVR4nGNi4GDx4GBhYfZiVhGTYGRiYVDTYlJRYRASEZOQAjKAgImRmZWdRYiJiYlZhouLi9EcyGLw9Pb1Z+FkhAJmcS4oYNSFiTHYOzg6Obu4urkDAFS7B7d/guhtAAAAAElFTkSuQmCC", using: helper)
        XCTAssertEqual([gray.width, gray.height], [9, 9])
        var ramp = Data()
        for value in UInt8(0) ... 80 { ramp.append(contentsOf: [value, value, value, 255]) }
        XCTAssertEqual(gray.data, ramp)

        let indexed = try decodedIcon("iVBORw0KGgoAAAANSUhEUgAAAAUAAAADAgMAAAFRXx39AAAACVBMVEX/AAAA/wAAAP8tSs2KAAAAA3RSTlP/gAB/bWh4AAAAF0lEQVR4nGNiYHZgamCewOLA9IApsQEAE3MDZOsY2T8AAAAASUVORK5CYII=", using: helper)
        let palette: [[UInt8]] = [[255, 0, 0, 255], [0, 128, 0, 128], [0, 0, 0, 0]]
        var expected = Data()
        for y in 0 ..< 3 {
            for x in 0 ..< 5 { expected.append(contentsOf: palette[(x + y) % 3]) }
        }
        XCTAssertEqual(indexed.data, expected)
    }

    func testSixteenBitIconUsesFullTransparencyKeyBeforeRounding() throws {
        let helper = service()
        func pixels(_ encoded: String) throws -> Data {
            try decodedIcon(encoded, using: helper).data
        }
        let rgb = try pixels("iVBORw0KGgoAAAANSUhEUgAAAAIAAAABEAIAAAAr0DSeAAAABnRSTlMSNP//NFYtpo9tAAAAE0lEQVR4nGMUMvn/3ySMgZEBCAAaGgLROpazlgAAAABJRU5ErkJggg==")
        XCTAssertEqual(rgb, Data([0, 0, 0, 0, 18, 255, 52, 255]))
        let gray = try pixels("iVBORw0KGgoAAAANSUhEUgAAAAIAAAABEAAAAAH23syDAAAAAnRSTlMBAG+I/HkAAAAOSURBVHicY2JkYGJkBAAAIAAIS+Jj3wAAAABJRU5ErkJggg==")
        XCTAssertEqual(gray, Data([0, 0, 0, 0, 1, 1, 1, 255]))
        let rgba = try pixels("iVBORw0KGgoAAAANSUhEUgAAAAIAAAACEAYAAAAiJtFnAAAAGklEQVR4nGP8/58BiBoagAQYsDAwMDEyIAEAx4QHAyRs7tIAAAAASUVORK5CYII=")
        let row = Data([128, 1, 127, 128, 127, 1, 127, 128])
        XCTAssertEqual(rgba, row + row)
        let tinyICO = try pixels("AAABAAEAAQEAAAEAIABGAAAAFgAAAIlQTkcNChoKAAAADUlIRFIAAAABAAAAARAEAAABkovg1wAAAA1JREFUeJxj+c/Q0AAABZUCBN1H7JYAAAAASUVORK5CYII=")
        XCTAssertEqual(tinyICO, Data([127, 127, 127, 128]))
    }

    func testInvalidPNGPassesAreRejectedAndTheNextIconStillLoads() throws {
        let helper = service()
        let short = "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABEAAAAAH23syDAAAADUlEQVR4nGNiZGBiBAAAGAAHDXwCWAAAAABJRU5ErkJggg=="
        let extra = "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABEAAAAAH23syDAAAAD0lEQVR4nGNiZGBiZGQAAAAoAAgf/TQSAAAAAElFTkSuQmCC"
        let badFilter = "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABEAAAAAH23syDAAAADklEQVR4nGNiZGBlZAQAACkAC9f/APMAAAAASUVORK5CYII="
        let badMode = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAALUcPp5AAAACklEQVR4nGNYBQAArACrZgvkawAAAABJRU5ErkJggg=="
        let invalidPaletteDepth = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABEAMAAAB4W+j4AAAAA1BMVEUAAACnej3aAAAAC0lEQVR4nGNgYAAAAAMAAbitOmMAAAAASUVORK5CYII="
        let good = "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABEAAAAAH23syDAAAAAnRSTlMBAG+I/HkAAAAOSURBVHicY2JkYGJkBAAAIAAIS+Jj3wAAAABJRU5ErkJggg=="
        let before = try decodedIcon(good, using: helper)
        let first = running()
        XCTAssertEqual(first.count, 1)
        for encoded in [short, extra, badFilter, badMode, invalidPaletteDepth] {
            let request = try iconRequest(XCTUnwrap(Data(base64Encoded: encoded)))
            XCTAssertEqual(try outcome(helper, request), .failure(.rejected(.malformedInput)))
        }
        XCTAssertEqual(try decodedIcon(good, using: helper).data, before.data)
        XCTAssertEqual(running(), first)
    }

    func testIconBoundsAndRecoveryInTheSameHelper() throws {
        let helper = service()
        let indexed = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAMAAAABAgMAAABmjvwnAAAACVBMVEUA////AAAAAP/+2OFXAAAAAnRSTlMAgJsrThgAAAAFSURBVHicY5AASWhTuAAAAAVJREFUAAAaABk5VtevAAAAAElFTkSuQmCC"))
        let tooWide = try XCTUnwrap(PlatformPNG.encode(width: 8193, height: 1, premultipliedRGBA: [UInt8](repeating: 0, count: 8193 * 4)))
        let extraPixels = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgQAAAAAwAAXxMRMIAAAAASUVORK5CYII="))
        let outside = Data([0, 0, 1, 0, 1, 0, 16, 16, 0, 0, 1, 0, 32, 0, 64, 0, 0, 0, 255, 255, 255, 255])
        var badCRC = indexed
        badCRC[29] ^= 1
        XCTAssertEqual(try outcome(helper, iconRequest(indexed, kind: .sizedImage)), .failure(.rejected(.malformedInput)))
        let first = running()
        XCTAssertEqual(first.count, 1)
        for data in [tooWide, extraPixels, outside, badCRC, Data(indexed.dropLast())] {
            XCTAssertEqual(try outcome(helper, iconRequest(data)), .failure(.rejected(.malformedInput)))
        }
        XCTAssertEqual(try outcome(helper, iconRequest(Data("<svg/>".utf8))), .failure(.rejected(.malformedInput)))
        XCTAssertEqual(try outcome(helper, iconRequest(Data("%PDF-1.4".utf8))), .failure(.rejected(.unsupportedInput)))
        let reply = try outcome(helper, iconRequest(indexed)).get()
        let icon = try XCTUnwrap(DocumentWire.decode(DocumentImagePreview.self, data: reply))
        XCTAssertEqual(icon.data, Data([0, 0, 0, 0, 128, 0, 0, 128, 0, 0, 255, 255]))
        XCTAssertEqual(try outcome(helper, iconRequest(indexed + Data("\n<!-- served by a proxy -->".utf8))).get(), reply)
        XCTAssertEqual(running(), first)
    }

    private func photo(_ discs: [(x: Int, y: Int, radius: Int, color: [UInt8])], width: Int = 120, height: Int = 90, colorSpace: PlatformColorSpace = .sRGB) throws -> PlatformImage {
        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height * 4)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let disc = discs.first { ($0.x - x) * ($0.x - x) + ($0.y - y) * ($0.y - y) <= $0.radius * $0.radius }
                pixels += disc?.color ?? [UInt8(60 + y * 30 / height), UInt8(110 + x * 20 / width), UInt8(70 + (x * 7 + y * 13) % 5), 255]
            }
        }
        let layout = PlatformPixelLayout(width: width, height: height, bytesPerRow: width * 4, format: .rgba8, colorSpace: colorSpace)
        return try XCTUnwrap(PlatformImage(data: Data(pixels), layout: layout))
    }

    func testAnObjectIsCutOutOfAPhoto() throws {
        let service = service(.documentRecognition), client = client(service), red: [UInt8] = [220, 40, 30, 255], blue: [UInt8] = [30, 50, 230, 255]
        let one = try photo([(60, 45, 19, red)])
        let lifted = try XCTUnwrap(answer { client.liftSubject(image: one, point: nil, completion: $0) } as DocumentLiftedSubject?)
        XCTAssertEqual(lifted.rect.minX, 0.34, accuracy: 0.02)
        XCTAssertEqual(lifted.rect.minY, 0.283, accuracy: 0.02)
        XCTAssertEqual(lifted.image.width, 39, accuracy: 3)
        XCTAssertEqual(lifted.image.height, 39, accuracy: 3)
        let pixels = try [UInt8](XCTUnwrap(lifted.image.pixels).premultipliedRGBA), middle = (lifted.image.height / 2 * lifted.image.width + lifted.image.width / 2) * 4
        XCTAssertEqual(Array(pixels[middle ..< middle + 4]), red)
        XCTAssertEqual(pixels[3], 0)
        let two = try photo([(30, 45, 16, red), (90, 45, 16, blue)])
        for (x, color) in [(0.25, red), (0.75, blue)] {
            let part = try XCTUnwrap(answer { client.liftSubject(image: two, point: CGPoint(x: x, y: 0.5), completion: $0) } as DocumentLiftedSubject?)
            XCTAssertEqual(part.rect.midX, CGFloat(x), accuracy: 0.03)
            let pixels = try [UInt8](XCTUnwrap(part.image.pixels).premultipliedRGBA), middle = (part.image.height / 2 * part.image.width + part.image.width / 2) * 4
            XCTAssertEqual(Array(pixels[middle ..< middle + 4]), color)
        }
        let wide = try photo([(60, 45, 19, [200, 60, 50, 255])], colorSpace: .displayP3)
        let vivid = try XCTUnwrap(answer { client.liftSubject(image: wide, point: nil, completion: $0) } as DocumentLiftedSubject?).image
        XCTAssertGreaterThan(try XCTUnwrap(vivid.pixels).premultipliedRGBA[(vivid.height / 2 * vivid.width + vivid.width / 2) * 4], 205)
        let empty = try photo([])
        XCTAssertNil(answer { client.liftSubject(image: empty, point: nil, completion: $0) } as DocumentLiftedSubject?)
        XCTAssertNil(poison)
        XCTAssertEqual(running(.documentRecognition).count, 1)
    }

    func testAPhotoWithoutItsColorSpaceIsRefused() throws {
        let surface = try XCTUnwrap(DocumentSurface(width: 32, height: 32, bytesPerRow: 128, pixels: Data(count: 32 * 128)))
        let service = service(.documentRecognition), request = DocumentRequest(.liftSubject(nil), data: Data([9]), surface: surface)
        XCTAssertEqual(try outcome(service, request), .failure(.rejected(.internalError)))
        XCTAssertEqual(try outcome(service, DocumentRequest(.liftSubject(nil), data: Data([0]), surface: surface)), .success(Data()))
    }

    private func svg(_ body: String, _ frame: String = "width=\"40\" height=\"20\"") -> Data {
        Data("<?xml version=\"1.0\"?><!DOCTYPE svg><svg xmlns=\"http://www.w3.org/2000/svg\" \(frame)>\(body)</svg>".utf8)
    }

    private func colors(_ image: PlatformImage, _ points: [(x: Int, y: Int)]) throws -> [[UInt8]] {
        let pixels = try XCTUnwrap(image.pixels).premultipliedRGBA
        return points.map { point in pixels.dropFirst((point.y * image.width + point.x) * 4).prefix(4).map { $0 } }
    }

    func testAnSVGFileHasAColorPreviewFromBothPrograms() throws {
        let file = scratch.appendingPathComponent("picture.svg"), outside = scratch.appendingPathComponent("outside.svg")
        try svg("<rect width=\"40\" height=\"20\"/>").write(to: outside)
        let data = svg("""
        <style>.a { fill: #ff8000 }</style>
        <linearGradient id="g"><stop offset=".5" stop-color="#fff"/><stop offset=".5" stop-color="#00f"/></linearGradient>
        <rect class="a" width="10" height="20"/><circle cx="15" cy="10" r="5" fill="none" stroke="lime" stroke-width="2"/><rect x="20" width="10" height="20" fill="url(#g)"/>
        <g opacity=".5"><rect x="30" width="10" height="20" fill="blue"/><rect x="30" width="10" height="10" fill="red"/></g><image href="\(outside.absoluteString)" width="40" height="20"/>
        """)
        try data.write(to: file)
        let points: [(x: Int, y: Int)] = [(5, 10), (15, 10), (10, 10), (21, 5), (28, 5), (35, 5), (35, 15)]
        let expected: [[UInt8]] = [[255, 128, 0, 255], [0, 0, 0, 0], [0, 255, 0, 255], [255, 255, 255, 255], [0, 0, 255, 255], [128, 0, 0, 128], [0, 0, 128, 128]]
        for helper in [IsolatedHelper.document, .documentFast] {
            let service = service(helper), client = client(service)
            for (side, factor) in [(60, 1.5), (40, 1), (900, 2)] {
                let preview = try XCTUnwrap(answer { DocumentFilePreview.prepare(at: file, size: CGSize(width: side, height: side), client: client, raster: { _, _ in nil }, completion: $0) } as PlatformImage?)
                XCTAssertEqual([preview.width, preview.height], [Int(40 * factor), Int(20 * factor)])
                XCTAssertEqual(try colors(preview, points.map { (Int(Double($0.x) * factor), Int(Double($0.y) * factor)) }), expected, "\(helper.name) \(side)")
            }
            let page = try XCTUnwrap(answer { client.renderPDFNatural(data: data, includeText: false, completion: $0) } as DocumentPDFPage?)
            XCTAssertEqual(page.imageSize, CGSize(width: 40, height: 20))
            XCTAssertEqual([page.raster.width, page.raster.height, page.pageCount], [80, 40, 1])
            XCTAssertEqual(try colors(page.raster, points.map { ($0.x * 2, $0.y * 2) }), expected)
            XCTAssertEqual(running(helper).count, 1)
        }
    }

    func testAnSVGDiagramHasItsArrowsAndItsTextFromBothPrograms() throws {
        let data = svg("""
        <marker id="m" markerWidth="4" markerHeight="4" refX="2" refY="2" orient="auto"><path d="M0 0h4v2h-4z" fill="lime"/></marker>
        <path d="M5 5h30" stroke="blue" stroke-width="2" marker-end="url(#m)"/><text x="20" y="18" font-size="10" text-anchor="middle" fill="red">&#x2588;</text>
        """)
        #if os(Windows)
        let fonts = ["C:\\Windows\\Fonts\\arial.ttf"]
        #else
        let fonts = ["liberation/LiberationSans-Regular", "TTF/DejaVuSans", "truetype/liberation/LiberationSans-Regular",
                     "truetype/liberation2/LiberationSans-Regular", "truetype/dejavu/DejaVuSans"].map { "/usr/share/fonts/\($0).ttf" }
        #endif
        let letter: [UInt8] = fonts.contains(where: FileManager.default.fileExists) ? [255, 0, 0, 255] : [0, 0, 0, 0]
        for helper in [IsolatedHelper.document, .documentFast] {
            let page = try XCTUnwrap(answer { self.client(self.service(helper)).renderPDFNatural(data: data, includeText: false, completion: $0) } as DocumentPDFPage?)
            XCTAssertEqual(try colors(page.raster, [(20, 10), (64, 4), (76, 4), (64, 14), (40, 30), (10, 30)]), [[0, 0, 255, 255], [0, 255, 0, 255], [0, 255, 0, 255], [0, 0, 0, 0], letter, [0, 0, 0, 0]], helper.name)
        }
    }

    func testAnSVGPreviewHasTheShadowThePatternAndThePictureOfTheFile() throws {
        let data = svg("""
        <filter id="f" x="0" y="0" width="40" height="20" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB"><feOffset in="SourceAlpha" dx="4" dy="4"/><feColorMatrix values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 .5 0"/><feBlend in="SourceGraphic"/></filter>
        <pattern id="p" width="4" height="4" patternUnits="userSpaceOnUse"><rect width="2" height="4" fill="lime"/></pattern>
        <marker id="m" markerWidth="4" markerHeight="4" markerUnits="userSpaceOnUse"><rect width="4" height="4" fill="url(#p)"/></marker>
        <g filter="url(#f)"><rect width="8" height="8" fill="red"/><path d="M0 12h1" marker-start="url(#m)"/></g><rect x="12" width="8" height="20" fill="url(#p)"/>
        <image x="20" width="20" height="20" preserveAspectRatio="none" image-rendering="pixelated" href="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAAEUlEQVR42mP438Dwn4HhfwMAEvoD/mzdAJcAAAAASUVORK5CYII="/>
        """)
        let points: [(x: Int, y: Int)] = [(4, 4), (10, 10), (2, 10), (1, 14), (3, 14), (5, 18), (7, 18), (13, 5), (15, 5), (17, 15), (25, 5), (35, 15)]
        let expected: [[UInt8]] = [[255, 0, 0, 255], [0, 0, 128, 128], [0, 0, 0, 0], [0, 255, 0, 255], [0, 0, 0, 0], [0, 0, 128, 128], [0, 0, 0, 0], [0, 255, 0, 255], [0, 0, 0, 0], [0, 255, 0, 255], [255, 128, 0, 255], [0, 0, 128, 128]]
        for helper in [IsolatedHelper.document, .documentFast] {
            let page = try XCTUnwrap(answer { self.client(self.service(helper)).renderPDFNatural(data: data, includeText: false, completion: $0) } as DocumentPDFPage?)
            XCTAssertEqual([page.raster.width, page.raster.height], [80, 40])
            XCTAssertEqual(try colors(page.raster, points.map { ($0.x * 2, $0.y * 2) }), expected, helper.name)
        }
    }

    func testDamagedAndLargeSVGFilesLeaveTheHelperRunning() throws {
        let service = service(), client = client(service), size = CGSize(width: 64, height: 64), good = svg("<rect width=\"40\" height=\"20\"/>")
        let first = try outcome(service, iconRequest(good, kind: .boundedImage, size: size)).get(), process = running()
        let damaged = [Data(good.dropLast(3)), Data(good.map { $0 == 0x22 ? 0 : $0 }), Data("<svg/>".utf8), Data("<html/>".utf8), svg("<g></b>"), svg("", "width=\"9000\" height=\"9\""),
                       Data("<!DOCTYPE svg [<!ENTITY a \"b\">]>".utf8) + Data("<svg width=\"4\" height=\"4\"/>".utf8), svg(String(repeating: "<g>", count: 100) + "<path d=\"M0 0h9v9\"/>" + String(repeating: "</g>", count: 100)), svg(String(repeating: "<g/>", count: 1 << 17))]
        for data in damaged {
            XCTAssertEqual(try outcome(service, iconRequest(data, kind: .boundedImage, size: size)), .failure(.rejected(.malformedInput)), String(decoding: data.prefix(160), as: UTF8.self))
        }
        for data in [Data("%PDF-1.4".utf8), Data([0x89, 0x50, 0x4e, 0x47]), Data(" text".utf8)] {
            XCTAssertEqual(try outcome(service, iconRequest(data, kind: .boundedImage, size: size)), .failure(.rejected(.unsupportedInput)))
        }
        XCTAssertNil(poison)
        XCTAssertNil(answer { client.renderPDFNatural(data: damaged[0], includeText: false, completion: $0) } as DocumentPDFPage?)
        XCTAssertEqual(try outcome(service, iconRequest(good, kind: .boundedImage, size: size)).get(), first)
        let large = try XCTUnwrap(answer { client.renderPDFNatural(data: svg("<rect width=\"8\" height=\"8\" fill=\"red\"/>", "width=\"8192\" height=\"8192\""), includeText: false, completion: $0) } as DocumentPDFPage?)
        XCTAssertEqual(large.imageSize, CGSize(width: 8192, height: 8192))
        XCTAssertGreaterThan(large.raster.width, 4000)
        XCTAssertEqual(try colors(large.raster, [(1, 1), (9, 9)]), [[255, 0, 0, 255], [0, 0, 0, 0]])
        XCTAssertEqual(running(), process)
    }

    private func pixel(_ image: DocumentImagePreview, _ x: Int, _ y: Int) -> [UInt8] {
        let start = image.data.startIndex + (y * image.width + x) * 4
        return Array(image.data[start ..< start + 4])
    }

    func testPreparedSVGRendersAndRejectsInvalidInputThroughTheHelper() throws {
        func word(_ value: UInt32) -> Data {
            Data([UInt8(value & 0xff), UInt8((value >> 8) & 0xff), UInt8((value >> 16) & 0xff), UInt8((value >> 24) & 0xff)])
        }
        func floatBytes(_ value: Float) -> Data { word(value.bitPattern) }
        var prepared = word(10) + word(10)
        prepared.append(contentsOf: [1, 255, 3])
        prepared.append(4); prepared += floatBytes(0) + floatBytes(0)
        prepared.append(5); prepared += floatBytes(5) + floatBytes(0)
        prepared.append(5); prepared += floatBytes(5) + floatBytes(10)
        prepared.append(5); prepared += floatBytes(0) + floatBytes(10)
        prepared.append(contentsOf: [7, 8])

        XCTAssertNil(DocumentWire.encode(DocumentFaviconInput(data: Data(), size: CGSize(width: 20, height: 20), scale: 1, allowSVG: true)))
        for helper in [IsolatedHelper.document, .documentFast] {
            let service = service(helper)
            for (size, scale, expectedSide) in [
                (CGSize(width: 20, height: 20), CGFloat(1), 20),
                (CGSize(width: 10, height: 10), CGFloat(2), 20),
                (.zero, CGFloat(1), 10),
                (.zero, CGFloat(2), 20),
            ] {
                let input = DocumentFaviconInput(data: prepared, size: size, scale: scale, allowSVG: true)
                let reply = try outcome(service, DocumentRequest(.native(.preparedSVG), data: try XCTUnwrap(DocumentWire.encode(input)))).get()
                let preview = try XCTUnwrap(DocumentWire.decode(DocumentImagePreview.self, data: reply))
                XCTAssertEqual([preview.width, preview.height], [expectedSide, expectedSide])
                XCTAssertEqual(preview.size, CGSize(width: expectedSide, height: expectedSide))
                XCTAssertTrue(preview.isValid)
                XCTAssertEqual(pixel(preview, expectedSide / 4, expectedSide / 2), [255, 255, 255, 255])
                XCTAssertEqual(pixel(preview, expectedSide * 3 / 4, expectedSide / 2), [0, 0, 0, 0])
            }
            let oversized = word(4097) + word(10) + Data([3, 7])
            let shortCurve = word(10) + word(10) + Data([6, 0, 0])
            let nanMove = word(10) + word(10) + Data([4, 0, 0, 128, 127, 0, 0, 0, 0])
            let invalid: [Data] = [Data([0]), Data("%PDF-1.4".utf8), oversized, shortCurve, nanMove]
            for bytes in invalid {
                let input = DocumentFaviconInput(data: bytes, size: CGSize(width: 20, height: 20), scale: 1, allowSVG: true)
                let encoded = try XCTUnwrap(DocumentWire.encode(input))
                XCTAssertEqual(try outcome(service, DocumentRequest(.native(.preparedSVG), data: encoded)), .failure(.rejected(.malformedInput)))
            }
            let huge = DocumentFaviconInput(data: prepared, size: CGSize(width: 4200, height: 4200), scale: 1, allowSVG: true)
            XCTAssertEqual(try outcome(service, DocumentRequest(.native(.preparedSVG), data: try XCTUnwrap(DocumentWire.encode(huge)))), .failure(.rejected(.resourceLimit)))
            let recover = DocumentFaviconInput(data: prepared, size: CGSize(width: 10, height: 10), scale: 1, allowSVG: true)
            XCTAssertNotNil(try? outcome(service, DocumentRequest(.native(.preparedSVG), data: try XCTUnwrap(DocumentWire.encode(recover)))).get())
            XCTAssertEqual(running(helper).count, 1)
        }
    }

    func testSVGFaviconsAndSizedVectorsRenderThroughTheHelper() throws {
        let split = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"80\" height=\"20\"><rect width=\"40\" height=\"20\" fill=\"red\"/><rect x=\"40\" width=\"40\" height=\"20\" fill=\"blue\"/></svg>".utf8)
        let fast = service(.documentFast)
        let importer = DocumentImageImport<DocumentImagePreview>(faviconSize: CGSize(width: 32, height: 32), scale: 2, allowSVG: true, client: client(fast)) { $0 }
        defer { importer.cancel() }
        let favicon = try XCTUnwrap(answer { done in
            importer.load(split, completion: done)
            return DocumentCancellation()
        } as DocumentImagePreview?)
        XCTAssertEqual(favicon.size, CGSize(width: 80, height: 20))
        XCTAssertEqual([favicon.width, favicon.height], [80, 20])
        XCTAssertEqual(pixel(favicon, 10, 10), [255, 0, 0, 255])
        XCTAssertEqual(pixel(favicon, 60, 10), [0, 0, 255, 255])

        for (scale, expectedWidth, expectedHeight) in [(CGFloat(1), 40, 10), (CGFloat(2), 80, 20)] {
            let sizedInput = DocumentFaviconInput(data: split, size: CGSize(width: 40, height: 40), scale: scale, allowSVG: false)
            let sizedReply = try outcome(fast, DocumentRequest(.native(.sizedImage), data: try XCTUnwrap(DocumentWire.encode(sizedInput)))).get()
            let sized = try XCTUnwrap(DocumentWire.decode(DocumentImagePreview.self, data: sizedReply))
            XCTAssertEqual(sized.size, CGSize(width: 40, height: 40))
            XCTAssertEqual([sized.width, sized.height], [expectedWidth, expectedHeight])
            XCTAssertEqual(pixel(sized, expectedWidth / 4, expectedHeight / 2), [255, 0, 0, 255])
            XCTAssertEqual(pixel(sized, expectedWidth * 3 / 4, expectedHeight / 2), [0, 0, 255, 255])
        }

        let hugeSVG = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"8192\" height=\"8192\"><rect width=\"8192\" height=\"8192\" fill=\"red\"/></svg>".utf8)
        let hugeReply = try outcome(fast, DocumentRequest(.native(.favicon), data: try XCTUnwrap(DocumentWire.encode(DocumentFaviconInput(data: hugeSVG, size: CGSize(width: 32, height: 32), scale: 1, allowSVG: true))))).get()
        let hugePreview = try XCTUnwrap(DocumentWire.decode(DocumentImagePreview.self, data: hugeReply))
        XCTAssertEqual(hugePreview.size, CGSize(width: 8192, height: 8192))
        XCTAssertTrue(hugePreview.isValid)
        XCTAssertLessThan(hugePreview.width, 4096)
        XCTAssertEqual(pixel(hugePreview, hugePreview.width / 2, hugePreview.height / 2), [255, 0, 0, 255])

        for bad in [
            Data("<svg width=\"10\"><g></b></svg>".utf8),
            Data("<!DOCTYPE svg [<!ENTITY a \"b\">]><svg width=\"4\" height=\"4\"/>".utf8),
        ] {
            let badInput = DocumentFaviconInput(data: bad, size: CGSize(width: 20, height: 20), scale: 1, allowSVG: true)
            XCTAssertEqual(try outcome(fast, DocumentRequest(.native(.favicon), data: try XCTUnwrap(DocumentWire.encode(badInput)))), .failure(.rejected(.malformedInput)))
        }
        let recovered = try outcome(fast, DocumentRequest(.native(.favicon), data: try XCTUnwrap(DocumentWire.encode(DocumentFaviconInput(data: split, size: CGSize(width: 20, height: 20), scale: 1, allowSVG: true))))).get()
        XCTAssertNotNil(DocumentWire.decode(DocumentImagePreview.self, data: recovered))
        XCTAssertEqual(running(.documentFast).count, 1)
    }

    func testMalformedFlatRTFDIsRejectedWithoutReplacingTheHelper() throws {
        let request = DocumentRequest(.text(.sanitizedRTFD, nil), data: Data("rtfd".utf8))
        for helper in IsolatedHelper.documentHelpers {
            let service = service(helper)
            XCTAssertEqual(try outcome(service, request), .failure(.rejected(.malformedInput)))
            let processes = running(helper)
            XCTAssertEqual(processes.count, 1)
            let next = client(service)
            XCTAssertNotNil(html(next, "<p>next</p>"))
            XCTAssertEqual(running(helper), processes)
        }
        XCTAssertNil(poison)
    }

    func testRequestsWithoutADecoderAreRefusedAndNotRemembered() throws {
        let bytes = Data("%PDF-1.4".utf8)
        let surface = try XCTUnwrap(DocumentSurface(width: 2, height: 2, bytesPerRow: 8, pixels: Data(count: 16)))
        let requests = [DocumentRequest(.text(.sanitizedRTFD, nil), data: bytes)]
        for helper in IsolatedHelper.documentHelpers {
            let service = service(helper)
            var unsupported = requests
            #if os(Linux) || os(Windows)
            let hasReader = helper.name == IsolatedHelper.documentRecognition.name
            #else
            let hasReader = false
            #endif
            if !hasReader {
                unsupported += [DocumentRecognitionMode.text, .textAndQR].map { DocumentRequest(.recognize($0, reportsProgress: false), surface: surface) }
            }
            for request in unsupported {
                XCTAssertEqual(try outcome(service, request), .failure(.rejected(.unsupportedInput)), "\(helper.name) \(request.kind)")
            }
            XCTAssertEqual(running(helper).count, 1)
        }
        let service = service(), client = client(service)
        XCTAssertNil(answer { client.importSanitizedText(data: Data("{\\rtf1 text}".utf8), format: .rtfd, completion: $0) } as DocumentAttributedText?)
        XCTAssertNil(poison)
        XCTAssertNotNil(html(client, "<p>next</p>"))
    }

    private func makePDF(pages: [(width: Int, height: Int, rgb: String)], encrypted: Bool = false) -> Data {
        var body = Data("%PDF-1.4\n".utf8)
        var offsets = [0]
        func appendObject(_ content: String) {
            offsets.append(body.count)
            body.append(Data("\(offsets.count - 1) 0 obj\n\(content)\nendobj\n".utf8))
        }
        let kids = (0 ..< pages.count).map { "\(3 + $0 * 2) 0 R" }.joined(separator: " ")
        appendObject("<< /Type /Catalog /Pages 2 0 R >>")
        appendObject("<< /Type /Pages /Kids [\(kids)] /Count \(pages.count) >>")
        for (index, page) in pages.enumerated() {
            let stream = "\(page.rgb) rg 0 0 \(page.width) \(page.height) re f"
            let contentNumber = 4 + index * 2
            appendObject("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(page.width) \(page.height)] /Contents \(contentNumber) 0 R >>")
            appendObject("<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream")
        }
        let encryptClause: String
        if encrypted {
            let encryptNumber = offsets.count
            let padding = String(repeating: "0", count: 32)
            appendObject("<< /Filter /Standard /V 1 /R 2 /O (\(padding)) /U (\(padding)) /P -4 >>")
            encryptClause = " /Encrypt \(encryptNumber) 0 R"
        } else {
            encryptClause = ""
        }
        let xrefOffset = body.count
        body.append(Data("xref\n0 \(offsets.count)\n0000000000 65535 f \n".utf8))
        for offset in offsets.dropFirst() {
            body.append(Data(String(format: "%010d 00000 n \n", offset).utf8))
        }
        body.append(Data("trailer\n<< /Size \(offsets.count) /Root 1 0 R\(encryptClause) >>\nstartxref\n\(xrefOffset)\n%%EOF\n".utf8))
        return body
    }

    private func assertColor(_ actual: [UInt8], equals expected: [UInt8], tolerance: Int = 2, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.count, 4, message, file: file, line: line)
        guard actual.count == 4 else { return }
        for channel in 0 ..< 4 {
            XCTAssertLessThanOrEqual(abs(Int(actual[channel]) - Int(expected[channel])), tolerance, "\(message) channel \(channel): \(actual) vs \(expected)", file: file, line: line)
        }
    }

    #if os(Windows)
    private func bitmap(width: Int, height: Int, topDown: Bool = false, _ pixel: (Int, Int) -> [UInt8]) -> [UInt8] {
        func word(_ value: Int) -> [UInt8] { (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
        var bytes = Array("BM".utf8) + word(54 + width * height * 4) + word(0) + word(54) + word(40) + word(width) + word(topDown ? -height : height)
        bytes += [1, 0, 32, 0] + [UInt8](repeating: 0, count: 24)
        for row in 0 ..< height {
            for column in 0 ..< width {
                bytes += pixel(column, topDown ? row : height - 1 - row)
                bytes.append(0)
            }
        }
        return bytes
    }

    private func shrunk(_ bytes: [UInt8], _ width: Int, _ height: Int) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: width * height * 4)
        return document_windows_pdf_bitmap_bgra(bytes, UInt32(bytes.count), Int32(width), Int32(height), &output) == 0 ? nil : output
    }

    func testAPageThatWindowsDrawsInTheScaleOfTheScreenGetsItsRequestedSize() {
        let colors: [[UInt8]] = [[10, 20, 30], [250, 0, 5], [0, 255, 90], [70, 80, 90]]
        let quarters: [UInt8] = colors.flatMap { color -> [UInt8] in color + [255] }
        for topDown in [false, true] {
            for (width, height) in [(2, 2), (4, 4), (6, 10)] {
                let page = bitmap(width: width, height: height, topDown: topDown) { colors[$1 * 2 / height * 2 + $0 * 2 / width] }
                XCTAssertEqual(shrunk(page, 2, 2), quarters, "\(width) x \(height)")
            }
            let thirds = bitmap(width: 3, height: 1, topDown: topDown) { column, _ in [UInt8(column * 90), 0, 0] }
            XCTAssertEqual(shrunk(thirds, 2, 1), [30, 0, 0, 255, 150, 0, 0, 255])
        }
        let page = bitmap(width: 3, height: 3) { _, _ in [1, 2, 3] }
        XCTAssertNil(shrunk(page, 4, 3))
        XCTAssertNil(shrunk(page, 3, 4))
        XCTAssertNil(shrunk(Array(page.dropLast()), 2, 2))
        XCTAssertNil(shrunk(Array(page.prefix(53)), 2, 2))
        XCTAssertNil(shrunk(Array(page.prefix(18)) + [1, 0, 0, 0x40] + page.dropFirst(22), 2, 2))
    }
    #endif

    func testALargePDFPageGetsItsRequestedSize() throws {
        let size = (width: 2600, height: 1700), service = service(), client = client(service)
        let page = try XCTUnwrap(answer { client.renderPDFNatural(data: makePDF(pages: [(size.width, size.height, "1 0 0")]), completion: $0) } as DocumentPDFPage?)
        XCTAssertEqual(page.imageSize, CGSize(width: size.width, height: size.height))
        let raster = try XCTUnwrap(page.raster)
        for color in try colors(raster, [(0, 0), (raster.width - 1, raster.height - 1)]) { assertColor(color, equals: [255, 0, 0, 255]) }
        XCTAssertNil(poison)
    }

    func testPDFRendersReceivedAndNaturalPagesThroughBothPrograms() throws {
        let twoPage = makePDF(pages: [(40, 20, "1 0 0"), (60, 30, "0 0 1")])
        let red: [UInt8] = [255, 0, 0, 255]
        let blue: [UInt8] = [0, 0, 255, 255]
        for helper in [IsolatedHelper.document, .documentFast] {
            let service = service(helper), client = client(service)
            let received = try XCTUnwrap(answer { client.renderReceivedPDFPreview(data: twoPage, completion: $0) } as DocumentPDFPage?, helper.name)
            XCTAssertEqual(received.pageCount, 2, helper.name)
            XCTAssertEqual(received.imageSize, CGSize(width: 40, height: 20), helper.name)
            let receivedRaster = try XCTUnwrap(received.raster, helper.name)
            let receivedCenter = try colors(receivedRaster, [(receivedRaster.width / 2, receivedRaster.height / 2)])[0]
            assertColor(receivedCenter, equals: red, "\(helper.name) receivedPDF")
            for includeText in [false, true] {
                let first = try XCTUnwrap(answer { client.renderPDFNatural(data: twoPage, page: 0, includeText: includeText, completion: $0) } as DocumentPDFPage?, "\(helper.name) page 0 text=\(includeText)")
                XCTAssertEqual(first.pageCount, 2)
                XCTAssertEqual(first.imageSize, CGSize(width: 40, height: 20))
                let firstRaster = try XCTUnwrap(first.raster)
                assertColor(try colors(firstRaster, [(firstRaster.width / 2, firstRaster.height / 2)])[0], equals: red, "\(helper.name) natural page 0 text=\(includeText)")
                let second = try XCTUnwrap(answer { client.renderPDFNatural(data: twoPage, page: 1, includeText: includeText, completion: $0) } as DocumentPDFPage?, "\(helper.name) page 1 text=\(includeText)")
                XCTAssertEqual(second.pageCount, 2)
                XCTAssertEqual(second.imageSize, CGSize(width: 60, height: 30))
                let secondRaster = try XCTUnwrap(second.raster)
                assertColor(try colors(secondRaster, [(secondRaster.width / 2, secondRaster.height / 2)])[0], equals: blue, "\(helper.name) natural page 1 text=\(includeText)")
            }
            XCTAssertEqual(running(helper).count, 1, helper.name)
        }
        XCTAssertNil(poison)
    }

    func testPDFRejectsInvalidInputsAndKeepsTheHelperRunning() throws {
        let valid = makePDF(pages: [(40, 20, "1 0 0"), (60, 30, "0 0 1")])
        let encrypted = makePDF(pages: [(40, 20, "1 0 0")], encrypted: true)
        let oversized = makePDF(pages: [(9000, 20, "1 0 0")])
        let truncated = Data("%PDF-1.4".utf8)
        let corrupt = Data("%PDF-1.4\nnot a valid pdf body\n%%EOF\n".utf8)
        let badPDFs = [truncated, corrupt, encrypted, oversized]
        for helper in [IsolatedHelper.document, .documentFast] {
            let service = service(helper), client = client(service)
            XCTAssertNotNil(answer { client.renderReceivedPDFPreview(data: valid, completion: $0) } as DocumentPDFPage?, helper.name)
            let before = running(helper)
            XCTAssertEqual(before.count, 1, helper.name)
            XCTAssertEqual(try outcome(service, DocumentRequest(.naturalPDF(page: 2, includeText: false), data: valid)), .failure(.rejected(.malformedInput)), helper.name)
            XCTAssertNil(answer { client.renderPDFNatural(data: valid, page: 2, includeText: false, completion: $0) } as DocumentPDFPage?, helper.name)
            for bad in badPDFs {
                XCTAssertEqual(try outcome(service, DocumentRequest(.receivedPDF, data: bad)), .failure(.rejected(.malformedInput)), helper.name)
                XCTAssertEqual(try outcome(service, DocumentRequest(.naturalPDF(page: 0, includeText: false), data: bad)), .failure(.rejected(.malformedInput)), helper.name)
            }
            for kind in [DocumentNativeKind.favicon, .boundedImage] {
                XCTAssertEqual(try outcome(service, iconRequest(valid, kind: kind, size: CGSize(width: 64, height: 64))), .failure(.rejected(.unsupportedInput)), "\(helper.name) \(kind)")
            }
            let recovered = try XCTUnwrap(answer { client.renderPDFNatural(data: valid, page: 1, includeText: false, completion: $0) } as DocumentPDFPage?, helper.name)
            XCTAssertEqual(recovered.pageCount, 2, helper.name)
            XCTAssertEqual(recovered.imageSize, CGSize(width: 60, height: 30), helper.name)
            XCTAssertEqual(running(helper), before, helper.name)
        }
    }

    #if os(Linux) || os(Windows)
    private static let wallpaper = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="80"><rect x="5" y="10" width="15" height="20" fill="red" opacity="0.5"/></svg>"#.utf8)
    private static let wallpaperSize = CGSize(width: 40, height: 80)

    private func wallpaper(_ client: DocumentClient, _ bytes: Data, size: CGSize = DocumentProcessTests.wallpaperSize, pattern: DocumentImagePreview? = nil, render: Bool = true, scale: CGFloat = 1) -> DocumentWallpaperResult? {
        answer { client.wallpaperSVG(data: bytes, size: size, pattern: pattern, render: render, scale: scale, completion: $0) }
    }

    func testWallpaperSVGAndGzipRenderThroughBothPrograms() throws {
        let gzip = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAACA0XNUQrCMBBF0a0MbwHJtBoQyXQv0sYkEG1JB1N3b/zR38uB6/dXpONRnrsgqW5Xa1trpp3MWqMdmdl2AWp50SQ4MyiFHJMKLozJ1zArHQIHegsG/snB/eXY8z2XIqhhAa3bbc7aORsHO/nvYfoAwo6mHYkAAAA="))
        for helper in [IsolatedHelper.document, .documentFast] {
            let client = client(service(helper))
            for scale: CGFloat in [1, 2] {
                let plain = try XCTUnwrap(wallpaper(client, Self.wallpaper, scale: scale))
                let image = try XCTUnwrap(plain.image)
                XCTAssertNil(plain.metadata)
                XCTAssertEqual([image.width, image.height], [Int(40 * scale), Int(80 * scale)])
                XCTAssertEqual(image.size, Self.wallpaperSize)
                XCTAssertTrue(image.isValid)
                XCTAssertEqual(pixel(image, 0, 0), [0, 0, 0, 0])
                XCTAssertEqual(pixel(image, Int(12 * scale), Int(20 * scale)), [0, 0, 0, 128])
                let compressed = try XCTUnwrap(wallpaper(client, gzip, scale: scale))
                XCTAssertNil(compressed.metadata)
                XCTAssertEqual(compressed.image?.data, image.data)
                XCTAssertEqual(compressed.image?.size, image.size)
            }
            let metadataOnly = try XCTUnwrap(wallpaper(client, Self.wallpaper, render: false))
            XCTAssertNil(metadataOnly.image)
            XCTAssertNil(metadataOnly.metadata)
            XCTAssertEqual(running(helper).count, 1)
        }
    }

    func testWallpaperPatternSlotsAreTintedAndMetadataMatchesTheirGeometry() throws {
        let slots = (0 ..< 9).map { ##"<rect x="\##($0 % 3 * 30 + 10)" y="\##($0 / 3 * 30 + 10)" width="20" height="20" fill="#ff00ff"/>"## }.joined()
        let svg = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100"><g id="GiftPatterns">\#(slots)</g></svg>"#.utf8)
        let gzip = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAACA52SywrCMBBFfyWM+2asgYA03XbrL4htHhCrJIOpf29KC7p1FsM8uPdyFtPllxPLPc7ZgCd6nqUspTTl1DySky0iyqoAUcJI3sAREYSfgvO0LX3nRBgNDMHS5Uo0pTnXY5puJJZVAuK9tT2h/QlYZxtiNHCwFtFakF+r4ls137oDKz6w4gMrPrDmA2s+8D9W6WrVX+o/BXgjOnMCAAA="))
        let client = client(service()), size = CGSize(width: 100, height: 100)
        let metadataReply = try XCTUnwrap(wallpaper(client, gzip, size: size, render: false))
        XCTAssertNil(metadataReply.image)
        let metadata = try XCTUnwrap(metadataReply.metadata)
        XCTAssertTrue(metadata.isValid)
        XCTAssertEqual(metadata.version, 1)
        XCTAssertEqual([metadata.imageSize.w, metadata.imageSize.h, metadata.scale, metadata.offset.x, metadata.offset.y], [100, 100, 1, 0, 0])
        XCTAssertEqual(metadata.slots.count, 9)
        for (index, slot) in metadata.slots.enumerated() {
            XCTAssertEqual(slot.i, index)
            XCTAssertEqual([slot.pixel.x, slot.pixel.y, slot.pixel.w, slot.pixel.h], [Double(index % 3 * 30 + 10), Double(70 - index / 3 * 30), 20, 20])
        }
        let crop = try XCTUnwrap(wallpaper(client, svg, size: CGSize(width: 80, height: 100), render: false)?.metadata)
        XCTAssertEqual(crop.neatSpot, metadata.neatSpot)
        XCTAssertEqual([crop.imageSize.w, crop.imageSize.h, crop.scale, crop.offset.x, crop.offset.y], [80, 100, 1, -10, 0])
        let first = try XCTUnwrap(crop.slots.first?.pixel)
        XCTAssertEqual([first.x, first.y, first.w, first.h], [0, 70, 20, 20])

        let empty = try XCTUnwrap(wallpaper(client, svg, size: size)?.image)
        XCTAssertTrue(empty.data.allSatisfy { $0 == 0 })
        let pixels = Data((0 ..< 64).flatMap { _ in [UInt8(255), 0, 0, 255] })
        let pattern = DocumentImagePreview(data: pixels, width: 8, height: 8, size: CGSize(width: 8, height: 8))
        let rendered = try XCTUnwrap(wallpaper(client, svg, size: size, pattern: pattern))
        XCTAssertNil(rendered.metadata)
        let image = try XCTUnwrap(rendered.image)
        XCTAssertEqual(image.size, size)
        for index in 0 ..< 9 {
            XCTAssertEqual(pixel(image, index % 3 * 30 + 20, index / 3 * 30 + 20), [0, 0, 0, index == metadata.neatSpot ? 0 : 255])
        }
        for i in 0 ..< 100 {
            XCTAssertEqual(pixel(image, i, 5), [0, 0, 0, 0])
            XCTAssertEqual(pixel(image, 35, i), [0, 0, 0, 0])
        }
        XCTAssertEqual(running().count, 1)
    }

    func testWallpaperRefusesMalformedWireAndUnsafeContentWithoutLosingTheHelper() throws {
        let service = service(), client = client(service)
        XCTAssertNotNil(wallpaper(client, Self.wallpaper)?.image)
        let process = running()
        XCTAssertEqual(process.count, 1)
        let validWire = try XCTUnwrap(DocumentWire.encode(DocumentWallpaperInput(data: Self.wallpaper, size: Self.wallpaperSize, pattern: nil, render: true)))
        for wire in [Data("%PDF-1.4".utf8), Data(validWire.dropLast()), validWire + Data([0])] {
            XCTAssertEqual(try outcome(service, DocumentRequest(.native(.wallpaper), data: wire)), .failure(.rejected(.malformedInput)))
        }
        let badSVG = [
            Data([0xff, 0xfe, 0, 0x80]),
            Data(#"<svg width="40" height="80"><g></svg>"#.utf8),
            Data(#"<?xml version="1.0" encoding="UTF-16"?><svg width="40" height="80"/>"#.utf8),
            Data(#"<!DOCTYPE svg [<!ENTITY file SYSTEM "file:///etc/passwd">]><svg width="40" height="80">&file;</svg>"#.utf8),
            Data([0x1f, 0x8b, 8, 0, 0]),
            try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg=="))
        ]
        for data in badSVG { XCTAssertNil(wallpaper(client, data)) }
        let prefix = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAACA+zKSQrCMAAAwK/U3NsE9SDS+BdBSQpu2GB8vj5k5jzz+inD9357rDnU1l7HGHvvU99Nz3eJ25RS/I8w9OXSag77FIZ6XUptORxSOM2bcTwD"))
        let middle = try XCTUnwrap(Data(base64Encoded: "8GtHznEYhKEACl7F+j1ikeiwL5MgTJtYLLcP98hM9fQ="))
        let suffix = try XCTUnwrap(Data(base64Encoded: "/lrXleWzvlq6csyR7hzjEOnc360++Zy67lttOaYh+rL032MrP8Dz+jV3AIAA"))
        let oversizedGzip = prefix + Data(count: 4078) + middle + Data(count: 4049) + suffix
        XCTAssertEqual(oversizedGzip.count, 8294)
        let gzipWire = try XCTUnwrap(DocumentWire.encode(DocumentWallpaperInput(data: oversizedGzip, size: Self.wallpaperSize, pattern: nil, render: true)))
        XCTAssertEqual(try outcome(service, DocumentRequest(.native(.wallpaper), data: gzipWire)), .failure(.rejected(.malformedInput)))
        XCTAssertNil(wallpaper(client, oversizedGzip))
        let limitWire = try XCTUnwrap(DocumentWire.encode(DocumentWallpaperInput(data: Self.wallpaper, size: CGSize(width: 4096, height: 4032), pattern: nil, render: true)))
        XCTAssertEqual(try outcome(service, DocumentRequest(.native(.wallpaper), data: limitWire)), .failure(.rejected(.resourceLimit)))
        XCTAssertNil(wallpaper(client, Self.wallpaper, size: CGSize(width: 4096, height: 4096)))
        XCTAssertNotNil(wallpaper(client, Self.wallpaper)?.image)
        XCTAssertNotNil(html(client, "<p>next</p>"))
        XCTAssertEqual(running(), process)
    }

    func testWallpaperClientRejectsInvalidInputsWithoutStartingAHelper() {
        let client = client(service())
        for size in [CGSize.zero, CGSize(width: CGFloat.nan, height: 80), CGSize(width: 4097, height: 80)] {
            XCTAssertNil(wallpaper(client, Self.wallpaper, size: size))
        }
        for scale: CGFloat in [CGFloat.nan, 0, 4] {
            XCTAssertNil(wallpaper(client, Self.wallpaper, scale: scale))
        }
        XCTAssertNil(wallpaper(client, Data(count: 8 * 1024 * 1024 + 1)))
        let pattern = DocumentImagePreview(data: Data(count: 3), width: 1, height: 1, size: CGSize(width: 1, height: 1))
        XCTAssertNil(wallpaper(client, Self.wallpaper, pattern: pattern))
        XCTAssertEqual(backend.launches, 0)
    }

    func testWallpaperHasNoInProcessFallbackWhenTheHelperIsUnavailable() {
        let service = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: scratch)).isolatedService(.documentFast)
        let client = client(service)
        XCTAssertNil(wallpaper(client, Self.wallpaper))
        XCTAssertNil(wallpaper(client, Self.wallpaper, render: false))
        XCTAssertNil(poison)
        XCTAssertEqual(running(), [])
    }
    #endif

    func testInputAboveTheLimitNeverReachesAHelper() throws {
        let service = service(), client = client(service)
        let text = Data(repeating: 0x61, count: DocumentTextPolicy.maximumInputBytes + 1)
        XCTAssertNil(answer { client.importSanitizedText(data: text, format: .html, completion: $0) } as DocumentAttributedText?)
        XCTAssertNil(answer { client.importInlineMarkdown(data: text, completion: $0) } as DocumentInlineMarkdown?)
        XCTAssertNil(answer { client.parseContact(data: Data(count: DocumentLimits.maximumContactBytes + 1), completion: $0) } as DocumentContact?)
        XCTAssertNil(DocumentRequest(.text(.sanitizedHTML, nil), data: text).message)
        XCTAssertEqual(running(), [])
        let comment = "<!--" + String(repeating: "a", count: DocumentTextPolicy.maximumInputBytes - 11) + "-->"
        XCTAssertEqual(html(client, comment + "text")?.text.trimmingCharacters(in: .whitespacesAndNewlines), "text")
        XCTAssertEqual(running().count, 1)
    }

    func testAKilledHelperFailsItsRequestAndTheNextOneStartsAgain() throws {
        let service = service(), client = client(service)
        XCTAssertNotNil(html(client, "<p>first</p>"))
        let first = try stop()
        let lost = expectation(description: "lost")
        _ = client.importSanitizedText(data: Data("<p>busy</p>".utf8), format: .html) { value in
            XCTAssertNil(value)
            lost.fulfill()
        }
        awaitTrue("sent") { backend.sent("<p>busy</p>") == 1 }
        XCTAssertTrue(HelperProcesses.end(first))
        wait(for: [lost], timeout: 30)
        XCTAssertNil(poison)
        XCTAssertNotNil(html(client, "<p>busy</p>"))
        let second = try XCTUnwrap(running().first)
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(HelperProcesses.end(second))
        awaitTrue("ended") { !running().contains(second) }
        try checkParsing(client)
        XCTAssertEqual(backend.launches, 3)
    }

    func testEveryCrashLosesOneRequestAndNothingIsSentAgain() throws {
        let service = service(), client = client(service), rounds = 6
        XCTAssertNotNil(html(client, "<p>first</p>"))
        for round in 1 ... rounds {
            let process = try stop(), lost = expectation(description: "lost"), served = expectation(description: "served")
            _ = client.importSanitizedText(data: Data("<p>fatal</p>".utf8), format: .html) { value in
                XCTAssertNil(value)
                lost.fulfill()
            }
            awaitTrue("sent") { backend.sent("<p>fatal</p>") == round }
            _ = client.importSanitizedText(data: Data("<p>other \(round)</p>".utf8), format: .html) { value in
                XCTAssertEqual(value?.text.contains("other \(round)"), true)
                served.fulfill()
            }
            XCTAssertTrue(HelperProcesses.end(process))
            wait(for: [lost, served], timeout: 30)
            XCTAssertEqual(backend.launches, round + 1)
        }
        XCTAssertEqual(backend.sent("<p>fatal</p>"), rounds)
        XCTAssertEqual((1 ... rounds).map { backend.sent("<p>other \($0)</p>") }, Array(repeating: 1, count: rounds))
    }

    func testACancelledRequestStaysSilentAndTheHelperGoesOn() throws {
        let service = service(), client = client(service)
        XCTAssertNotNil(html(client, "<p>first</p>"))
        let process = try stop()
        let running = client.importSanitizedText(data: Data("<p>running</p>".utf8), format: .html) { _ in XCTFail("answered a cancelled request") }
        awaitTrue("sent") { backend.sent("<p>running</p>") == 1 }
        let waiting = client.importSanitizedText(data: Data("<p>waiting</p>".utf8), format: .html) { _ in XCTFail("answered a cancelled request") }
        running.cancel()
        waiting.cancel()
        XCTAssertTrue(HelperProcesses.resume(process))
        XCTAssertNotNil(html(client, "<p>next</p>"))
        XCTAssertEqual(backend.sent("<p>waiting</p>"), 0)
        XCTAssertEqual(backend.launches, 1)
        XCTAssertNil(poison)
    }

    func testFormulasGoWithoutPicturesWhenTheFontIsMissing() throws {
        let name = IsolatedHelper.documentFast.name, folder = try IsolatedHelperFolder.make([name: name])
        defer { IsolatedHelperFolder.remove(folder) }
        let service = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: folder)).isolatedService(.documentFast)
        let page = try XCTUnwrap(page(client(service), Self.page))
        XCTAssertEqual(pictures(page), ["x^2": false, "\\frac{a}{b}": false, "\\text{цена}": false])
        XCTAssertEqual(running().count, 1)
    }

    func testPagesWithTooManyFormulaPicturesAreRefusedBeforeTheyAreDrawn() throws {
        let service = service(), client = client(service)
        let wide = Self.matrix(columns: 37, rows: String(repeating: "\\\\", count: 18)), huge = Self.matrix(columns: 100, rows: String(repeating: "\\\\1", count: 39))
        let accepted = try XCTUnwrap(page(client, String(repeating: wide, count: 3)))
        XCTAssertEqual(accepted.formulas.compactMap(\.image).count, 3)
        let first = running(), limit = DocumentPreparedMarkdown.maximumImageBytes
        XCTAssertGreaterThan(accepted.formulas.compactMap(\.image).reduce(0) { $0 + $1.data.count }, limit * 3 / 4)
        for source in [String(repeating: wide, count: 4), huge, String(repeating: wide, count: 200)] {
            XCTAssertEqual(try outcome(service, DocumentRequest(.text(.preparedMarkdown, nil), data: Data(source.utf8))), .failure(.rejected(.malformedInput)))
            XCTAssertNil(page(client, source))
        }
        XCTAssertEqual(page(client, Self.page).map(pictures)?["x^2"], true)
        XCTAssertEqual(running(), first)
        #if os(Linux)
        XCTAssertLessThan(try XCTUnwrap(HelperProcesses.status("\(XCTUnwrap(first.first))")["VmHWM"]?.split(separator: " ").first.flatMap { Int($0) }) * 1024, limit * 20)
        #endif
    }

    private static func matrix(columns: Int, rows: String) -> String {
        "$$\n\\begin{matrix}" + String(repeating: "M", count: columns) + rows + "\\end{matrix}\n$$\n\n"
    }

    #if os(Linux)
    func testTheProgramsRunLockedDownWithLimits() throws {
        let own = try XCTUnwrap(HelperProcesses.status("self")["Seccomp_filters"].flatMap { Int($0) })
        for helper in IsolatedHelper.documentHelpers {
            let service = service(helper)
            XCTAssertEqual(try outcome(service, DocumentRequest(.warmUp(.text))), .success(Data()))
            let process = try XCTUnwrap(running(helper).first), status = try HelperProcesses.status("\(process)")
            XCTAssertEqual(status["NoNewPrivs"], "1")
            XCTAssertEqual(status["Seccomp"], "2")
            XCTAssertGreaterThan(try XCTUnwrap(status["Seccomp_filters"].flatMap { Int($0) }), own)
            let limits = try String(contentsOfFile: "/proc/\(process)/limits", encoding: .utf8).split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
            XCTAssertTrue(limits.contains { $0.starts(with: ["Max", "address", "space", "1073741824", "1073741824"]) })
            XCTAssertTrue(limits.contains { $0.starts(with: ["Max", "file", "size", "0", "0"]) })
            XCTAssertTrue(limits.contains { $0.starts(with: ["Max", "open", "files", "32", "32"]) })
        }
    }
    #endif

    func testAProgramOutsideTheSandboxRefusesToRunAndAMissingOneIsUnavailable() throws {
        for helper in IsolatedHelper.documentHelpers {
            let program = Process()
            program.executableURL = URL(fileURLWithPath: try XCTUnwrap(helper.program(in: Self.programs)))
            program.standardInput = FileHandle.nullDevice
            try program.run()
            program.waitUntilExit()
            XCTAssertEqual(program.terminationStatus, 1, helper.name)
        }
        let service = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: scratch)).isolatedService(.documentFast)
        XCTAssertEqual(try outcome(service, DocumentRequest(.text(.sanitizedHTML, nil), data: Data("<p>text</p>".utf8))), .failure(.unavailable))
        XCTAssertNil(html(client(service), "<p>text</p>"))
    }
}
