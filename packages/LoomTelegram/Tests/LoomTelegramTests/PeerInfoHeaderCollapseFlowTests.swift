import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomUI
import LoomTelegram

final class PeerInfoHeaderCollapseFlowTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(40, maxWidth), height: 16)
        }

        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    static let behaviors = [
        "While the profile header collapses into the navigation title, the rating shield beside the status line shrinks and fades continuously with the scroll offset, never growing back on the way up and never popping",
        "The shield keeps its right edge 3 pt before the status text (scaled with it), stays vertically centred on the status row and is gone once the title is pinned",
        "Scrolling back restores the shield at full size and opacity at the same offsets",
    ]

    private let navigation = CGRect(x: 0, y: 0, width: 400, height: 52)
    private let nameY: Double = 210
    private let statusY: Double = 234

    private func identity(scroll: Double) -> Value {
        func text(_ string: String, w: Double, h: Double) -> Value {
            .record(["spans": .list([.record(["text": .string(string)])]), "label": .string(string), "w": .double(w), "h": .double(h)])
        }
        return .record([
            "top": .double(-scroll), "cx": 200, "nameY": .double(nameY), "statusY": .double(statusY), "scale": 2,
            "inlineNameW": 90, "inlineNameH": 24, "inlineStatusH": 16,
            "navY": .double(navigation.minY), "navH": .double(navigation.height), "navTitleH": 17,
            "hugeFont": 20, "titleFont": 15,
            "name": text("Alice", w: 60, h: 24), "status": text("online", w: 44, h: 16),
            "leftW": 0, "leftH": 0, "rightW": 0, "rightH": 0, "rightArt": .null,
            "ratingW": 34, "ratingH": 20, "show": .null, "topicTap": .bool(false), "selectStatus": .bool(true),
            "subtitleAlpha": 1, "subtitleOffset": 0, "slide": .null,
        ])
    }

    private func runtime() throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let folder = root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom")
        let source = """
        import "./peer.info.header.loom"
        state d = nil
        ZStack(alignment: .topLeading) {
            if d != nil {
                HeaderIdentity(d: d, width: 400, height: 600)
            }
        }.frame(width: 400, height: 600)
        """
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                               modules: LoomModules.fileResolver(root: folder)).encoded())
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func layout(_ runtime: LoomRuntime, scroll: Double) {
        runtime.set("d", identity(scroll: scroll))
        _ = runtime.flush()
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 400, height: 600))
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    private func docFrame(_ element: Element) -> CGRect {
        var frame = element.frame
        var parent = element.parent
        while let current = parent {
            frame.origin.x += current.frame.minX
            frame.origin.y += current.frame.minY
            parent = current.parent
        }
        return frame
    }

    private struct Shield: Equatable {
        let opacity: Double
        let width: Double
        let height: Double
    }

    private func shield(_ runtime: LoomRuntime, scroll: Double) throws -> Shield? {
        layout(runtime, scroll: scroll)
        guard let badge = element(runtime, "peerHeader:identity:rating") else { return nil }
        let status = try XCTUnwrap(element(runtime, "peerHeader:identity:status"))
        let frame = docFrame(badge)
        let text = docFrame(status)
        let fraction = frame.width / 34
        XCTAssertEqual(frame.height, 20 * fraction, accuracy: 0.51, Self.behaviors[1])
        XCTAssertEqual(frame.maxX + 3 * fraction, text.minX + 2, accuracy: 0.51, Self.behaviors[1])
        return Shield(opacity: Double(badge.style.opacity), width: Double(frame.width), height: Double(frame.height))
    }

    func testRatingShieldFadesAndShrinksContinuouslyWithTheCollapse() throws {
        let runtime = try runtime()
        let offsets = stride(from: 0.0, through: 240.0, by: 6.0).map { $0 }
        var down: [Shield?] = []
        for offset in offsets {
            down.append(try shield(runtime, scroll: offset))
        }
        XCTAssertEqual(down.first??.opacity, 1, Self.behaviors[0])
        XCTAssertEqual(down.first??.width, 34, Self.behaviors[0])
        XCTAssertNil(down.last ?? nil, Self.behaviors[1])
        let partial = down.compactMap { $0 }.filter { $0.opacity > 0 && $0.opacity < 1 }
        XCTAssertGreaterThanOrEqual(partial.count, 4, Self.behaviors[0])
        for value in partial {
            XCTAssertEqual(value.width, 34 * value.opacity, accuracy: 0.51, Self.behaviors[0])
        }
        var previous = Shield(opacity: 1, width: 34, height: 20)
        for value in down {
            let current = value ?? Shield(opacity: 0, width: 0, height: 0)
            XCTAssertLessThanOrEqual(current.opacity, previous.opacity + 1e-9, Self.behaviors[0])
            XCTAssertLessThanOrEqual(current.width, previous.width + 1e-9, Self.behaviors[0])
            XCTAssertLessThan(previous.opacity - current.opacity, 0.3, Self.behaviors[0])
            previous = current
        }
        var up: [Shield?] = []
        for offset in offsets.reversed() {
            up.append(try shield(runtime, scroll: offset))
        }
        XCTAssertEqual(up.reversed(), down, Self.behaviors[2])
    }
}
