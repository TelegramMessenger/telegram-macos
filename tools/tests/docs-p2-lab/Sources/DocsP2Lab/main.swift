import AppKit
import Darwin
import DocumentXPC
import IOSurface
import PDFKit

struct Failure: Error { let reason: String }

final class Heartbeat {
    let lock = NSLock()
    var previous = DispatchTime.now().uptimeNanoseconds
    var maximum = 0.0
    func tick() {
        lock.lock()
        let now = DispatchTime.now().uptimeNanoseconds
        maximum = max(maximum, Double(now - previous) / 1_000_000)
        previous = now
        lock.unlock()
    }
    var gap: Double {
        lock.lock()
        defer { lock.unlock() }
        return maximum
    }
}

final class ServiceConnection: NSXPCConnection {
    let boardLock = NSLock()
    private var board: IOSurface?
    func record(_ value: IOSurface) { boardLock.lock(); board = value; boardLock.unlock() }
    var busy: Bool {
        boardLock.lock()
        defer { boardLock.unlock() }
        return board.flatMap(DocumentLimits.boardAddress)?.pointee == DocumentLimits.boardSlotBusy
    }
    override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any {
        guard let service = super.remoteObjectProxyWithErrorHandler(handler) as? DocumentServiceXPC else { return NSObject() }
        return Proxy(service: service, owner: self)
    }
}

final class Proxy: NSObject, DocumentServiceXPC {
    let service: DocumentServiceXPC
    weak var owner: ServiceConnection?
    init(service: DocumentServiceXPC, owner: ServiceConnection) { self.service = service; self.owner = owner }
    func ping(reply: @escaping (Bool) -> Void) { service.ping(reply: reply) }
    func attachBoard(_ board: IOSurface) { owner?.record(board); service.attachBoard(board) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { service.importText(data, request: request, format: format, reply: reply) }
    func importLockdownMarkdown(_ data: Data, request: Int64, arriving: Bool, imageWithAlt: String, image: String, reply: @escaping (Data?) -> Void) {
        guard let method = service.importLockdownMarkdown else { reply(nil); return }
        method(data, request, arriving, imageWithAlt, image, reply)
    }
    func prewarm(_ recognition: Bool, reply: @escaping (Bool) -> Void) {
        guard let method = service.prewarm else { reply(false); return }
        method(recognition, reply)
    }
    func cancel(_ request: Int64) { service.cancel(request) }
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { service.renderPDF(data, request: request, page: page, width: width, height: height, surface: surface, includeText: includeText, reply: reply) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { service.renderPDFNatural(data, request: request, page: page, includeText: includeText, reply: reply) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { service.recognize(surface, request: request, mode: mode, reportProgress: reportProgress, reply: reply) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { service.parseNative(data, request: request, kind: kind, surface: surface, reply: reply) }
}

final class Store {
    let lock = NSLock()
    private var connection: ServiceConnection?
    private var sentCount = 0
    func make() -> NSXPCConnection? {
        let value = ServiceConnection(serviceName: "org.telegram.docs-p2-lab.DocumentFastService")
        lock.lock(); connection = value; lock.unlock()
        return value
    }
    var current: ServiceConnection? { lock.lock(); defer { lock.unlock() }; return connection }
    func sent() { lock.lock(); sentCount += 1; lock.unlock() }
    var sends: Int { lock.lock(); defer { lock.unlock() }; return sentCount }
}

func receive<T>(_ start: (@escaping (T?) -> Void) -> Void) throws -> T? {
    precondition(!Thread.isMainThread)
    let semaphore = DispatchSemaphore(value: 0)
    var value: T?
    start { value = $0; semaphore.signal() }
    guard semaphore.wait(timeout: .now() + 30) == .success else { throw Failure(reason: "Service timeout") }
    return value
}

func measure<T>(_ action: () throws -> T) rethrows -> (Double, T) {
    let start = DispatchTime.now().uptimeNanoseconds
    let value = try action()
    return (max(0.000001, Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000), value)
}

func signature(_ text: NSAttributedString?) -> [String]? {
    guard let text else { return nil }
    var result = [text.string]
    text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
        let traits = (attributes[.font] as? NSFont)?.fontDescriptor.symbolicTraits.rawValue ?? 0
        let link = (attributes[.link] as? URL)?.absoluteString ?? attributes[.link] as? String ?? ""
        let inline: UInt
        if #available(macOS 12.0, *) {
            inline = (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? InlinePresentationIntent)?.rawValue ?? (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? NSNumber)?.uintValue ?? 0
        } else {
            inline = (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? NSNumber)?.uintValue ?? 0
        }
        result.append("\(range.location):\(range.length):\(traits):\(link):\(inline)")
    }
    return result
}

func pixels(_ image: CGImage?) -> Data? {
    guard let image, let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data else { return nil }
    context.setBlendMode(.copy)
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return Data(bytes: data, count: image.width * image.height * 4)
}

func benchmark<T>(_ name: String, baseline: () throws -> T, isolated: () throws -> T, equivalent: (T, T) -> Bool, describe: (T) -> [String: Any] = { _ in [:] }) rethrows -> [String: Any] {
    var a: [Double] = [], b: [Double] = []
    var matches = true
    var baselineOutput: [String: Any] = [:]
    var isolatedOutput: [String: Any] = [:]
    for index in 0..<31 {
        try autoreleasepool {
            let first: (Double, T)
            let second: (Double, T)
            if index % 2 == 0 { first = try measure(baseline); second = try measure(isolated) }
            else { second = try measure(isolated); first = try measure(baseline) }
            a.append(first.0); b.append(second.0)
            if index == 0 { baselineOutput = describe(first.1); isolatedOutput = describe(second.1) }
            matches = equivalent(first.1, second.1) && matches
        }
    }
    return ["name": name, "baseline_ms": a, "isolated_ms": b, "equivalent": matches, "baseline_output": baselineOutput, "isolated_output": isolatedOutput]
}

func recovery(output: URL, healthy: Data) throws -> (Bool, Bool) {
    let journal = output.appendingPathComponent("recovery-\(UUID().uuidString).json")
    let store = Store()
    let client = DocumentClient(poisonFile: journal, trace: { stage, _ in if stage == .requestSent { store.sent() } }, makeConnection: store.make)
    let ready: DocumentAttributedText? = try receive { client.importSanitizedText(data: healthy, format: .rtf, completion: $0) }
    guard ready != nil, let connection = store.current else { return (false, false) }
    let pid = connection.processIdentifier
    let payload = Data(("{\\rtf1\\ansi " + String(repeating: "{\\b x}{\\i y}", count: 100_000) + "}").utf8)
    let killed = DispatchSemaphore(value: 0)
    let crashResult = DispatchSemaphore(value: 0)
    var didKill = false
    var placeholder = false
    client.importSanitizedText(data: payload, format: .rtf) { placeholder = $0 == nil; crashResult.signal() }
    DispatchQueue.global(qos: .userInitiated).async {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if connection.busy {
                didKill = kill(pid, SIGABRT) == 0
                break
            }
            Thread.sleep(forTimeInterval: 0.0005)
        }
        killed.signal()
    }
    guard killed.wait(timeout: .now() + 4) == .success, crashResult.wait(timeout: .now() + 30) == .success, didKill, placeholder else { return (false, false) }
    let replayStore = Store()
    let restarted = DocumentClient(poisonFile: journal, trace: { stage, _ in if stage == .requestSent { replayStore.sent() } }, makeConnection: replayStore.make)
    let replay: DocumentAttributedText? = try receive { restarted.importSanitizedText(data: payload, format: .rtfd, completion: $0) }
    let terminal = replay == nil && replayStore.sends == 0
    let recovered: DocumentAttributedText? = try receive { restarted.importSanitizedText(data: healthy, format: .rtf, completion: $0) }
    return (recovered?.text == ready?.text && replayStore.current?.processIdentifier != pid, terminal)
}

func isolatedFavicon(_ data: Data, size: CGSize, scale: CGFloat, client: DocumentClient) throws -> CGImage? {
    let importer = DocumentImageImport(faviconSize: size, scale: scale, allowSVG: true, client: client)
    let image: NSImage? = try receive { importer.load(.data(data), completion: $0) }
    return image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

@available(macOS 12.0, *)
func run(output: URL, heartbeat: Heartbeat, displayScale: CGFloat) throws {
    let store = Store()
    let client = DocumentClient(poisonFile: output.appendingPathComponent("measure-\(UUID().uuidString).json"), makeConnection: store.make)
    client.prewarmsRecognition = false
    let prewarmed: Bool? = try receive { done in client.prewarm { done($0) } }
    guard prewarmed == true else { throw Failure(reason: "Prewarm failed") }
    var cases: [[String: Any]] = []
    var healthy = Data()
    for (name, count, format) in [("rtf-small", 1, DocumentTextFormat.rtf), ("rtf-document", 1000, .rtf), ("rtfd-document", 1000, .rtfd)] {
        let source = NSAttributedString(string: String(repeating: "Received document bold text.\n", count: count), attributes: [.font: NSFont.boldSystemFont(ofSize: 14), .link: "https://example.org"])
        let data = try source.data(from: NSRange(location: 0, length: source.length), documentAttributes: [.documentType: format == .rtf ? NSAttributedString.DocumentType.rtf : .rtfd])
        if format == .rtf { healthy = data }
        cases.append(try benchmark(name, baseline: { originalRich(data) }, isolated: {
            let value: DocumentAttributedText? = try receive { client.importSanitizedText(data: data, format: format, completion: $0) }
            return value?.makeAttributedString()
        }, equivalent: { signature($0) != nil && signature($0) == signature($1) }))
    }
    let markdown = Data(String(repeating: "# Heading\n\n**bold** *italic* [link](https://example.org)\n\n> quote\n\n", count: 100).utf8)
    cases.append(try benchmark("markdown-document", baseline: { originalMarkdown(markdown) }, isolated: {
        let value: DocumentMarkdownText? = try receive { client.importMarkdown(data: markdown, sanitized: true, completion: $0) }
        return value?.makeAttributedString(baseURL: nil)
    }, equivalent: { signature($0) != nil && signature($0) == signature($1) }))
    cases.append(try benchmark("markdown-prepared", baseline: { originalPreparedMarkdown(markdown) }, isolated: {
        let value: DocumentPreparedMarkdown? = try receive { client.importPreparedMarkdown(data: markdown, completion: $0) }
        return value?.markdown.makeAttributedString(baseURL: nil)
    }, equivalent: { signature($0) != nil && signature($0) == signature($1) }))
    let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"64\" height=\"64\"><rect width=\"64\" height=\"64\" fill=\"red\"/><circle cx=\"32\" cy=\"32\" r=\"20\" fill=\"blue\"/></svg>".utf8)
    let size = CGSize(width: 64, height: 64)
    cases.append(try benchmark("svg-favicon", baseline: { originalSVG(svg, size: size, scale: displayScale) }, isolated: {
        return try isolatedFavicon(svg, size: size, scale: displayScale, client: client)
    }, equivalent: { pixels($0) != nil && pixels($0) == pixels($1) }, describe: { ["width": $0?.width ?? 0, "height": $0?.height ?? 0, "first_pixels": pixels($0).map { Array($0.prefix(64)) } ?? []] }))
    let recovered = try recovery(output: output, healthy: healthy)
    let formula: DocumentPreparedMarkdown? = try receive { client.importPreparedMarkdown(data: Data("A \\(x^2\\) formula".utf8), completion: $0) }
    let smallFormula = formula?.formulas.first?.raster?.presentation(fontSize: 16, color: .black)
    let largeFormula = formula?.formulas.first?.raster?.presentation(fontSize: 24, color: .white)
    let formulaPresentation: Bool
    if let smallFormula, let largeFormula {
        formulaPresentation = abs(largeFormula.size.width / smallFormula.size.width - 1.5) < 0.0001
            && abs(largeFormula.ascent / smallFormula.ascent - 1.5) < 0.0001
            && pixels(smallFormula.image) != pixels(largeFormula.image)
    } else { formulaPresentation = false }
    let linked: DocumentInlineMarkdown? = try receive { client.importInlineMarkdown(data: Data("[Test](tg://chat?id=42)".utf8), completion: $0) }
    let textURL = output.appendingPathComponent("complete-preview.rtf")
    let text = NSAttributedString(string: String(repeating: "Complete preview line.\n", count: 1000) + "DOCUMENT TAIL", attributes: [.font: NSFont.systemFont(ofSize: 14)])
    try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]).write(to: textURL)
    let preview: (data: Data, ext: String)? = try receive { DocumentFilePreview.prepareDocument(at: textURL, client: client, completion: $0) }
    let pdf = preview.flatMap { PDFDocument(data: $0.data) }
    let svgURL = output.appendingPathComponent("wide-colour.svg")
    let wideSVG = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"800\" height=\"100\"><rect width=\"400\" height=\"100\" fill=\"red\"/><rect x=\"400\" width=\"400\" height=\"100\" fill=\"blue\"/></svg>".utf8)
    try wideSVG.write(to: svgURL)
    let svgPreview: CGImage? = try receive { DocumentFilePreview.prepare(at: svgURL, client: client, completion: $0) }
    let nativeSVG = NSImage(data: wideSVG)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    let wideFavicon = try isolatedFavicon(wideSVG, size: size, scale: displayScale, client: client)
    let originalWideFavicon = originalSVG(wideSVG, size: size, scale: displayScale)
    let widePixels = pixels(wideFavicon)
    let hasColour = widePixels.map { bytes in
        stride(from: 0, to: bytes.count - 3, by: 4).contains { bytes[$0] > 200 && bytes[$0 + 1] < 30 && bytes[$0 + 2] < 30 }
        && stride(from: 0, to: bytes.count - 3, by: 4).contains { bytes[$0] < 30 && bytes[$0 + 1] < 30 && bytes[$0 + 2] > 200 }
    } ?? false
    let locked: DocumentInlineMarkdown? = try receive { client.importInlineMarkdown(data: Data("[Example](https://example.org)".utf8), lockdown: .init(imageWithAlt: "{alt} ({host})", image: "({host})"), completion: $0) }
    let storm = Data(String(repeating: "[", count: 10_000).utf8)
    let lockedStorm: DocumentInlineMarkdown? = try receive { client.importInlineMarkdown(data: storm, lockdown: .init(imageWithAlt: "{alt} ({host})", image: "({host})"), completion: $0) }
    let result: [String: Any] = ["cases": cases, "recovery": recovered.0, "terminal_replay": recovered.1, "main_max_gap_ms": heartbeat.gap,
        "svg_favicon": hasColour && widePixels == pixels(originalWideFavicon) && wideFavicon?.width == originalWideFavicon?.width && wideFavicon?.height == originalWideFavicon?.height,
        "lockdown_markdown": locked?.text == "Example (example.org)" && locked?.entities.isEmpty == true && locked?.wantsPage == false && lockedStorm?.text == String(data: storm, encoding: .utf8),
        "formula_presentation": formulaPresentation,
        "formula_pixels": formula?.formulas.first?.image?.isValid == true,
        "assistant_links": linked?.entities.first?.type == .TextUrl(url: "tg://openmessage?user_id=42"),
        "svg_document": pixels(nativeSVG) != nil && pixels(nativeSVG) == pixels(svgPreview),
        "paginated_preview": (pdf?.pageCount ?? 0) > 1 && pdf?.string?.contains("DOCUMENT TAIL") == true]
    let json = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
    try json.write(to: output.appendingPathComponent("metrics.json"))
}

_ = NSApplication.shared
let displayScale = NSScreen.main?.backingScaleFactor ?? 1
let heartbeat = Heartbeat()
let timer = Timer(timeInterval: 0.005, repeats: true) { _ in heartbeat.tick() }
RunLoop.main.add(timer, forMode: .common)
DispatchQueue.global(qos: .userInitiated).async {
    do {
        guard CommandLine.arguments.count == 2, #available(macOS 12.0, *) else { throw Failure(reason: "Lab requires an output directory and macOS 12 for native Markdown") }
        try run(output: URL(fileURLWithPath: CommandLine.arguments[1]), heartbeat: heartbeat, displayScale: displayScale)
        exit(0)
    } catch {
        fputs("DocsP2Lab failed: \(error)\n", stderr)
        exit(1)
    }
}
RunLoop.main.run()
