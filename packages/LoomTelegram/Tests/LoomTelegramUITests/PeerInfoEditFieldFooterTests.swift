import AppKit
import XCTest
import LoomCore
import LoomTelegram
@testable import LoomUI
import LoomCompiler

final class PeerInfoEditFieldFooterTests: XCTestCase {
    func testBundledEditCardsUseTheRegisteredFooterAcrossWidths() throws {
        _ = NSApplication.shared
        let packages = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = packages.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.page.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram), limits: .bundled)
        let samples: [(kind: String, text: String, fields: [String], top: CGFloat, bottom: CGFloat)] = [
            ("info", "You can provide an optional description for your group.", ["title", "about"], 5, 0),
            ("notes", "only visible to you", ["note"], 9, 2),
        ]
        for sample in samples {
            let registry = LoomHostText(limit: 1)
            var context = LoomUIContext(theme: .light) { $0 }
            context.libraries = LoomTelegramLibraries.registry()
            let initialFrame = CGRect(x: 0, y: 0, width: 380, height: 500)
            let view = LoomView(document: document, context: context, frame: initialFrame, trust: .app,
                                startsSources: false, rendersInitially: false, hostTextRegistry: registry)
            let window = NSWindow(contentRect: initialFrame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = view
            view.shapesOffMain = false
            let source = NSAttributedString(string: sample.text, attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.black])
            let fields: [Value] = sample.fields.map { .record(["id": .string($0), "placeholder": "", "text": "", "limit": 255]) }
            for width: CGFloat in [180, 380, 674, 180] {
                let layout = try XCTUnwrap(TextSystem.shapeAttributedText(source, maxWidth: width - 14, alignment: .natural))
                let generation = registry.register("fixture", layout.withFixedColors())
                let spans: [Value] = [.record(["text": .string(sample.text), "host": "fixture", "gen": .int(Int(generation))])]
                let height = layout.size.height + sample.top + sample.bottom
                let footer: Value = .record([
                    "id": "a0", "kind": "footer", "index": 0, "spans": .list(spans), "exposesLinks": false,
                    "textX": 14, "textY": .double(sample.top), "textWidth": .double(layout.size.width),
                    "textHeight": .double(layout.size.height), "height": .double(height),
                ])
                let card: Value = .record(["id": 1, "kind": .string(sample.kind), "fields": .list(fields), "gapHeight": 16, "footerRow": footer])
                view.setFrameSize(CGSize(width: width, height: initialFrame.height))
                let edit: Value = .record(["session": 1, "cards": .list([card]), "fill": "clear", "fieldBackground": "clear",
                                           "key": "", "width": .double(width), "coloured": false, "cardFill": "#00000000"])
                view.runtime.set("rows", .list([.record(["id": 1, "media": "peerinfo-row:1", "height": 2_000, "x": 0, "edit": edit])]))
                view.updateNow()
                let row = try XCTUnwrap(view.element(id: "a0"))
                let label = try XCTUnwrap(view.element(id: "footerText:a0"))
                let box = try XCTUnwrap(label.textLayout as? TextBox)
                XCTAssertNotNil(box.key.host)
                XCTAssertEqual(box.size, layout.size)
                XCTAssertEqual(box.string as String, sample.text)
                XCTAssertEqual(view.rect(of: row).height, height)
                XCTAssertEqual(view.rect(of: label).minY - view.rect(of: row).minY, sample.top)
                XCTAssertFalse(label.style.selectable)
            }
        }
    }
}
