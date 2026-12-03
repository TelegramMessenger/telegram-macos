import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import textwrap
import runpy

REVISION = "8c4109ea0"
DEFERRED_REVISION = "ec3719164"
ROOT = Path(__file__).resolve().parents[3]
LAB = Path(__file__).resolve().parent


def source(path):
    return subprocess.check_output(["git", "show", f"{REVISION}:{path}"], cwd=ROOT, text=True)


def deferred_source(path):
    return subprocess.check_output(["git", "show", f"{DEFERRED_REVISION}:{path}"], cwd=ROOT, text=True)


def between(text, start, end):
    return text[text.index(start):text.index(end, text.index(start))]


def prepare(output):
    destination = output / "lab-package"
    destination.mkdir(parents=True, exist_ok=True)
    shutil.copytree(LAB / "Sources", destination / "Sources", dirs_exist_ok=True)
    shutil.copytree(LAB / "Fixtures", output / "fixtures", dirs_exist_ok=True)
    model_path = "Resources/data/ocr_nn.bin"
    model = subprocess.check_output(["git", "show", f"{REVISION}:{model_path}"], cwd=ROOT)
    (output / "fixtures/ocr_nn.bin").write_bytes(model)
    package_path = json.dumps(str(ROOT / "packages/DocumentXPC"))
    phone_path = json.dumps(str(ROOT / "submodules/telegram-ios/submodules/libphonenumber"))
    svg_path = json.dumps(str(ROOT / "packages/Svg"))
    ocr_path = json.dumps(str(ROOT / "packages/OCR"))
    signal_path = json.dumps(str(ROOT / "submodules/telegram-ios/submodules/SSignalKit"))
    mrz_path = json.dumps(str(ROOT / "packages/TGPassportMRZ"))
    (destination / "Package.swift").write_text('''// swift-tools-version:5.5
import PackageDescription
let package = Package(
    name: "DocsLab",
    platforms: [.macOS(.v10_15)],
    dependencies: [.package(path: PACKAGE_PATH), .package(path: PHONE_PATH), .package(path: OCR_PATH), .package(path: MRZ_PATH), .package(path: SIGNAL_PATH), .package(path: SVG_PATH)],
    targets: [
        .executableTarget(name: "DocsLab", dependencies: [.product(name: "DocumentXPC", package: "DocumentXPC"), .product(name: "libphonenumber", package: "libphonenumber"), .product(name: "OCR", package: "OCR"), .product(name: "TGPassportMRZ", package: "TGPassportMRZ"), .product(name: "SwiftSignalKit", package: "SSignalKit"), .product(name: "Svg", package: "Svg")]),
        .executableTarget(name: "DocsLabStages", dependencies: [.product(name: "DocumentServer", package: "DocumentXPC"), .product(name: "DocumentXPC", package: "DocumentXPC")]),
        .executableTarget(name: "DocsLabService", dependencies: [.product(name: "DocumentServer", package: "DocumentXPC")])
    ]
)
'''.replace("PACKAGE_PATH", package_path).replace("PHONE_PATH", phone_path).replace("OCR_PATH", ocr_path).replace("MRZ_PATH", mrz_path).replace("SIGNAL_PATH", signal_path).replace("SVG_PATH", svg_path))
    vision_path = "packages/TextRecognizing/Sources/TextRecognizing/TextRecognizing.swift"
    paste_path = "packages/ChatUI/Sources/ChatUI/ChatInputView.swift"
    html_path = "Telegram-Mac/updater/AppUpdateViewController.swift"
    pdf_path = "Telegram-Mac/app/MediaEncryptionLab.swift"
    pdf_paste_path = "packages/ChatUI/Sources/ChatUI/InputPasteboardParser.swift"
    phone_source_path = "packages/PhoneNumberUtils/Sources/PhoneNumberUtils/PhoneNumberUtils.swift"
    contact_source_path = "packages/ChatUI/Sources/ChatUI/ChatContactRowItem.swift"
    passport_path = "packages/PassportUI/Sources/PassportUI/PassportController.swift"
    markdown_path = "packages/InstantPageUI/Sources/InstantPageUI/MarkdownInstantPage.swift"
    avatar_path = "packages/AvatarEditorUI/Sources/AvatarEditorUI/EditImageModalController.swift"
    wallet_path = "packages/WalletUI/Sources/WalletUI/WalletAppIcon.swift"
    group_path = "packages/PeerInfoUI/Sources/PeerInfoUI/GroupInfoEntries.swift"
    story_path = "packages/WebAppUI/Sources/WebAppUI/WebpageModalController.swift"
    favicon_path = "packages/WebAppUI/Sources/WebAppUI/WebsiteController.swift"
    native_paths = ["packages/OCR/Sources/ocr.mm", "packages/OCR/Sources/genann.c", "packages/OCR/Sources/genann.h", "packages/OCR/Sources/fast-edge.cpp", "packages/OCR/Sources/fast-edge.h", "packages/OCR/PublicHeaders/ocr/ocr.h", "packages/TGPassportMRZ/Sources/TGPassportMRZ/TGPassportMRZ.m", "packages/TGPassportMRZ/Sources/TGPassportMRZ/TGPassportMRZ.h"]
    originals = {path: source(path) for path in [vision_path, paste_path, html_path, pdf_path, pdf_paste_path, phone_source_path, contact_source_path, passport_path, markdown_path, avatar_path, favicon_path, wallet_path, group_path, story_path, *native_paths]}
    for path in native_paths:
        if (ROOT / path).read_text() != originals[path]:
            raise ValueError("Passport baseline implementation differs from pinned revision: " + path)
    vision = originals[vision_path]
    request_configuration = textwrap.dedent(between(vision, "            let request = VNRecognizeTextRequest()", "            request.progressHandler"))
    qr_configuration = textwrap.dedent(between(vision, "            let barcodeRequest = VNDetectBarcodesRequest()", "            let signal = Cache.get"))
    handler = "let requestHandler = VNImageRequestHandler(cgImage: cgImage)"
    assert handler in vision
    assert "request.progressHandler" in vision
    barcode_perform = "try? requestHandler.perform([barcodeRequest])"
    text_perform = "try requestHandler.perform([request])"
    assert barcode_perform in vision and text_perform in vision
    rich_expression = between(originals[paste_path], "(try? NSAttributedString(data: data, options:", "  {")
    html_expression = textwrap.dedent(between(originals[html_path], "            return try NSAttributedString(data: data,", "        } catch"))
    pdf_parse = "PDFDocument(data: data)"
    assert "PDFDocument(data: MediaBoxContent.read(path: path) ?? Data())" in originals[pdf_path]
    assert "page.thumbnail(of: NSMakeSize(300, 200), for: .mediaBox)" in originals[pdf_path]
    paste_image = "pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage]"
    assert paste_image in originals[pdf_paste_path]
    original_phone = between(originals[phone_source_path], "private let phoneNumberUtil", "private func removePlus").replace("formatPhoneNumber", "originalFormatPhoneNumber")
    contact_expression = "try? CNContactVCardSerialization.contacts(with: vCard)"
    assert contact_expression in originals[contact_source_path]
    passport_ocr = "recognizeMRZ(image.precomposed(), nil, model)"
    passport_parse = 'TGPassportMRZ.parseLines(string?.components(separatedBy: "\\n"))'
    assert passport_ocr in originals[passport_path] and passport_parse in originals[passport_path]
    markdown_parse = 'NSAttributedString(' + between(originals[markdown_path], 'attributedString = try NSAttributedString(', '\n    } catch {').split('NSAttributedString(', 1)[1]
    markdown_parse = markdown_parse.strip()
    markdown_parse = markdown_parse.replace('Data(preparedSource.text.utf8)', 'data').replace('fileURL.deletingLastPathComponent()', 'baseURL')
    markdown_limits = between(originals[markdown_path], "private struct MarkdownSafetyLimits {", "private let markdownSafetyLimits").replace("private struct", "struct")
    markdown_image = between(originals[markdown_path], "private func markdownResolveDataImageSource(", "private func markdownImageCaption(")
    markdown_image = markdown_image.replace("private func markdownResolveDataImageSource", "func originalMarkdownDataImage").replace("-> MarkdownResolvedImageSource", "-> (Data, PixelDimensions)?").replace("return .unsupported", "return nil").replace("return .data(data, dimensions)", "return (data, dimensions)")
    current_markdown = deferred_source(markdown_path)
    current_bytes = between(current_markdown, "private func markdownDataImageBytes(", "private func markdownResolveDataImageSource(").replace("private func markdownDataImageBytes", "func currentMarkdownDataImageBytes")
    current_bitmap = between(current_markdown, "private func markdownResolveBitmapData(", "private func markdownImageCaption(").replace("private func markdownResolveBitmapData", "func currentMarkdownResolveBitmapData").replace("MarkdownResolvedImageSource", "CurrentMarkdownImage")
    (destination / "Sources/DocsLab/CurrentMarkdown.swift").write_text("import Foundation\nimport AppKit\nimport ImageIO\nenum CurrentMarkdownImage { case data(Data, PixelDimensions), unsupported }\n" + current_bytes + current_bitmap)
    current_paste = deferred_source(pdf_paste_path)
    routing = between(current_paste, "    private class func pastedPDFImage", "    public class func canProccessPasteboard")
    routing = routing.replace("DocumentClient.shared", "client!").replace("any AccountContextProtocol", "Void")
    normal_routing = between(current_paste, "            if files.isEmpty, let type = pasteboard.availableType(from: DocumentImageImport.imageTypes)", "\n   \n        }")
    current_routing = """import AppKit
import DocumentXPC
import SwiftSignalKit

private func fileSize(_ path: String) -> Int64? {
    (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
}
private func fileSizeLimitExceed(context: Void, fileSize: Int64) -> Bool { fileSize <= Int64(DocumentLimits.maximumInputBytes) }
private final class CurrentPasteAction { func takeIfCurrent() -> Bool { true } }
private final class CurrentPasteInteraction { func captureDeferredSendAction() -> CurrentPasteAction { CurrentPasteAction() } }
private class CurrentPasteboardParser {
    static var client: DocumentClient?
    static var result: NSImage?
    static func putToTemp(image: NSImage, compress: Bool) -> Signal<String, NoError> {
        result = image
        return .single("/lab/paste-raster")
    }
ROUTING
    static func processImage(_ pasteboard: NSPasteboard, completion: @escaping (CGImage?) -> Void) -> Bool {
        let files: [URL] = []
        let chatInteraction = CurrentPasteInteraction()
        let processMedia: ([URL], NSImage?) -> Bool = { _, image in
            completion(image?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            return false
        }
NORMAL_ROUTING
    }
}
func currentPasteboardImages(_ pasteboard: NSPasteboard, client: DocumentClient, completion: @escaping (CGImage?) -> Void) -> Disposable {
    CurrentPasteboardParser.client = client
    CurrentPasteboardParser.result = nil
    return CurrentPasteboardParser.getPasteboardUrls(pasteboard, context: ()).start(next: { urls in
        completion(urls.isEmpty ? nil : CurrentPasteboardParser.result?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        CurrentPasteboardParser.result = nil
        CurrentPasteboardParser.client = nil
    })
}
func currentChatPasteImage(_ pasteboard: NSPasteboard, client: DocumentClient, completion: @escaping (CGImage?) -> Void) {
    CurrentPasteboardParser.client = client
    _ = CurrentPasteboardParser.processImage(pasteboard, completion: completion)
}
""".replace("NORMAL_ROUTING", normal_routing).replace("ROUTING", routing)
    (destination / "Sources/DocsLab/CurrentPasteboard.swift").write_text(current_routing)
    current_wallet = deferred_source(wallet_path)
    wallet_import = between(current_wallet, "        return Signal { subscriber in", "    }\n    return Signal { subscriber in").replace("DocumentImageImport()", "DocumentImageImport(client: client)")
    current_wallet_import = """import AppKit
import DocumentXPC
import SwiftSignalKit
private struct CurrentWalletData { let bytes: Data; func read() -> Data? { bytes } }
func currentWalletIcon(_ bytes: Data, client: DocumentClient, completion: @escaping (CGImage?) -> Void) -> Disposable {
    let data = CurrentWalletData(bytes: bytes)
    let signal: Signal<NSImage?, NoError> = {
WALLET_IMPORT
    }()
    return signal.start(next: { image in completion(image?.cgImage(forProposedRect: nil, context: nil, hints: nil)) })
}
""".replace("WALLET_IMPORT", wallet_import)
    (destination / "Sources/DocsLab/CurrentWallet.swift").write_text(current_wallet_import)
    original_story = between(originals[story_path], '                        var source: String?', '                        if let source, let botPeer')
    current_story = between(deferred_source(story_path), 'private func webAppStoryMedia(', 'private func webAppOrigin(')
    current_story = current_story.replace('webAppStoryMedia(_ data: Data)', 'webAppStoryMedia(_ data: Data, client: DocumentClient)').replace('DocumentImageImport()', 'DocumentImageImport(client: client)')
    story_helpers = """import AppKit
import AVFoundation
import DocumentXPC
import SwiftSignalKit
private struct StoryTempFile { let path: String }
private final class TempBox {
    static let shared = TempBox()
    func tempFile(fileName: String) -> StoryTempFile {
        StoryTempFile(path: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString + fileName).path)
    }
}
func originalStoryMedia(_ data: Data) -> String? {
ORIGINAL_STORY
    return source
}
CURRENT_STORY
func currentStoryMedia(_ data: Data, client: DocumentClient, completion: @escaping (String?) -> Void) -> Disposable {
    webAppStoryMedia(data, client: client).start(next: completion)
}
""".replace("ORIGINAL_STORY", original_story).replace("CURRENT_STORY", current_story)
    (destination / "Sources/DocsLab/Story.swift").write_text(story_helpers)
    assert "NSImage(data: value) != nil" in originals[wallet_path]
    assert "NSImage(data: data)?.precomposed()" in originals[wallet_path]
    assert "NSImage(contentsOfFile: path)" in originals[group_path]
    assert "NSImage(contentsOf: url)" in originals[avatar_path]
    assert "NSImage(data: data)" in originals[favicon_path]
    generated = '''import Cocoa
import PDFKit
import Vision
import Contacts
import libphonenumber
import OCR
import TGPassportMRZ

PHONE_IMPLEMENTATION

struct PixelDimensions { let width: Int32; let height: Int32 }
MARKDOWN_LIMITS
MARKDOWN_IMPLEMENTATION

@available(macOS 12.0, *)
func originalMarkdown(_ data: Data, baseURL: URL) -> NSAttributedString? {
    return try? MARKDOWN_PARSE
}

func originalPassport(_ image: CGImage, model: Data) -> TGPassportMRZ? {
    let string = PASSPORT_OCR
    return PASSPORT_PARSE
}

func originalContact(_ vCard: Data) -> CNContact? {
    return (CONTACT_EXPRESSION)?.first
}

func originalRichText(_ data: Data) -> NSAttributedString? {
    return RICH_EXPRESSION
}

func originalHTML(_ data: Data) -> NSAttributedString? {
    do {
HTML_EXPRESSION
    } catch {
        return nil
    }
}

func originalPDF(_ data: Data) -> NSImage? {
    guard let document = PDFDocument(data: data), let page = document.page(at: 0) else { return nil }
    return page.thumbnail(of: NSMakeSize(300, 200), for: .mediaBox)
}

func originalReceivedPDFPreview(_ data: Data) -> CGImage? {
    NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

func originalAvatarFile(_ url: URL) -> CGImage? {
    NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

func originalAvatarPicker(_ path: String) -> CGImage? {
    NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

func originalWalletIcon(_ data: Data) -> CGImage? {
    guard data.count <= 2 * 1024 * 1024, NSImage(data: data) != nil else { return nil }
    return NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

func originalPDFFavicon(_ data: Data) -> CGImage? {
    NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

func originalPDFPaste(_ pasteboard: NSPasteboard) -> CGImage? {
    guard let images = PASTE_IMAGE, let image = images.first else { return nil }
    return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

@available(macOS 10.15, *)
func originalVision(_ cgImage: CGImage) throws -> [(String, CGRect, [CGPoint], Bool)] {
    HANDLER
TEXT_CONFIGURATION
    request.progressHandler = { _, _, _ in }
QR_CONFIGURATION
    BARCODE_PERFORM
    TEXT_PERFORM
    var result: [(String, CGRect, [CGPoint], Bool)] = []
    for observation in request.results ?? [] {
        for text in observation.topCandidates(1) {
            if text.confidence > 0.25 {
                result.append((text.string, observation.boundingBox, [observation.topLeft, observation.topRight, observation.bottomLeft, observation.bottomRight], false))
            }
        }
    }
    for observation in barcodeRequest.results ?? [] {
        if let payload = observation.payloadStringValue, !payload.isEmpty {
            result.append((payload, observation.boundingBox, [observation.topLeft, observation.topRight, observation.bottomLeft, observation.bottomRight], true))
        }
    }
    return result
}
'''
    for key, value in {
        "MARKDOWN_PARSE": markdown_parse,
        "MARKDOWN_LIMITS": markdown_limits,
        "MARKDOWN_IMPLEMENTATION": markdown_image,
        "RICH_EXPRESSION": rich_expression,
        "HTML_EXPRESSION": html_expression,
        "PASTE_IMAGE": paste_image,
        "PHONE_IMPLEMENTATION": original_phone,
        "CONTACT_EXPRESSION": contact_expression,
        "PASSPORT_OCR": passport_ocr.replace("image.precomposed()", "image"),
        "PASSPORT_PARSE": passport_parse,
        "HANDLER": handler,
        "TEXT_CONFIGURATION": request_configuration,
        "QR_CONFIGURATION": qr_configuration,
        "BARCODE_PERFORM": barcode_perform,
        "TEXT_PERFORM": text_perform,
    }.items():
        generated = generated.replace(key, value)
    (destination / "Sources/DocsLab/Original.swift").write_text(generated)
    sticker_path = "packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift"
    original_sticker = source(sticker_path)
    scaled_preview = between(original_sticker, "private func fetchCachedScaledImageRepresentation(", "private func fetchCachedVideoFirstFrameRepresentation(")
    assert "if let image = NSImage(data: data)" in scaled_preview
    assert "if let image = image.cgImage(forProposedRect: nil, context: nil, hints: nil)" in scaled_preview
    originals[sticker_path] = original_sticker
    fallback = "NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil)"
    assert "convertFromWebP(data)?._cgImage ?? " + fallback in original_sticker
    current_sticker = between(deferred_source(sticker_path), "private func cachedStickerImage(", "private func fetchCachedStickerAJpegRepresentation(")
    current_sticker = current_sticker.replace("private func cachedStickerImage(_ data: Data, deliverOn threadPool: ThreadPool)", "func currentStickerImage(_ data: Data, client: DocumentClient, deliverOn threadPool: ThreadPool)").replace("DocumentClient.shared", "client")
    current_sticker = current_sticker.replace("convertFromWebP(data)?._cgImage ?? ", "")
    (destination / "Sources/DocsLab/Sticker.swift").write_text("import AppKit\nimport DocumentXPC\nimport SwiftSignalKit\nfunc originalStickerImage(_ data: Data) -> CGImage? { " + fallback + " }\n" + current_sticker)
    wallpaper_path = "packages/TelegramMediaUtils/Sources/TelegramMediaUtils/WallpaperCache.swift"
    original_wallpaper = source(wallpaper_path)
    originals[wallpaper_path] = original_wallpaper
    assert "NSImage(data: $0)" in original_wallpaper
    current_wallpaper = between(deferred_source(wallpaper_path), "func wallpaperImage(", "func wallpaperSVG(")
    current_wallpaper = current_wallpaper.replace("func wallpaperImage(_ data: Data,", "func currentWallpaperImage(_ data: Data, client: DocumentClient,").replace("DocumentClient.shared", "client")
    (destination / "Sources/DocsLab/Wallpaper.swift").write_text("import AppKit\nimport DocumentXPC\nimport SwiftSignalKit\nfunc originalWallpaperImage(_ data: Data) -> CGImage? { NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }\n" + current_wallpaper)
    svg_source_path = "packages/Svg/Sources/Svg.m"
    originals[svg_source_path] = source(svg_source_path)
    if (ROOT / svg_source_path).read_text() != originals[svg_source_path]:
        raise ValueError("SVG baseline implementation differs from pinned revision")
    assert "drawSvgImageNano(data, size, fillSlot)" in original_sticker
    assert "svgSlotsDataFromSVG(data, image.size)" in original_wallpaper
    current_svg = between(deferred_source(wallpaper_path), "func wallpaperSVG(", "private let wallpaperImageQueue")
    current_svg = current_svg.replace("func wallpaperSVG(_ data: Data,", "func currentWallpaperSVG(_ data: Data, client: DocumentClient,").replace("DocumentClient.shared", "client")
    (destination / "Sources/DocsLab/WallpaperSVG.swift").write_text("import AppKit\nimport Svg\nimport DocumentXPC\nimport SwiftSignalKit\nfunc originalWallpaperSVG(_ data: Data, size: CGSize, pattern: NSImage) -> CGImage? { drawSvgImageNano(data, size, [[\"image\": pattern, \"pattern\": NSNumber(value: true)]])?.cgImage(forProposedRect: nil, context: nil, hints: nil) }\nfunc originalWallpaperMetadata(_ data: Data, size: CGSize) -> Data? { guard let value = svgSlotsDataFromSVG(data, size) else { return nil }; return try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted]) }\n" + current_svg)
    ingress_sources, ingress_originals = runpy.run_path(str(LAB / 'ingresses.py'))['sources']()
    originals.update(ingress_originals)
    for name, content in ingress_sources.items():
        (destination / 'Sources/DocsLab' / name).write_text(content)
    provenance = {
        "revision": REVISION,
        "deferred_source_revision": DEFERRED_REVISION,
        "received_pdf_preview_baseline": "The native NSImage(data:) and cgImage(forProposedRect: nil, context: nil, hints: nil) calls are verified against the pinned received scaled-image cache function. The direct preview interval excludes its scaling/cache encoding; the complete secret-chat-scaled-pdf-photo workload includes those unchanged operations.",
        "deferred_source_role": "Historical routes are informational only and are not linked into Telegram phase 1a. Received PDF and Vision service implementations are read from the current worktree.",
        "resolved_revision": subprocess.check_output(["git", "rev-parse", REVISION], cwd=ROOT, text=True).strip(),
        "source_sha256": {path: hashlib.sha256(text.encode()).hexdigest() for path, text in originals.items()},
        "current_settings_bot_import": "packages/SettingsUI/Sources/SettingsUI/SettingsBotIcon.swift",
        "current_share_import": "TelegramShare/SESelectController.swift",
        "current_ingress_sha256": {name: hashlib.sha256(content.encode()).hexdigest() for name, content in ingress_sources.items()},
        "current_scaled_photo_adaptation": "Pinned and current complete scaled-photo functions include resource reads, initial worker delivery, raster scaling and JPEG cache writes on both sides. The signed client is injected into the production local bitmap/document helper: bitmap decoding and encoding stay on the initial worker with no added delivery tasks; only document replies return through the worker pool. A shared unencrypted media-store reader shim supplies original bytes; resource bookkeeping and cryptography are outside both paths. The shared generateImage shim uses TGUIKit default BGRA, 32-byte aligned rows, device RGB and backing scale 2 with the same direct provider ownership. Exact JPEG bytes are compared and files removed outside timing. No document parser, raster decode, encoding or parsed-result cache is substituted.",
        "current_ingress_adaptation": "Settings uses both pinned NSImage validations followed by raster access versus the production cancellable importer, with only the signed client injected; downloaded bytes and shared final row composition are outside both intervals. Share uses the complete pinned and current prepareMedia bodies, including queue delivery, read, classification and output encoding. StandaloneMedia is a plain lab value; MIME lookup uses the pinned function and bundled table. Both paths use a fixed backing scale of 2 and exclude upload/network. PDF and PNG fixtures require exact output data/MIME/filename parity. No parser is stubbed or cached. Artwork and Dock include file reads on both sides, using a common unencrypted MediaBoxContent reader shim; encryption itself is outside this standalone lab. Artwork uses the pinned read/NSImage expression and the current production import signal. Dock retains the pinned preview bestRepresentation/size and selection isValid paths; current helper rendering preserves preview size and bitmap ICNS representations. Final system icon installation and MediaPlayer publication are excluded symmetrically.",
        "current_file_preview_sha256": hashlib.sha256((ROOT / "packages/DocumentXPC/Sources/DocumentXPC/DocumentImagePreview.swift").read_bytes()).hexdigest(),
        "current_image_import_sha256": hashlib.sha256((ROOT / "packages/DocumentXPC/Sources/DocumentXPC/DocumentImageImport.swift").read_bytes()).hexdigest(),
        "vision_progress_adaptation": "Both measured paths retain a subscribed progress handler, matching automatic TextRecognizing. Baseline observer delivery is a no-op callback; isolated progress IPC and client callback delivery are timed. Cache/subscriber result publication and language detection remain excluded symmetrically.",
        "current_vision_parser_sha256": hashlib.sha256((ROOT / "packages/DocumentXPC/Sources/DocumentServer/DocumentParser.swift").read_bytes()).hexdigest(),
        "current_svg_file_adaptation": "The unchanged pinned file importer used by the avatar editor supplies the SVG baseline. The isolated side executes production file preflight, cache registration and editor image lookup. Each pair changes only mtime before timing and asserts an empty preview cache, preventing warm cache hits. Original bytes and expected raster dimensions/pixels are preserved. Picker and media option ordering are tested separately by extracting their production code.",
        "current_story_import_sha256": hashlib.sha256(story_helpers.encode()).hexdigest(),
        "current_story_adaptation": "Pinned story image classification and raw temporary-file write extracted verbatim; current production importer, raster encoding, file write and async video validation are extracted verbatim with only the signed client injected. Both timings end with the resulting path; pixel equivalence and file cleanup occur outside the intervals. TempBox supplies unique files in the lab output directory. Download and subsequent shared story UI are excluded symmetrically.",
        "current_paste_routing_sha256": hashlib.sha256(current_routing.encode()).hexdigest(),
        "current_wallet_import_sha256": hashlib.sha256(current_wallet_import.encode()).hexdigest(),
        "current_paste_adaptation": "Production image selection, bitmap decode, XPC fallback and URL routing are extracted verbatim. Account/file-size context is bounded locally; the XPC client is the signed lab instance. putToTemp captures raster pixels instead of encoding/writing a temporary PNG, which is also excluded from originalPDFPaste. SVG exercises both this route and the ordinary proccess image branch, including main-queue delivery. The ordinary branch uses an always-current owner token and captures processMedia raster output, excluding preview UI symmetrically; no parsing or rendering is stubbed.",
        "current_wallet_adaptation": "Production received-byte import Signal extracted verbatim, injecting only the signed client and already-read bytes. The pinned baseline retains native validation and image construction, then both sides rasterize the original dimensions. Network/media reads and final shared display clipping/precomposition are excluded on both sides. Avatar picker checks the pinned contentsOfFile call against the same production file importer used by the picker. PDF bytes under a PNG filename must be rejected on both paths; an additional valid PNG requires nonempty pixel parity.",
        "current_wallpaper_svg_sha256": hashlib.sha256(current_svg.encode()).hexdigest(),
        "current_wallpaper_svg_adaptation": "Unchanged Svg.m verified against pinned revision. Pattern benchmark includes the original NanoSVG render with identical raw pattern pixels and current service transport/reconstruction. Metadata benchmark includes the original metadata parse and JSON write preparation, versus isolated bounded metadata and JSON preparation. Resource reads/gzip expansion are excluded symmetrically. No result cache or prewarming is added.",
        "current_wallpaper_sha256": hashlib.sha256(current_wallpaper.encode()).hexdigest(),
        "current_wallpaper_adaptation": "Production wallpaper bitmap probe and asynchronous document fallback with the signed client injected, compared with the pinned unblurred wallpaper NSImage data importer and subsequent raster access. Both timings exclude resource reads, PNG cache encoding, blur and dark-mode composition. Extracted caller tests separately exercise safe on-disk caches, failure and cancellation. The large 12000x1000 PNG case uses the unchanged native picker baseline and production importer including file reads and raster access on both sides.",
        "current_sticker_sha256": hashlib.sha256(current_sticker.encode()).hexdigest(),
        "current_sticker_adaptation": "Pinned native fallback and production async image acquisition after the WebP decoder rejects a PDF. The PDF fixture is verified under 300KB and starts with %PDF; WebP decode is excluded symmetrically. Resource reads and shared PNG cache encoding are excluded on both sides. Bitmap probe, service round trip and safe raster reconstruction remain inside isolated timing. No parsed result is cached.",
        "generated_sha256": hashlib.sha256(generated.encode()).hexdigest(),
        "passport_fixture_sha256": hashlib.sha256((output / "fixtures/passport-specimen.png").read_bytes()).hexdigest(),
        "passport_model_sha256": hashlib.sha256(model).hexdigest(),
        "adaptation": "Original parser calls and Vision configuration extracted from the pinned tree. Subscriber/cache wrappers replaced with direct results; language detection excluded from both sides. PDF thumbnail is the existing manual MediaEncryptionLab path, with already-read Data supplied. Natural PDF import retains the original pasteboard NSImage importer on a named lab pasteboard, followed by CGImage rasterization; setup is outside both timings. PDF text extraction has no production baseline and is verified separately. Rich text comparison uses the font traits and links consumed by applyRtf; attachment presence and bytes are checked. Passport OCR and MRZ calls are extracted from the pinned controller, with the already-rasterized CGImage supplied symmetrically; model and fixture reads are outside both timings, and the unchanged native source files are checked against the pinned tree.",
    }
    (output / "baseline-provenance.json").write_text(json.dumps(provenance, indent=2) + "\n")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: prepare.py OUTPUT_DIRECTORY")
    prepare(Path(sys.argv[1]).resolve())
