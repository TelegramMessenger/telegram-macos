import Cocoa
import CoreImage
import CoreText
import Darwin
import DocumentXPC
import PDFKit
import Contacts
import ImageIO
import SwiftSignalKit
import TGPassportMRZ

struct LabError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

final class ConnectionStore {
    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private let serviceName: String

    init(serviceName: String = "org.telegram.docs-lab.DocumentService") {
        self.serviceName = serviceName
    }

    func make() -> NSXPCConnection? {
        let value = NSXPCConnection(serviceName: serviceName)
        lock.lock()
        connection = value
        lock.unlock()
        return value
    }

    var pid: pid_t {
        lock.lock()
        defer { lock.unlock() }
        return connection?.processIdentifier ?? 0
    }
}

func receive<T>(_ operation: String, _ start: (@escaping (T?) -> Void) -> Void) throws -> T? {
    precondition(!Thread.isMainThread)
    let semaphore = DispatchSemaphore(value: 0)
    var result: T?
    start { value in
        result = value
        semaphore.signal()
    }
    guard semaphore.wait(timeout: .now() + 130) == .success else { throw LabError(operation + " timed out") }
    return result
}

func measure<T>(_ action: () throws -> T) rethrows -> (UInt64, T) {
    let start = DispatchTime.now().uptimeNanoseconds
    let result = try action()
    return (max(1, DispatchTime.now().uptimeNanoseconds - start), result)
}

func signature(_ text: NSAttributedString?) -> String? {
    guard let text else { return nil }
    var parts = [text.string]
    for index in 0 ..< text.length {
        let attributes = text.attributes(at: index, effectiveRange: nil)
        let font = attributes[.font] as? NSFont
        let traits = font?.fontDescriptor.symbolicTraits ?? []
        let link = (attributes[.link] as? URL)?.absoluteString ?? (attributes[.link] as? String) ?? ""
        let attachment = attributes[.attachment] as? NSTextAttachment
        let attachmentData = attachment?.fileWrapper?.regularFileContents
        let attachmentName = attachment?.fileWrapper?.filename ?? attachment?.fileWrapper?.preferredFilename ?? ""
        parts.append("\(traits.contains(.bold)):\(traits.contains(.italic)):\(traits.contains(.monoSpace)):\(link):\(attachment != nil):\(attachmentName):\(attachmentData?.base64EncodedString() ?? "")")
    }
    return parts.joined(separator: "\n")
}

@available(macOS 12.0, *)
func markdownSignature(_ text: NSAttributedString?) -> [String]? {
    guard let text else { return nil }
    var parts = [text.string]
    text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
        let intent = attributes[NSAttributedString.Key("NSPresentationIntent")] as? PresentationIntent
        let inline = (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? InlinePresentationIntent)?.rawValue ?? (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? NSNumber)?.uintValue ?? 0
        let link = (attributes[.link] as? URL)?.absoluteString ?? ""
        let image = (attributes[NSAttributedString.Key("NSImageURL")] as? URL)?.absoluteString ?? ""
        let alternate = attributes[NSAttributedString.Key("NSAlternateDescription")] as? String ?? ""
        parts.append("\(range):\(intent?.debugDescription ?? ""):\(inline):\(link):\(image):\(alternate)")
    }
    return parts
}

func attachmentImage(_ text: NSAttributedString?, bitmapOnly: Bool) -> CGImage? {
    guard let text else { return nil }
    var data: Data?
    var preview: DocumentImagePreview?
    text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
        data = (value as? NSTextAttachment)?.fileWrapper?.regularFileContents ?? data
        if bitmapOnly, let attachment = value as? NSTextAttachment { preview = DocumentImagePreview.attachment(attachment) ?? preview }
    }
    guard let data else { return nil }
    if bitmapOnly { return preview?.makeImage() ?? NSBitmapImageRep(data: data)?.cgImage }
    return NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

struct PDFPixels: Equatable {
    let width: Int
    let height: Int
    let data: Data
}

func pixels(_ image: CGImage) -> PDFPixels? {
    let width = image.width
    let height = image.height
    var data = Data(count: width * height * 4)
    let success = data.withUnsafeMutableBytes { bytes -> Bool in
        guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    return success ? PDFPixels(width: width, height: height, data: data) : nil
}

private var diagnosedPixels = Set<String>()

func matchingPixels(_ expected: CGImage?, _ actual: CGImage?, name: String) -> Bool {
    guard let expected, let actual else {
        if diagnosedPixels.insert(name).inserted { print("\(name) pixel parity: missing image") }
        return false
    }
    let baseline = pixels(expected)
    let isolated = pixels(actual)
    guard baseline == isolated else {
        if diagnosedPixels.insert(name).inserted {
            print("\(name) pixel parity: dimensions expected=\(expected.width)x\(expected.height), actual=\(actual.width)x\(actual.height)")
            print("\(name) pixel parity: bitmapInfo expected=\(expected.bitmapInfo), actual=\(actual.bitmapInfo); colorSpace expected=\(String(describing: expected.colorSpace)), actual=\(String(describing: actual.colorSpace))")
            if let baseline, let isolated, baseline.data.count == isolated.data.count {
                var changed = 0
                var maximum = 0
                var first = -1
                for (index, pair) in zip(baseline.data, isolated.data).enumerated() where pair.0 != pair.1 {
                    changed += 1
                    maximum = max(maximum, abs(Int(pair.0) - Int(pair.1)))
                    if first < 0 { first = index }
                }
                print("\(name) pixel parity: channels changed=\(changed), maximumDelta=\(maximum), firstByte=\(first)")
            }
        }
        return false
    }
    return baseline != nil
}

func image(_ value: NSImage?) -> CGImage? {
    guard let value else { return nil }
    var rect = CGRect(origin: .zero, size: value.size)
    return value.cgImage(forProposedRect: &rect, context: nil, hints: nil)
}

func recognitionMatches(_ lhs: [(String, CGRect, [CGPoint], Bool)], _ rhs: [DocumentRecognition]?) -> Bool {
    var failures: [String] = []
    defer { if !failures.isEmpty { print("Vision parity: " + failures.joined(separator: "; ")) } }
    guard let rhs else { failures.append("missing isolated observations"); return false }
    if lhs.count != rhs.count { failures.append("count: expected=\(lhs.count), actual=\(rhs.count)") }
    for (index, pair) in zip(lhs, rhs).enumerated() {
        let (original, isolated) = pair
        if original.0 != isolated.text { failures.append("[\(index)].text: expected=\(String(reflecting: original.0)), actual=\(String(reflecting: isolated.text))") }
        if original.3 != (isolated.kind == .qr) { failures.append("[\(index)].kind: expectedQR=\(original.3), actual=\(isolated.kind)") }
        let a = original.1
        let b = isolated.boundingBox
        if !(abs(a.minX - b.minX) < 0.001 && abs(a.minY - b.minY) < 0.001 && abs(a.width - b.width) < 0.001 && abs(a.height - b.height) < 0.001) {
            failures.append("[\(index)].boundingBox: expected=\(a), actual=\(b)")
        }
        for (name, points) in zip(["topLeft", "topRight", "bottomLeft", "bottomRight"], zip(original.2, [isolated.topLeft, isolated.topRight, isolated.bottomLeft, isolated.bottomRight])) {
            if !(abs(points.0.x - points.1.x) < 0.001 && abs(points.0.y - points.1.y) < 0.001) {
                failures.append("[\(index)].\(name): expected=\(points.0), actual=\(points.1)")
            }
        }
    }
    return failures.isEmpty
}

func contactMatches(_ original: CNContact?, _ isolated: DocumentContact?) -> Bool {
    guard let original, let isolated, original.organizationName == isolated.organizationName, original.jobTitle == isolated.jobTitle, original.birthday?.year == isolated.birthday?.year, original.birthday?.month == isolated.birthday?.month, original.birthday?.day == isolated.birthday?.day else { return false }
    var fields: [(DocumentContact.Field.Kind, String?, String)] = []
    fields += original.phoneNumbers.map { (.phone, $0.label, originalFormatPhoneNumber($0.value.stringValue)) }
    fields += original.emailAddresses.map { (.email, $0.label, $0.value as String) }
    fields += original.urlAddresses.map { (.url, $0.label, $0.value as String) }
    fields += original.postalAddresses.map { (.postal, $0.label, $0.value.street + "\n" + $0.value.city + "\n" + $0.value.country) }
    fields += original.socialProfiles.map { (.social, $0.value.service, $0.value.urlString) }
    fields += original.instantMessageAddresses.map { (.instantMessage, $0.value.service, $0.value.username) }
    guard fields.count == isolated.fields.count else { return false }
    return zip(fields, isolated.fields).allSatisfy { $0.0.0 == $0.1.kind && $0.0.1 == $0.1.label && $0.0.2 == $0.1.value && !$0.1.identifier.isEmpty }
}

func passportMatches(_ original: TGPassportMRZ?, _ isolated: DocumentPassport?) -> Bool {
    var failures: [String] = []
    defer {
        if !failures.isEmpty { print("passport-image parity: " + failures.joined(separator: "; ")) }
    }
    guard let original else { failures.append("baseline missing OCR/MRZ result"); return false }
    guard let isolated else { failures.append("isolated missing OCR/MRZ result"); return false }
    if !isolated.isValid { failures.append("isolated invalid bounded fields") }
    func check<T: Equatable>(_ field: String, _ expected: T, _ actual: T) {
        if expected != actual { failures.append("\(field): expected=\(String(reflecting: expected)), actual=\(String(reflecting: actual))") }
    }
    for (field, expected, baseline, reply) in [
        ("documentType", "P", original.documentType, isolated.documentType),
        ("issuingCountry", "UTO", original.issuingCountry, isolated.issuingCountry),
        ("nationality", "UTO", original.nationality, isolated.nationality),
        ("firstName", "ANNA MARIA", original.firstName, isolated.firstName),
        ("lastName", "ERIKSSON", original.lastName, isolated.lastName),
        ("documentNumber", "999999999", original.documentNumber, isolated.documentNumber),
        ("gender", "F", original.gender, isolated.gender)
    ] {
        check("baseline." + field, Optional(expected), baseline)
        check("isolated." + field, baseline, Optional(reply))
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    for (field, baseline, reply, expected) in [
        ("birthDate", original.birthDate, isolated.birthDate, DateComponents(year: 1990, month: 2, day: 2)),
        ("expiryDate", original.expiryDate, isolated.expiryDate, DateComponents(year: 2029, month: 2, day: 2))
    ] {
        guard let baseline else { failures.append("baseline." + field + " missing"); continue }
        check("baseline." + field + " in " + calendar.timeZone.identifier, expected, calendar.dateComponents([.year, .month, .day], from: baseline))
        check("isolated." + field + ".unixSeconds", baseline.timeIntervalSince1970, reply.timeIntervalSince1970)
    }
    return failures.isEmpty
}

func passportFixture(output: URL) throws -> (CGImage, Data) {
    let path = output.appendingPathComponent("fixtures/passport-specimen.png")
    guard let source = CGImageSourceCreateWithURL(path as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary), image.width == 1400, image.height == 900 else { throw LabError("Passport image fixture") }
    let model = try Data(contentsOf: output.appendingPathComponent("fixtures/ocr_nn.bin"))
    guard !model.isEmpty else { throw LabError("Passport OCR model") }
    return (image, model)
}

func makePDF(size: CGSize) throws -> Data {
    let pdf = NSMutableData()
    guard let consumer = CGDataConsumer(data: pdf as CFMutableData) else { throw LabError("PDF consumer") }
    var page = CGRect(origin: .zero, size: size)
    guard let context = CGContext(consumer: consumer, mediaBox: &page, nil) else { throw LabError("PDF context") }
    context.beginPDFPage(nil)
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(page)
    for index in 0 ..< 16 {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Document isolation \(index): Telegram 2026", attributes: [.font: NSFont.systemFont(ofSize: 16)]))
        context.textPosition = CGPoint(x: 20, y: 375 - index * 22)
        CTLineDraw(line, context)
    }
    context.endPDFPage()
    context.closePDF()
    return pdf as Data
}

struct SliceFixtures {
    let pdf: Data
    let visionImage: CGImage
    let qrImage: CGImage
}

func makeSliceFixtures() throws -> SliceFixtures {
    let pdf = try makePDF(size: CGSize(width: 600, height: 400))
    guard let filter = CIFilter(name: "CIQRCodeGenerator") else { throw LabError("QR generator") }
    filter.setValue(Data("https://telegram.org/docs-lab".utf8), forKey: "inputMessage")
    filter.setValue("M", forKey: "inputCorrectionLevel")
    guard let qr = filter.outputImage, let qrImage = CIContext().createCGImage(qr, from: qr.extent),
          let bitmap = CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 4800, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw LabError("Vision fixture") }
    bitmap.setFillColor(CGColor(gray: 1, alpha: 1))
    bitmap.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
    bitmap.interpolationQuality = .none
    bitmap.draw(qrImage, in: CGRect(x: 800, y: 50, width: 300, height: 300))
    for index in 0 ..< 8 {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Telegram document recognition \(index)", attributes: [.font: NSFont.systemFont(ofSize: 30)]))
        bitmap.textPosition = CGPoint(x: 40, y: 740 - index * 65)
        CTLineDraw(line, bitmap)
    }
    guard let visionImage = bitmap.makeImage() else { throw LabError("Vision pixels") }
    return SliceFixtures(pdf: pdf, visionImage: visionImage, qrImage: qrImage)
}

func makeDeferredFixtures(_ slice: SliceFixtures) throws -> (Data, Data, Data, Data, CGImage) {
    let rich = NSMutableAttributedString(string: "A bold message with emoji 🦆 and Telegram\n", attributes: [.font: NSFont.systemFont(ofSize: 13)])
    rich.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 13), range: NSRange(location: 2, length: 4))
    rich.addAttribute(.link, value: "https://telegram.org/", range: (rich.string as NSString).range(of: "Telegram"))
    let rtf = try rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])

    guard let png = NSBitmapImageRep(cgImage: slice.qrImage).representation(using: .png, properties: [:]) else { throw LabError("Informational QR attachment") }
    let attachment = NSTextAttachment()
    attachment.fileWrapper = FileWrapper(regularFileWithContents: png)
    attachment.fileWrapper?.preferredFilename = "qr.png"
    rich.append(NSAttributedString(attachment: attachment))
    let rtfd = try rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
    let html = Data("<html><body><p>A <b>bold</b> message with emoji 🦆 and <a href=\"https://telegram.org/\">Telegram</a></p></body></html>".utf8)
    return (slice.pdf, rtf, rtfd, html, slice.visionImage)
}

func benchmark<T, U>(name: String, prepare: () throws -> Void = {}, prewarm: (() throws -> Void)? = nil, baseline: () throws -> T, isolated: () throws -> U, equivalent: (T, U) -> Bool) throws -> [String: Any] {
    do {
        var baselineTimes: [UInt64] = []
        var isolatedTimes: [UInt64] = []
        var parity = true
        let prewarmTime = try prewarm.map { action in try measure(action).0 }
        try prepare()
        let coldBaseline = try measure(baseline)
        let coldIsolated = try measure(isolated)
        parity = equivalent(coldBaseline.1, coldIsolated.1)
        for index in 0 ..< 33 {
            try prepare()
            let first: (UInt64, T)
            let second: (UInt64, U)
            if index % 2 == 0 {
                first = try autoreleasepool { try measure(baseline) }
                second = try autoreleasepool { try measure(isolated) }
            } else {
                second = try autoreleasepool { try measure(isolated) }
                first = try autoreleasepool { try measure(baseline) }
            }
            parity = equivalent(first.1, second.1) && parity
            if index >= 3 {
                baselineTimes.append(first.0)
                isolatedTimes.append(second.0)
            }
        }
        print("\(name): \(baselineTimes.count) paired samples, parity=\(parity)")
        var report: [String: Any] = ["name": name, "baseline_ns": baselineTimes, "isolated_ns": isolatedTimes, "parity": parity]
        if let prewarmTime {
            report["prewarm_verified"] = true
            report["prewarm_ns"] = prewarmTime
            report["first_after_prewarm_baseline_ns"] = coldBaseline.0
            report["first_after_prewarm_isolated_ns"] = coldIsolated.0
        } else {
            report["cold_baseline_ns"] = coldBaseline.0
            report["cold_isolated_ns"] = coldIsolated.0
        }
        return report
    } catch {
        guard !["received-pdf-preview", "received-pdf-portrait-preview", "secret-chat-scaled-pdf-photo", "vision-text-qr", "vision-text-qr-6k"].contains(name) else { throw error }
        print("\(name): informational failure: \(error)")
        return ["name": name, "parity": false, "error": String(describing: error)]
    }
}

@discardableResult
func runInformational(_ action: () throws -> Void) -> String? {
    do {
        try action()
        return nil
    } catch {
        print("Informational workload setup failed: \(error)")
        return String(describing: error)
    }
}

func verifySandbox(serviceName: String) throws -> Bool {
    let connection = NSXPCConnection(serviceName: serviceName)
    connection.remoteObjectInterface = DocumentLimits.interface()
    connection.resume()
    defer { connection.invalidate() }
    let value: Bool? = try receive("sandbox ping") { completion in
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in completion(false) }) as? DocumentServiceXPC else { completion(false); return }
        proxy.ping { completion($0) }
    }
    return value == true
}

func visionFixture(_ source: CGImage, width: Int, height: Int, recovery: Bool = false) throws -> CGImage {
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw LabError("Vision fixture bitmap") }
    context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
    if recovery {
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    }
    guard let image = context.makeImage() else { throw LabError("Vision fixture pixels") }
    return image
}

func verifyRecovery(output: URL, image: CGImage, pdf: Data) throws -> Bool {
    let store = ConnectionStore()
    let client = DocumentClient(poisonFile: output.appendingPathComponent("recovery-poison.json"), makeConnection: store.make)
    let warmth = client.keepWarm()
    defer { warmth.cancel() }
    let prewarmed: Bool? = try receive("recovery prewarm") { completion in
        client.prewarm(completion: { completion($0) })
    }
    guard prewarmed == true else { return false }
    let ready: DocumentPDFPage? = try receive("recovery initial connection") { completion in
        client.renderReceivedPDFPreview(data: pdf, completion: completion)
    }
    guard ready != nil else { return false }
    let recoveryImage = try visionFixture(image, width: image.width, height: image.height, recovery: true)
    let pid = store.pid
    guard pid > 0 else { return false }
    let semaphore = DispatchSemaphore(value: 0)
    let lock = NSLock()
    var killed = false
    var returnedPlaceholder = false
    client.recognize(image: recoveryImage, mode: .textAndQR, progress: { fraction in
        guard fraction > 0, fraction < 1 else { return }
        lock.lock()
        if !killed { killed = kill(pid, SIGKILL) == 0 }
        lock.unlock()
    }) { result in
        lock.lock()
        returnedPlaceholder = result == nil
        lock.unlock()
        semaphore.signal()
    }
    guard semaphore.wait(timeout: .now() + 130) == .success else { return false }
    lock.lock()
    let killedDuringRequest = killed
    let placeholder = returnedPlaceholder
    lock.unlock()
    guard killedDuringRequest else { return false }
    let rewarmed: Bool? = try receive("recovery rewarm") { completion in
        client.prewarm(completion: { completion($0) })
    }
    guard rewarmed == true else { return false }
    let recovered: DocumentPDFPage? = try receive("recovery after process death") { completion in
        client.renderReceivedPDFPreview(data: pdf, completion: completion)
    }
    return placeholder && matchingPixels(ready?.image, recovered?.image, name: "recovered-received-pdf") && store.pid > 0 && store.pid != pid
}

@available(macOS 10.15, *)
func runColdOCRDiagnostic(output: URL) throws {
    let fixture = try makeSliceFixtures()
    let store = ConnectionStore(serviceName: "org.telegram.docs-lab.DocumentDiagnosticService")
    let lock = NSLock()
    let start = DispatchTime.now().uptimeNanoseconds
    var helperReady: UInt64?
    var observations: [[String: Any]] = []
    var clientStages: [[String: Any]] = []
    let client = DocumentClient(poisonFile: output.appendingPathComponent("ocr-diagnostic-poison.json"), trace: { stage, request in
        lock.lock()
        clientStages.append(["elapsed_ns": DispatchTime.now().uptimeNanoseconds - start, "stage": stage.rawValue, "request": request as Any? ?? NSNull()])
        lock.unlock()
    }, makeConnection: store.make)
    let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "org.telegram.docs-lab.ocr-diagnostic"))
    timer.schedule(deadline: .now(), repeating: .milliseconds(20))
    timer.setEventHandler {
        let pid = store.pid
        guard pid > 0 else { return }
        lock.lock()
        let first = helperReady == nil
        if first { helperReady = DispatchTime.now().uptimeNanoseconds - start }
        lock.unlock()
        if first { try? String(pid).write(to: output.appendingPathComponent("ocr-diagnostic-pid"), atomically: true, encoding: .utf8) }
    }
    timer.resume()
    defer { timer.cancel() }
    let result: [DocumentRecognition]? = try receive("diagnostic cold OCR") { completion in
        client.recognize(image: fixture.visionImage, mode: .textAndQR, progress: { fraction in
            lock.lock()
            observations.append(["elapsed_ns": DispatchTime.now().uptimeNanoseconds - start, "fraction": fraction])
            lock.unlock()
        }, completion: completion)
    }
    let elapsed = DispatchTime.now().uptimeNanoseconds - start
    let pdf = try benchmark(name: "diagnostic-received-pdf", baseline: { originalReceivedPDFPreview(fixture.pdf) }, isolated: {
        let page: DocumentPDFPage? = try receive("diagnostic received PDF") { completion in
            client.renderReceivedPDFPreview(data: fixture.pdf, completion: completion)
        }
        return page?.image
    }, equivalent: { matchingPixels($0, $1, name: "diagnostic-received-pdf") })
    lock.lock()
    let events = observations
    let ready = helperReady
    let stages = clientStages
    lock.unlock()
    let report: [String: Any] = ["informational": true, "separate_postacceptance_process": true, "helper_pid": store.pid, "helper_pid_observed_ns": ready as Any? ?? NSNull(), "elapsed_ns": elapsed, "returned_placeholder": result == nil, "observation_count": result?.count as Any? ?? NSNull(), "progress": events, "client_stages": stages, "pdf_followup": pdf, "measurement": "Fresh host and diagnostic helper after all acceptance measurements. Client stages separate connection and sandbox confirmation, send and dequeued reply, decoding and callback delivery. The PDF comparison follows OCR in the same helper and is not a cold helper launch. Tracing and any sampling may distort these informational timings. Sampling is attempted as soon as this diagnostic publishes its helper PID, including subsecond OCR and following PDF work. System Vision caches may already be warm. No acceptance measurement reads this report."]
    try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("ocr-diagnostic.json"), options: .atomic)
}

@available(macOS 10.15, *)
func run(output: URL) throws {
    let sliceFixtures = try makeSliceFixtures()
    let store = ConnectionStore()
    let recognitionStore = ConnectionStore(serviceName: "org.telegram.docs-lab.DocumentFastService")
    let client = DocumentClient(poisonFile: output.appendingPathComponent("poison.json"), diagnostic: { print($0) }, recognitionConnection: recognitionStore.make, makeConnection: store.make)
    var warmth: DocumentCancellation?
    defer { warmth?.cancel() }
    func prewarm() throws {
        let ready: Bool? = try receive("service prewarm") { completion in
            client.prewarm(completion: { completion($0) })
        }
        guard ready == true else { throw LabError("Service prewarm failed") }
        if warmth == nil { warmth = client.keepWarm() }
    }
    var cases: [[String: Any]] = []
    let portrait = try makePDF(size: CGSize(width: 400, height: 600))
    for (name, data) in [("received-pdf-preview", sliceFixtures.pdf), ("received-pdf-portrait-preview", portrait)] {
        cases.append(try benchmark(name: name, prewarm: prewarm, baseline: { originalReceivedPDFPreview(data) }, isolated: {
            let result: DocumentPDFPage? = try receive("received PDF preview") { completion in
                client.renderReceivedPDFPreview(data: data, completion: completion)
            }
            return result?.image
        }, equivalent: { matchingPixels($0, $1, name: name) }))
    }
    let receivedArtwork = output.appendingPathComponent("received-artwork")
    try portrait.write(to: receivedArtwork)
    for (name, url) in [("secret-chat-scaled-pdf-photo", receivedArtwork)] {
        func preparedPhoto(_ original: Bool) throws -> String? {
            var operation: Disposable?
            defer { operation?.dispose() }
            return try receive(name) { completion in
                operation = scaledPhotoCache(path: url.path, client: original ? nil : client).start(next: completion)
            }
        }
        cases.append(try benchmark(name: name, prewarm: prewarm, baseline: { try preparedPhoto(true) }, isolated: { try preparedPhoto(false) }, equivalent: { expected, actual in
            defer {
                for path in [expected, actual].compactMap({ $0 }) { try? FileManager.default.removeItem(atPath: path) }
            }
            guard let expected, let actual, let baseline = try? Data(contentsOf: URL(fileURLWithPath: expected)), let isolated = try? Data(contentsOf: URL(fileURLWithPath: actual)) else { return false }
            return !baseline.isEmpty && baseline == isolated
        }))
    }
    cases.append(try benchmark(name: "vision-text-qr", prewarm: prewarm, baseline: { try originalVision(sliceFixtures.visionImage) }, isolated: {
        try receive("Vision") { completion in client.recognize(image: sliceFixtures.visionImage, mode: .textAndQR, progress: { _ in }, completion: completion) }
    }, equivalent: recognitionMatches))
    let largeImage = try visionFixture(sliceFixtures.visionImage, width: 6000, height: 3375)
    cases.append(try benchmark(name: "vision-text-qr-6k", prewarm: prewarm, baseline: { try originalVision(largeImage) }, isolated: {
        try receive("Vision 6K") { completion in client.recognize(image: largeImage, mode: .textAndQR, progress: { _ in }, completion: completion) }
    }, equivalent: recognitionMatches))
    let sandbox = try verifySandbox(serviceName: "org.telegram.docs-lab.DocumentService")
    let recovery = try verifyRecovery(output: output, image: largeImage, pdf: portrait)
    let informationalError = runInformational {
        let fixtures = try makeDeferredFixtures(sliceFixtures)
        let deferredStore = ConnectionStore()
        let client = DocumentClient(poisonFile: output.appendingPathComponent("deferred-poison.json"), diagnostic: { print($0) }, makeConnection: deferredStore.make)
        let fastStore = ConnectionStore(serviceName: "org.telegram.docs-lab.DocumentFastService")
        let fastClient = DocumentClient(poisonFile: output.appendingPathComponent("fast-poison.json"), makeConnection: fastStore.make)
        for (name, data) in [("pdf-thumbnail", fixtures.0), ("pdf-portrait-thumbnail", portrait)] {
            cases.append(try benchmark(name: name, baseline: { image(originalPDF(data)) }, isolated: {
                let result: DocumentPDFPage? = try receive("PDF") { completion in client.renderPDF(data: data, size: CGSize(width: 300, height: 200), includeText: false, completion: completion) }
                return result?.image
            }, equivalent: { original, isolated in
                guard let original, let isolated else { return false }
                return matchingPixels(original, isolated, name: "document-raster")
            }))
        }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("org.telegram.docs-lab.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.declareTypes([.pdf], owner: nil)
        guard pasteboard.setData(portrait, forType: .pdf) else { throw LabError("PDF pasteboard fixture") }
        cases.append(try benchmark(name: "pdf-natural-paste", baseline: { originalPDFPaste(pasteboard) }, isolated: {
            let result: DocumentPDFPage? = try receive("PDF paste") { completion in client.renderPDFNatural(data: portrait, includeText: false, completion: completion) }
            return result?.image
        }, equivalent: { original, isolated in
            guard let original, let isolated else { return false }
            return matchingPixels(original, isolated, name: "document-raster")
        }))
        let avatarFile = output.appendingPathComponent("avatar-received.pdf")
        try portrait.write(to: avatarFile)
        cases.append(try benchmark(name: "avatar-pdf-file-paste", baseline: { originalAvatarFile(avatarFile) }, isolated: {
            let importer = DocumentImageImport(client: client)
            defer { importer.cancel() }
            return try receive("avatar PDF file import") { completion in
                importer.load(.file(avatarFile)) { completion($0?.cgImage(forProposedRect: nil, context: nil, hints: nil)) }
            }
        }, equivalent: { expected, actual in
            guard let expected, let actual else { return false }
            return matchingPixels(expected, actual, name: "image-import")
        }))
        let avatarPickerFile = output.appendingPathComponent("avatar-received.png")
        try portrait.write(to: avatarPickerFile)
        cases.append(try benchmark(name: "avatar-pdf-file-picker", baseline: { originalAvatarPicker(avatarPickerFile.path) }, isolated: {
            let importer = DocumentImageImport(client: client)
            defer { importer.cancel() }
            return try receive("avatar PDF picker import") { completion in
                importer.load(.file(avatarPickerFile)) { completion($0?.cgImage(forProposedRect: nil, context: nil, hints: nil)) }
            }
        }, equivalent: { expected, actual in
            guard let expected else { return actual == nil }
            guard let actual else { return false }
            return matchingPixels(expected, actual, name: "image-import")
        }))
        let bitmapPickerFile = output.appendingPathComponent("avatar-bitmap.png")
        guard let bitmapPickerBytes = NSBitmapImageRep(cgImage: fixtures.4).representation(using: .png, properties: [:]) else { throw LabError("avatar bitmap fixture") }
        try bitmapPickerBytes.write(to: bitmapPickerFile)
        cases.append(try benchmark(name: "avatar-png-file-picker", baseline: { originalAvatarPicker(bitmapPickerFile.path) }, isolated: {
            let importer = DocumentImageImport(client: client)
            defer { importer.cancel() }
            return try receive("avatar bitmap picker import") { completion in
                importer.load(.file(bitmapPickerFile)) { completion($0?.cgImage(forProposedRect: nil, context: nil, hints: nil)) }
            }
        }, equivalent: { expected, actual in
            guard let expected, let actual else { return false }
            return matchingPixels(expected, actual, name: "image-import")
        }))
        let largeBitmapFile = output.appendingPathComponent("avatar-large-bitmap.png")
        guard let largeBitmap = CGContext(data: nil, width: 12000, height: 1000, bitsPerComponent: 8, bytesPerRow: 48000, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw LabError("large bitmap context") }
        largeBitmap.setFillColor(CGColor(srgbRed: 0.6, green: 0.3, blue: 0.1, alpha: 1))
        largeBitmap.fill(CGRect(x: 0, y: 0, width: 12000, height: 1000))
        guard let largeRaster = largeBitmap.makeImage(), let largeBytes = NSBitmapImageRep(cgImage: largeRaster).representation(using: .png, properties: [:]) else { throw LabError("large bitmap fixture") }
        try largeBytes.write(to: largeBitmapFile)
        cases.append(try benchmark(name: "avatar-large-png-file-picker", baseline: { originalAvatarPicker(largeBitmapFile.path) }, isolated: {
            let importer = DocumentImageImport(client: client)
            defer { importer.cancel() }
            return try receive("large avatar bitmap") { completion in
                importer.load(.file(largeBitmapFile)) { completion($0?.cgImage(forProposedRect: nil, context: nil, hints: nil)) }
            }
        }, equivalent: { matchingPixels($0, $1, name: "avatar-large-png-file-picker") }))
        cases.append(try benchmark(name: "wallpaper-disguised-pdf", baseline: { originalWallpaperImage(portrait) }, isolated: {
            var operation: Disposable?
            defer { operation?.dispose() }
            return try receive("wallpaper PDF") { completion in
                operation = currentWallpaperImage(portrait, client: client).start(next: { completion($0?.cgImage(forProposedRect: nil, context: nil, hints: nil)) })
            }
        }, equivalent: { matchingPixels($0, $1, name: "wallpaper-disguised-pdf") }))
        let wallpaperXML = Data("<?xml version=\"1.0\"?><svg xmlns=\"http://www.w3.org/2000/svg\" width=\"400\" height=\"800\"><rect width=\"400\" height=\"800\" fill=\"#bf6831\"/><g id=\"GiftPatterns\"><rect x=\"50\" y=\"60\" width=\"100\" height=\"120\" fill=\"#ff00ff\"/></g></svg>".utf8)
        let wallpaperSize = CGSize(width: 400, height: 800)
        let wallpaperPattern = NSImage(cgImage: fixtures.4, size: CGSize(width: fixtures.4.width, height: fixtures.4.height))
        cases.append(try benchmark(name: "wallpaper-svg-pattern", baseline: { originalWallpaperSVG(wallpaperXML, size: wallpaperSize, pattern: wallpaperPattern) }, isolated: {
            var operation: Disposable?
            defer { operation?.dispose() }
            guard let pattern = DocumentImagePreview(image: fixtures.4, size: wallpaperPattern.size) else { throw LabError("Wallpaper pattern pixels") }
            return try receive("SVG wallpaper") { completion in
                operation = currentWallpaperSVG(wallpaperXML, client: client, size: wallpaperSize, pattern: pattern).start(next: { completion($0?.image?.makeImage()) })
            }
        }, equivalent: { matchingPixels($0, $1, name: "wallpaper-svg-pattern") }))
        cases.append(try benchmark(name: "wallpaper-svg-metadata", baseline: { originalWallpaperMetadata(wallpaperXML, size: wallpaperSize) }, isolated: {
            var operation: Disposable?
            defer { operation?.dispose() }
            return try receive("SVG gift metadata") { completion in
                operation = currentWallpaperSVG(wallpaperXML, client: client, size: wallpaperSize, render: false).start(next: { completion($0?.metadata?.jsonData()) })
            }
        }, equivalent: { expected, actual in
            guard let expected, let actual, let a = try? JSONSerialization.jsonObject(with: expected) as? NSDictionary, let b = try? JSONSerialization.jsonObject(with: actual) as? NSDictionary else { return false }
            return a == b
        }))
        cases.append(try benchmark(name: "mini-app-pdf-story", baseline: { originalStoryMedia(portrait) }, isolated: {
            var operation: Disposable?
            defer { operation?.dispose() }
            return try receive("mini app PDF story import") { completion in
                operation = currentStoryMedia(portrait, client: client, completion: completion)
            }
        }, equivalent: { expected, actual in
            defer {
                if let expected { try? FileManager.default.removeItem(atPath: expected) }
                if let actual { try? FileManager.default.removeItem(atPath: actual) }
            }
            guard let expected, let actual,
                  let original = try? Data(contentsOf: URL(fileURLWithPath: expected)),
                  let raster = try? Data(contentsOf: URL(fileURLWithPath: actual)),
                  let originalImage = NSImage(data: original)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let safeImage = NSBitmapImageRep(data: raster)?.cgImage else { return false }
            return original == portrait && matchingPixels(originalImage, safeImage, name: "mini-app-pdf-story")
        }))
        cases.append(try benchmark(name: "wallet-pdf-icon", baseline: { originalWalletIcon(portrait) }, isolated: {
            var operation: Disposable?
            defer { operation?.dispose() }
            return try receive("Wallet PDF icon") { completion in
                operation = currentWalletIcon(portrait, client: client, completion: completion)
            }
        }, equivalent: { expected, actual in
            guard let expected, let actual else { return false }
            return matchingPixels(expected, actual, name: "image-import")
        }))
        cases.append(try benchmark(name: "favicon-pdf", baseline: { originalPDFFavicon(portrait) }, isolated: {
            let importer = DocumentImageImport(faviconSize: CGSize(width: 20, height: 20), scale: 2, allowSVG: false, client: client)
            defer { importer.cancel() }
            return try receive("PDF favicon import") { completion in
                importer.load(.data(portrait)) { completion($0?.cgImage(forProposedRect: nil, context: nil, hints: nil)) }
            }
        }, equivalent: { expected, actual in
            guard let expected, let actual else { return false }
            return matchingPixels(expected, actual, name: "image-import")
        }))
        let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"120\" height=\"80\"><rect width=\"120\" height=\"80\" fill=\"red\"/><circle cx=\"40\" cy=\"40\" r=\"20\" fill=\"blue\"/></svg>".utf8)
        let svgType = NSPasteboard.PasteboardType("public.svg-image")
        for (name, data) in [("settings-bot-pdf-icon", portrait), ("settings-bot-svg-icon", svg)] {
            cases.append(try benchmark(name: name, baseline: { originalSettingsBotIcon(data) }, isolated: {
                var operation: Disposable?
                defer { operation?.dispose() }
                return try receive(name) { completion in
                    operation = settingsBotIcon(data, importer: { DocumentImageImport(client: client) }).start(next: {
                        completion($0?.cgImage(forProposedRect: nil, context: nil, hints: nil))
                    })
                }
            }, equivalent: { matchingPixels($0, $1, name: name) }))
        }
        for (name, url) in [("scaled-png-photo", bitmapPickerFile)] {
            func preparedPhoto(_ original: Bool) throws -> String? {
                var operation: Disposable?
                defer { operation?.dispose() }
                return try receive(name) { completion in
                    operation = scaledPhotoCache(path: url.path, client: original ? nil : client).start(next: completion)
                }
            }
            cases.append(try benchmark(name: name, baseline: { try preparedPhoto(true) }, isolated: { try preparedPhoto(false) }, equivalent: { expected, actual in
                defer {
                    for path in [expected, actual].compactMap({ $0 }) { try? FileManager.default.removeItem(atPath: path) }
                }
                guard let expected, let actual, let baseline = try? Data(contentsOf: URL(fileURLWithPath: expected)), let isolated = try? Data(contentsOf: URL(fileURLWithPath: actual)) else { return false }
                return !baseline.isEmpty && baseline == isolated
            }))
        }
        let iconBytes = NSMutableData()
        guard let iconDestination = CGImageDestinationCreateWithData(iconBytes, "com.apple.icns" as CFString, 1, nil),
              let iconContext = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 512, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw LabError("ICNS fixture allocation failed") }
        iconContext.setFillColor(NSColor.red.cgColor)
        iconContext.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        guard let iconPixels = iconContext.makeImage() else { throw LabError("ICNS fixture raster failed") }
        CGImageDestinationAddImage(iconDestination, iconPixels, nil)
        guard CGImageDestinationFinalize(iconDestination) else { throw LabError("ICNS fixture encoding failed") }
        let iconFile = output.appendingPathComponent("received-icon")
        try (iconBytes as Data).write(to: iconFile)
        for name in ["secret-chat-pdf-artwork", "dock-pdf-preview", "dock-pdf-selection", "dock-icns-preview"] {
            let url = name == "dock-icns-preview" ? iconFile : receivedArtwork
            let size: NSSize? = name.hasSuffix("preview") ? NSSize(width: 60, height: 60) : nil
            let artwork = name == "secret-chat-pdf-artwork"
            cases.append(try benchmark(name: name, baseline: {
                (artwork ? originalAudioArtwork(path: url.path) : originalDockIcon(path: url.path, size: size))?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }, isolated: {
                var operation: Disposable?
                defer { operation?.dispose() }
                return try receive(name) { completion in
                    let signal = artwork ? audioPlayerArtwork(path: url.path, importer: { DocumentImageImport(client: client) }) : dockIconImage(path: url.path, size: size, importer: { size in
                        size.map { DocumentImageImport(imageSize: $0, client: client) } ?? DocumentImageImport(client: client, preserveBitmapRepresentations: true)
                    })
                    operation = signal.start(next: { completion($0?.cgImage(forProposedRect: nil, context: nil, hints: nil)) })
                }
            }, equivalent: { matchingPixels($0, $1, name: name) }))
        }
        for (name, url) in [("share-pdf-document", avatarFile), ("share-png-image", bitmapPickerFile)] {
            func preparedShare(_ original: Bool) throws -> StandaloneMedia? {
                var operation: Disposable?
                defer { operation?.dispose() }
                return try receive(name) { completion in
                    operation = (original ? originalShareMedia(url) : currentShareMedia(url)).start(next: completion)
                }
            }
            cases.append(try benchmark(name: name, baseline: { try preparedShare(true) }, isolated: { try preparedShare(false) }, equivalent: { $0 != nil && $0 == $1 }))
        }
        pasteboard.declareTypes([svgType], owner: nil)
        guard pasteboard.setData(svg, forType: svgType) else { throw LabError("SVG pasteboard fixture") }
        let svgFile = output.appendingPathComponent("received.svg")
        try svg.write(to: svgFile)
        var svgModification: TimeInterval = 1_700_000_000
        cases.append(try benchmark(name: "svg-file-preview", prepare: {
            svgModification += 1
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: svgModification)], ofItemAtPath: svgFile.path)
            guard DocumentImagePreview.stored(at: svgFile) == nil else { throw LabError("SVG fixture retained a cached preview") }
        }, baseline: { originalAvatarFile(svgFile) }, isolated: {
            let preview: DocumentImagePreview? = try receive("SVG file preview") { completion in
                DocumentImagePreview.prepare(at: svgFile, client: client, completion: completion)
            }
            guard let preview, let stored = DocumentImagePreview.stored(at: svgFile), preview.size == stored.size else { return nil as CGImage? }
            return DocumentImagePreview.image(at: svgFile)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }, equivalent: { expected, actual in
            guard let expected, let actual else { return false }
            return matchingPixels(expected, actual, name: "image-import")
        }))
        cases.append(try benchmark(name: "svg-natural-import", baseline: { originalPDFPaste(pasteboard) }, isolated: {
            var operation: Disposable?
            defer { operation?.dispose() }
            return try receive("SVG image paste routing") { completion in
                operation = currentPasteboardImages(pasteboard, client: client, completion: completion)
            }
        }, equivalent: { original, isolated in
            guard let original, let isolated else { return false }
            return matchingPixels(original, isolated, name: "document-raster")
        }))
        cases.append(try benchmark(name: "svg-chat-paste", baseline: { originalPDFPaste(pasteboard) }, isolated: {
            try receive("ordinary SVG paste") { completion in
                currentChatPasteImage(pasteboard, client: client, completion: completion)
            }
        }, equivalent: { expected, actual in
            guard let expected, let actual else { return false }
            return matchingPixels(expected, actual, name: "image-import")
        }))
        let markdownURL = "data:image/png;base64," + portrait.base64EncodedString()
        cases.append(try benchmark(name: "markdown-pdf-data-image", baseline: {
            originalMarkdownDataImage(markdownURL, limits: MarkdownSafetyLimits())
        }, isolated: { () throws -> (Data, PixelDimensions)? in
            guard let data = currentMarkdownDataImageBytes(markdownURL, limits: MarkdownSafetyLimits()) else { return nil }
            if case let .data(bytes, dimensions) = currentMarkdownResolveBitmapData(data, limits: MarkdownSafetyLimits()) { return (bytes, dimensions) }
            guard let page: DocumentPDFPage = try receive("Markdown PDF", { completion in client.renderPDFNatural(data: data, includeText: false, completion: completion) }),
                  Int64(page.image.width) * Int64(page.image.height) <= Int64(MarkdownSafetyLimits().maxDataImagePixelCount),
                  let raster = NSBitmapImageRep(cgImage: page.image).representation(using: .png, properties: [:]),
                  raster.count <= 67_108_864 else { return nil }
            return (raster, PixelDimensions(width: Int32(page.image.width), height: Int32(page.image.height)))
        }, equivalent: { baseline, isolated in
            guard let baseline, let isolated, baseline.1.width == isolated.1.width, baseline.1.height == isolated.1.height,
                  let originalImage = NSImage(data: baseline.0)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let source = CGImageSourceCreateWithData(isolated.0 as CFData, nil), let isolatedImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return false }
            return pixels(originalImage) == pixels(isolatedImage)
        }))
        var largePDF = portrait
        largePDF.append(Data(repeating: 32, count: 10 * 1024 * 1024 - largePDF.count))
        let largeAttachment = NSTextAttachment()
        largeAttachment.fileWrapper = FileWrapper(regularFileWithContents: largePDF)
        largeAttachment.fileWrapper?.preferredFilename = "scan.pdf"
        let largeRich = NSMutableAttributedString(string: "Scanned document caption ")
        largeRich.append(NSAttributedString(attachment: largeAttachment))
        let largeRTFD = try largeRich.data(from: NSRange(location: 0, length: largeRich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
        for (name, data, format) in [("rtf-import", fixtures.1, DocumentTextFormat.rtf), ("rtfd-import", fixtures.2, .rtfd), ("rtfd-large-attachment", largeRTFD, .rtfd), ("html-import", fixtures.3, .html)] {
            cases.append(try benchmark(name: name, baseline: {
                format == .html ? originalHTML(data) : originalRichText(data)
            }, isolated: {
                let result: DocumentAttributedText? = try receive(name) { completion in fastClient.importText(data: data, format: format, completion: completion) }
                return result?.makeAttributedString()
            }, equivalent: { signature($0) != nil && signature($0) == signature($1) }))
        }
        guard #available(macOS 12.0, *) else { throw LabError("Markdown lab requires macOS 12") }
        let markdown = Data("# Received document 🦆\n\n**bold** and *italic* [relative](sibling.md)\n\n> quoted\n\n3. first\n4. second\n\n| Left | Right |\n|:--|--:|\n| a | b |\n\n```swift\nlet value = 1\n```\n".utf8)
        let markdownBase = output.appendingPathComponent("received", isDirectory: true)
        cases.append(try benchmark(name: "markdown-import", baseline: {
            originalMarkdown(markdown, baseURL: markdownBase)
        }, isolated: {
            let result: DocumentMarkdownText? = try receive("Markdown parse") { completion in fastClient.importMarkdown(data: markdown, completion: completion) }
            return result?.makeAttributedString(baseURL: markdownBase)
        }, equivalent: { markdownSignature($0) != nil && markdownSignature($0) == markdownSignature($1) }))
        let disguisedAttachment = NSTextAttachment()
        disguisedAttachment.fileWrapper = FileWrapper(regularFileWithContents: portrait)
        disguisedAttachment.fileWrapper?.preferredFilename = "image.png"
        let disguised = NSMutableAttributedString(string: "Image caption ")
        disguised.append(NSAttributedString(attachment: disguisedAttachment))
        let disguisedRTFD = try disguised.data(from: NSRange(location: 0, length: disguised.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
        cases.append(try benchmark(name: "rtfd-disguised-pdf-preview", baseline: {
            attachmentImage(originalRichText(disguisedRTFD), bitmapOnly: false)
        }, isolated: {
            let result: DocumentAttributedText? = try receive("RTFD preview") { completion in fastClient.importText(data: disguisedRTFD, format: .rtfd, completion: completion) }
            return attachmentImage(result?.makeAttributedString(), bitmapOnly: true)
        }, equivalent: { expected, actual in
            guard let expected, let actual else { return false }
            return matchingPixels(expected, actual, name: "image-import")
        }))
        let vectorAttachment = NSTextAttachment()
        vectorAttachment.fileWrapper = FileWrapper(regularFileWithContents: svg)
        vectorAttachment.fileWrapper?.preferredFilename = "diagram.svg"
        let vectorRich = NSAttributedString(attachment: vectorAttachment)
        let vectorRTFD = try vectorRich.data(from: NSRange(location: 0, length: vectorRich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
        cases.append(try benchmark(name: "rtfd-svg-preservation", baseline: {
            let text = originalRichText(vectorRTFD)
            return (text, attachmentImage(text, bitmapOnly: false))
        }, isolated: {
            let result: DocumentAttributedText? = try receive("RTFD SVG") { completion in fastClient.importText(data: vectorRTFD, format: .rtfd, completion: completion) }
            let text = result?.makeAttributedString()
            return (text, attachmentImage(text, bitmapOnly: true))
        }, equivalent: { expected, actual in
            guard let expectedImage = expected.1, let actualImage = actual.1, signature(expected.0) != nil else { return false }
            return signature(expected.0) == signature(actual.0) && pixels(expectedImage) == pixels(actualImage)
        }))
        let contact = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nFN:Alice Example\r\nORG:Telegram\r\nTITLE:Developer\r\nTEL;TYPE=CELL:12025550123\r\nEMAIL;TYPE=HOME:alice@example.org\r\nURL:https://telegram.org\r\nADR;TYPE=HOME:;;1 Example St;Dubai;;;United Arab Emirates\r\nBDAY:19900102\r\nEND:VCARD\r\n".utf8)
        cases.append(try benchmark(name: "vcard-parse", baseline: { originalContact(contact) }, isolated: {
            try receive("vCard") { completion in fastClient.parseContact(data: contact, completion: completion) }
        }, equivalent: contactMatches))
        var baselinePhoneIndex = 0
        var isolatedPhoneIndex = 0
        cases.append(try benchmark(name: "phone-format-distinct", baseline: {
            defer { baselinePhoneIndex += 1 }
            return originalFormatPhoneNumber(String(12025550100 + baselinePhoneIndex))
        }, isolated: {
            defer { isolatedPhoneIndex += 1 }
            let number = String(12025550100 + isolatedPhoneIndex)
            return try receive("phone") { completion in fastClient.formatPhone(number, completion: completion) }
        }, equivalent: { expected, actual in
            if expected != actual { print("phone-format-distinct parity: expected=\(String(reflecting: expected)), actual=\(String(reflecting: actual))") }
            return expected == actual
        }))
        let passport = try passportFixture(output: output)
        cases.append(try benchmark(name: "passport-image", baseline: {
            originalPassport(passport.0, model: passport.1)
        }, isolated: {
            try receive("Passport image") { completion in client.recognizePassport(image: passport.0, model: passport.1, completion: completion) }
        }, equivalent: passportMatches))
        let stickerPool = ThreadPool(threadCount: 2, threadPriority: 0.2)
        guard portrait.count < 300_000, portrait.starts(with: Data("%PDF".utf8)) else { throw LabError("Disguised sticker fixture") }
        cases.append(try benchmark(name: "sticker-disguised-pdf", baseline: { originalStickerImage(portrait) }, isolated: {
            var operation: Disposable?
            defer { operation?.dispose() }
            return try receive("sticker PDF") { completion in
                operation = currentStickerImage(portrait, client: client, deliverOn: stickerPool).start(next: completion)
            }
        }, equivalent: { expected, actual in
            guard let expected, let actual else { return false }
            return matchingPixels(expected, actual, name: "image-import")
        }))
    }
    let metadata: [String: Any] = [
        "baseline_revision": "8c4109ea0",
        "sandbox_verified": sandbox,
        "recovery_verified": recovery,
        "informational_error": informationalError ?? "",
        "gated_cases": ["received-pdf-preview", "received-pdf-portrait-preview", "secret-chat-scaled-pdf-photo", "vision-text-qr", "vision-text-qr-6k"],
        "deferred_source_revision": "ec3719164",
        "cases": cases,
        "os": ProcessInfo.processInfo.operatingSystemVersionString,
        "processor_count": ProcessInfo.processInfo.processorCount,
        "measurement": "Five phase 1a workloads gate unchanged same-run beta 8c4109ea0 latency and exact output parity at 1.10x first-use-after-prewarm/median/p95. Service prewarm completion is required before the first pair; prewarm duration is separate and uses only synthetic helper-owned input. Raw cold OCR remains a separate informational diagnostic. Received landscape/portrait preview uses the original NSImage(data:) CGImage raster API versus the current received-PDF service operation. Received PDF thumbnail uses the complete pinned and current scaled-photo cache function including read, worker delivery, scaling, JPEG encoding and cache write. Small/6K QR and OCR retain the pinned Vision request/CGImage handler. Thirty alternating paired warm latency samples follow three warmups; first calls are recorded separately. Isolated timing includes encoding, IPC, parsing, validation and reconstruction; comparison/cleanup are outside timing. Other workloads retain historical deferred caller sources from ec3719164 and current parser implementations only for informational measurements; they are not phase 1a application routes. No result cache is used. Recovery kills active Vision service work, requires a placeholder and then an identical received PDF from a new helper PID."

    ]
    let data = try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: output.appendingPathComponent("metrics.json"), options: .atomic)
}

guard CommandLine.arguments.count == 2 else { fputs("Usage: DocsLab OUTPUT_DIRECTORY\n", stderr); exit(2) }
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
_ = NSApplication.shared
DispatchQueue.global(qos: .userInitiated).async {
    do {
        if #available(macOS 10.15, *) {
            if ProcessInfo.processInfo.environment["DOCS_LAB_OCR_DIAGNOSTIC"] == "1" {
                try runColdOCRDiagnostic(output: output)
            } else {
                try run(output: output)
            }
            exit(0)
        } else {
            throw LabError("macOS 10.15 is required")
        }
    } catch {
        fputs("Docs lab failed: \(error)\n", stderr)
        exit(1)
    }
}
RunLoop.main.run()
