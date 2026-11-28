import XCTest
import Foundation
@testable import DocumentXPC

final class DocumentPhaseOneIngressTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path))
    }

    private func section(_ source: String, from start: String, to end: String) throws -> String {
        let first = try XCTUnwrap(source.range(of: start), start)
        let last = try XCTUnwrap(source.range(of: end, range: first.upperBound ..< source.endIndex), end)
        return String(source[first.lowerBound ..< last.lowerBound])
    }

    private func violations(_ source: String, requiring required: [String], forbidding forbidden: [String]) -> [String] {
        required.filter { !source.contains($0) }.map { "Missing " + $0 }
        + forbidden.filter { source.range(of: $0, options: .regularExpression) != nil }.map { "Forbidden " + $0 }
    }

    private let nativeDecoders = [
        #"\bNSImage\s*\(\s*(?:data|contentsOf|contentsOfFile)\s*:"#,
        #"\bNSBitmapImageRep\s*\(\s*data\s*:"#,
        #"\b(?:CGPDFDocument|PDFDocument|NSPDFImageRep|VN\w+|CGImageSourceCreate\w*)\s*\("#,
        #"\b(?:drawSvgImageNano|WebPImage|WebPImageDecoder)\s*\("#
    ]

    private func senderRouteViolations(_ current: String) throws -> [String] {
        let header = try section(current, from: "private func senderOptionsHeaderImageSize(", to: "public func takeSenderOptions(")
        let options = try section(current, from: "public func takeSenderOptions(", to: "fileprivate let minDiameter:")
        return violations(header, requiring: [
            "remoteImageSourceCreateWithURL(url as CFURL, nil)", "remoteImageSourceGetCount(source) == 1",
            "remoteImageSourceGetType(source)", "width > 0, height > 0", "orientation >= 1 && orientation <= 8"
        ], forbidding: nativeDecoders + [#"\bDocumentClient\b"#])
        + violations(options, requiring: [
            "senderOptionsHeaderImageSize(url) ?? NSImage(isolatedContentsOf: url)?.size",
            "size.width / 10 > size.height || size.height < 40", "mime == \"image/webp\"", "options.append(.file)"
        ], forbidding: nativeDecoders + [#"\bDocumentClient\b"#])
    }

    private func wallpaperRouteViolations(_ current: String) throws -> [String] {
        var result: [String] = []
        let outsideService = nativeDecoders + [#"\bDocumentClient\b"#]
        let insideService = nativeDecoders + [#"(?i)\w*(?:svgimage|svgslots)\w*\s*\("#, #"\bNSImage\s*\(\s*isolated\w*\s*:"#, #"\bDispatchSemaphore\b"#, #"\.wait\s*\("#]
        for (start, end, calls, forbidden) in [
            ("private func fetchCachedPatternWallpaperMaskRepresentation(", "private func accountRecordIdPathName(", ["DocumentClient.fast.wallpaperSVG(data: data", "makeLottieImage(from:", "return ActionDisposable { request.cancel() }"], insideService),
            ("private func accountRecordIdPathName(", "private func fetchCachedVideoFirstFrameRepresentation(", [], outsideService),
            ("private func fetchCachedAnimatedStickerRepresentation(", "private func fetchCachedStickerAJpegRepresentation(", ["isolatedWebPImage(data)", "NSImage(isolatedData:", "RemoteWebPImageDecoder(", "LottieRenderHooks.shared.makeRendererFromData("], outsideService),
            ("private func fetchCachedStickerAJpegRepresentation(", "private func cachedScaledPhotoImage(", ["isolatedWebPImage(data)", "NSImage(isolatedData:"], outsideService)
        ] {
            let route = try section(current, from: start, to: end)
            result += violations(route, requiring: calls, forbidding: forbidden)
        }
        return result
    }

    private func receivedPDFRouteViolations(_ current: String) throws -> [String] {
        let route = try section(current, from: "private func cachedScaledPhotoImage(", to: "private func fetchCachedScaledImageRepresentation(")
        let caller = try section(current, from: "private func fetchCachedScaledImageRepresentation(", to: "private func fetchCachedVideoFirstFrameRepresentation(")
        let compact = route.components(separatedBy: .whitespacesAndNewlines).joined()
        return violations(compact, requiring: [
            "{guardDocumentReceivedMedia.requiresPDFService(data,isLocal:isLocal)else{return.single(NSImage(isolatedData:data))}",
            "letrequest=DocumentClient.shared.renderReceivedPDFPreview(data:data)",
            "NSImage(cgImage:$0.image,size:$0.imageSize)", "subscriber.putCompletion()",
            "returnActionDisposable{request.cancel()}", "|>deliverOn(threadPool)"
        ], forbidding: nativeDecoders + [#"\bDispatchSemaphore\b"#, #"\.wait\s*\("#])
        + violations(caller, requiring: [
            "cachedScaledPhotoImage(data, isLocal: resource is LocalFileMediaResource || resource is LocalFileReferenceMediaResource, deliverOn: cacheThreadPool)",
            "runOn(cacheThreadPool)", "completed: subscriber.putCompletion"
        ], forbidding: nativeDecoders)
    }

    private func automaticRecognitionViolations(_ current: String) throws -> [String] {
        let route = try section(current, from: "public static func recognize(", to: "        } |> runOn(queue)\n    }")
        return violations(route, requiring: [
            "documentClient.recognize(image: cgImage, mode: .textAndQR", "progress: { progress in",
            "recognitionDisposable.set(ActionDisposable { request.cancel() })", "recognitionDisposable.dispose()",
            "guard phase.with({ $0 == .pending }) else { return }"
        ], forbidding: nativeDecoders + [#"\brecognizeLocal\s*\("#, #"\bDispatchSemaphore\b"#, #"\.wait\s*\("#])
    }

    func testAutomaticRecognitionContractRejectsNativeRequestsAndLocalFallbacks() throws {
        let current = try source("packages/TextRecognizing/Sources/TextRecognizing/TextRecognizing.swift")
        XCTAssertEqual(try automaticRecognitionViolations(current), [])
        for replacement in ["let _ = VNRecognizeTextRequest(); let request = documentClient.recognize", "let _ = recognizeLocal(cgImage, postbox: postbox, stableId: stableId); let request = documentClient.recognize", "let request = localRecognition"] {
            let changed = current.replacingOccurrences(of: "let request = documentClient.recognize", with: replacement)
            XCTAssertNotEqual(changed, current)
            XCTAssertFalse(try automaticRecognitionViolations(changed).isEmpty, replacement)
        }
    }

    func testSenderContractAllowsPresentationEditsAndRejectsInProcessDecode() throws {
        let current = try source("packages/TelegramTheme/Sources/TelegramTheme/ThumbUtils.swift")
        XCTAssertEqual(try senderRouteViolations(current + "\nprivate let unrelatedPresentationValue = 42\n"), [])
        XCTAssertFalse(try senderRouteViolations(current.replacingOccurrences(of: "NSImage(isolatedContentsOf: url)", with: "NSImage(contentsOf: url)")).isEmpty)
    }

    func testWallpaperContractAllowsUnrelatedEditsAndRejectsInProcessDecode() throws {
        let current = try source("packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift")
        XCTAssertEqual(try wallpaperRouteViolations(current + "\nprivate let unrelatedPresentationValue = 42\n"), [])
        for (before, after) in [
            ("NSImage(isolatedData:", "NSImage(data:"),
            ("DocumentClient.fast.wallpaperSVG(", "localWallpaperSVG("),
            ("let request = DocumentClient.fast.wallpaperSVG", "let _ = isolatedDrawSvgImageNano(data, NSMakeSize(400, 800), []); let request = DocumentClient.fast.wallpaperSVG"),
            ("let request = DocumentClient.fast.wallpaperSVG", "let _ = NSImage(isolatedData: data); let request = DocumentClient.fast.wallpaperSVG")
        ] {
            XCTAssertTrue(current.contains(before))
            XCTAssertFalse(try wallpaperRouteViolations(current.replacingOccurrences(of: before, with: after)).isEmpty, after)
        }
    }

    func testReceivedPDFContractAcceptsIsolatedFallbackAndRejectsUnsafeMutations() throws {
        let current = try source("packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift")
        XCTAssertEqual(try receivedPDFRouteViolations(current), [])
        for (before, after) in [
            ("DocumentReceivedMedia.requiresPDFService(data, isLocal: isLocal)", "false"),
            ("DocumentClient.shared.renderReceivedPDFPreview(data: data)", "localPDFPreview(data: data)"),
            ("NSImage(isolatedData: data)", "NSImage(data: data)"),
            ("return ActionDisposable { request.cancel() }", "return EmptyDisposable"),
            ("subscriber.putNext(page.map", "let _ = PDFDocument(data: data); subscriber.putNext(page.map")
        ] {
            XCTAssertTrue(current.contains(before))
            XCTAssertFalse(try receivedPDFRouteViolations(current.replacingOccurrences(of: before, with: after)).isEmpty, after)
        }
    }

    func testLocalSenderOptionsUseIsolatedImageMetadataAndFallback() throws {
        XCTAssertEqual(try senderRouteViolations(source("packages/TelegramTheme/Sources/TelegramTheme/ThumbUtils.swift")), [])
        let manifest = try source("packages/TelegramTheme/Package.swift")
        XCTAssertTrue(try source("packages/TelegramTheme/Sources/TelegramTheme/ThumbUtils.swift").contains("import ImageDecodeXPC"))
        XCTAssertTrue(try source("packages/SharedCore/Package.swift").contains(".product(name: \"ImageDecodeXPC\", package: \"ImageDecodeXPC\")"))
        XCTAssertFalse(manifest.contains("DocumentXPC"))
    }

    func testOnlyReceivedPDFHeadersRequireTheService() {
        let pdf = Data("%PDF-1.7\nbody".utf8)
        XCTAssertTrue(DocumentReceivedMedia.requiresPDFService(pdf, isLocal: false))
        XCTAssertTrue(DocumentReceivedMedia.requiresPDFService(Data(repeating: 0x20, count: 1000) + pdf, isLocal: false))
        XCTAssertFalse(DocumentReceivedMedia.requiresPDFService(pdf, isLocal: true))
        for data in [Data(), Data("<svg>%PDF-1.7</svg>".utf8), Data([0x1f, 0x8b, 8, 0]), Data([137, 80, 78, 71, 13, 10, 26, 10]), Data(repeating: 0x20, count: 1024) + pdf] {
            XCTAssertFalse(DocumentReceivedMedia.requiresPDFService(data, isLocal: false))
        }
    }

    func testWallpaperAndStickerRoutesUseIsolatedDecodersAndRetainLottie() throws {
        XCTAssertEqual(try wallpaperRouteViolations(source("packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift")), [])
    }

    func testReceivedPDFRoutingUsesDocumentServiceAndIsolatedNonPDFFallback() throws {
        XCTAssertEqual(try receivedPDFRouteViolations(source("packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift")), [])
    }

    func testAutomaticRecognitionStillUsesCancellableServiceWithBetaVisionSettings() throws {
        let client = try source("packages/TextRecognizing/Sources/TextRecognizing/TextRecognizing.swift")
        XCTAssertEqual(try automaticRecognitionViolations(client), [])
        let parser = try source("packages/DocumentXPC/Sources/DocumentServer/DocumentParser.swift")
        for setting in ["text.preferBackgroundProcessing = true", "text.usesLanguageCorrection = true", "text.recognitionLevel = .accurate", "text.revision = VNRecognizeTextRequestRevision3", "text.automaticallyDetectsLanguage = true", "qr.symbologies = [.qr]"] {
            XCTAssertTrue(parser.contains(setting), setting)
        }
    }
}
