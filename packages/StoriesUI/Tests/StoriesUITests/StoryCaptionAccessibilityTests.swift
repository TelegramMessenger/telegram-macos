import AppKit
import LoomCore
import LoomUI
import ChatCore
import ChatModeTypes
import TelegramCore
import InputView
import LoomAppKit; import Colors; import TelegramTheme
import LoomTelegram
import LoomCompiler
import InputTextView
import XCTest
@testable import StoriesUI

final class StoryCaptionAccessibilityTests: XCTestCase {
    private static func elements(_ children: [Any]?) -> [NSAccessibilityElement] {
        let elements = (children ?? []).compactMap { $0 as? NSAccessibilityElement }
        return elements + elements.flatMap { Self.elements($0.accessibilityChildren()) }
    }

    func testTheChromeCaptionPublishesItsTextAndOpensTheCurrentLinks() throws {
        _ = NSApplication.shared
        StoriesTestTheme.install()
        let accessibilityEnabled = Platform.accessibilityTreeEnabled
        Platform.accessibilityTreeEnabled = true
        defer { Platform.accessibilityTreeEnabled = accessibilityEnabled }

        let package = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = package.appendingPathComponent("Sources/StoriesUI/Loom/stories.viewer.chrome.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
        let registry = LoomHostText(limit: 2)
        let libraries = LoomLibraries([])
        var context = LoomUIContext(theme: .dark, localize: { localizedString($0) })
        context.libraries = libraries
        let frame = NSRect(x: 0, y: 0, width: 360, height: 640)
        let view = LoomView(document: document, context: context, frame: frame, trust: .app, hostTextRegistry: registry)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil; window.close() }
        var emitted: [(String, [Value])] = []
        view.onEmit = { emitted.append(($0, $1)) }

        let value = try XCTUnwrap(ChatTextSpans(message: "Subscribe to Premium", entities: [
            .init(range: 0 ..< 9, type: .Bold), .init(range: 13 ..< 20, type: .TextUrl(url: "https://telegram.org"))
        ], fontSize: 13, color: .white, linkColor: .white, codeColor: .white, underlineLinks: true, link: { _, _ in "premium" }))
        let content = LoomCaptionContent(value.captionSpans())
        XCTAssertTrue(content.runs.contains { $0.underline && $0.range.location == 13 })
        let copy = try XCTUnwrap(value.copy(NSRange(location: 3, length: 17), trims: false, linkURL: { _ in nil }))
        XCTAssertEqual(copy.text, "scribe to Premium")
        XCTAssertEqual(copy.attributes, [.bold(0 ..< 6), .url(10 ..< 17, "https://telegram.org")])
        let shape = content.measure(width: 340, lineLimit: 2)
        let surface = LoomCaptionSurface(content: content, shape: shape, presentation: LoomCaptionSurface.Presentation())
        let hosted = try XCTUnwrap(surface.hosted)
        let layout = try XCTUnwrap(LoomHostTextLayout(lines: hosted.lines, origins: hosted.origins, size: hosted.size, lineHeight: hosted.lineHeight,
                                        string: content.shaped.string, paletteIdentity: 0, supported: true, links: content.hitLinks, fills: hosted.fills,
                                        spoilers: [], spoilerColor: NSColor.white.cgColor, emojis: [], decoration: hosted.decoration,
                                        inlineMediaTint: NSColor.white.cgColor, onSpoilerReveal: {}))
        libraries.linkValue = { $0 == "0" ? content.links.first?.value : nil }
        view.nativeParagraphText = content.shaped
        let span = LoomHostText.span(id: "caption", generation: registry.register("caption", layout.withPaletteIdentity(view.theme.identity)), text: content.text)
        XCTAssertTrue(view.runtime.handle("setCaption", [.record([
            "on": .bool(true), "revealed": .bool(false), "animated": .bool(false), "overflows": .bool(false),
            "serial": .int(1), "appear": .bool(false), "textW": .double(Double(shape.size.width)), "textH": .double(Double(shape.size.height)),
            "text": .list([span]), "more": .null, "headers": .list([]), "spoken": .string("Subscribe to Premium"),
        ]), .double(360)]))
        view.updateNow()

        let elements = Self.elements(view.accessibilityChildren())
        XCTAssertTrue(elements.contains { $0.accessibilityRole() == .staticText && ($0.accessibilityValue() as? String) == "Subscribe to Premium" })
        let link = try XCTUnwrap(elements.first { $0.accessibilityRole() == .link })
        XCTAssertEqual(link.accessibilityLabel(), "Premium")
        XCTAssertTrue(link.accessibilityPerformPress())
        XCTAssertEqual(emitted.filter { $0.0 == "captionLink" }.map { $0.1.first?.asString }, ["0"])
        let text = try XCTUnwrap(view.element(id: "captionText"))
        XCTAssertEqual(view.rect(of: text).minX, 8)
        XCTAssertEqual(view.rect(of: text).width, shape.size.width + 4)
    }
}
