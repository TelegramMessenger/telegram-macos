import AppKit
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest
@testable import ChatUI

final class ChatLoomLiveRowsTests: XCTestCase {
    private func status(_ key: Int, _ state: String, _ action: String, generation: Int = 1) -> Value {
        .record(["g": .string("scope/\(key).\(generation)"), "st": .string(state), "p": .double(0.25), "ic": .string("file"),
                 "a": .string(action), "at": .string("12 KB / 48 KB")])
    }

    private func fileRow(_ key: Int) -> Value {
        .record([
            "audio": .record([
                "kind": .string("file"), "k": .int(key), "id": .string("\(key)"), "g": .string("scope/\(key).1"),
                "cx": .int(41), "cy": .int(9), "cw": .int(170), "ch": .int(40),
                "bg": .string("#3390ecff"), "fg": .string("#ffffffff"), "cut": .bool(false),
                "thumb": .bool(false), "ts": .string(""), "top": .int(0),
                "nm": .string("name"), "nx": .int(50), "ny": .int(1), "nw": .int(90), "nh": .int(16),
                "ax": .int(50), "ay": .int(20), "gc": .string("#888888ff"),
                "fd": .list([.record(["text": .string("48 KB - Download")])]),
                "ff": .list([.record(["text": .string("48 KB - Show in Finder")])]),
                "l": .record([:])
            ]),
            "texts": .list([]), "marks": .list([]), "boxes": .list([]), "media": .list([])
        ])
    }

    private func openFileHistory(keys: [Int]) throws -> LoomView {
        var directory = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 3 { directory.deleteLastPathComponent() }
        let url = directory.appendingPathComponent("Sources/ChatUI/Loom/chat.history.list.drawn.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        let rows = Dictionary(uniqueKeysWithValues: keys.map { ($0, fileRow($0)) })
        libraries.implement("chatHistoryDrawn.presentation") { args in
            guard let key = args.first?.asInt else { return .null }
            return rows[key] ?? .null
        }
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 400, height: CGFloat(keys.count * 60)),
                            trust: .app, startsSources: false)
        view.structuralAnimation = document.meta["structuralAnimation"]?.asDouble ?? 0.2
        let structural = view.structuralAnimation
        view.structuralAnimation = 0
        view.runtime.set("rows", .list(keys.map { .record(["h": .int(60), "k": .int($0), "r": .int(1)]) }))
        view.updateNow()
        view.structuralAnimation = structural
        return view
    }

    private func motions(_ view: LoomView) -> [String] {
        var found: [String] = []
        func visit(_ layer: CALayer) {
            for key in layer.animationKeys() ?? [] {
                let path = (layer.animation(forKey: key) as? CAPropertyAnimation)?.keyPath ?? "transition"
                found.append("\(type(of: layer)).\(key).\(path)")
            }
            layer.sublayers?.forEach(visit)
        }
        view.layer.map(visit)
        return found
    }

    private func radials(_ view: LoomView) -> [Int: CALayer] {
        var result: [Int: CALayer] = [:]
        for case let row? in view.runtime.lazyForEaches.first?.lazyRows ?? [] {
            var key: Int?
            row.forEachDescendant { element in
                if key == nil, element.style.id.hasPrefix("m") { key = Int(element.style.id.dropFirst()) }
            }
            row.forEachDescendant { element in
                if element.kind == .radialProgress, let key, let layer = element.renderObject as? CALayer { result[key] = layer }
            }
        }
        return result
    }

    func testOnlyRowsWithoutAShownStateOfTheirGenerationArriveFirst() {
        let shown: Value = .record(["3": status(3, "remote", "download"), "4": status(4, "remote", "download")])
        let next: [String: Value] = ["3": status(3, "fetching", "text"), "4": status(4, "remote", "download", generation: 2), "5": status(5, "icon", "finder")]
        XCTAssertEqual(ChatLoomLiveRows.firstShown(next, shown: shown, continues: ChatLoomLiveRows.sameGeneration),
                       ["3": status(3, "remote", "download"), "4": status(4, "remote", "download", generation: 2), "5": status(5, "icon", "finder")])
        XCTAssertNil(ChatLoomLiveRows.firstShown(["3": status(3, "fetching", "text")], shown: shown, continues: ChatLoomLiveRows.sameGeneration))
        XCTAssertEqual(ChatLoomLiveRows.firstShown(["3": status(3, "remote", "download")], shown: .record([:]), continues: ChatLoomLiveRows.sameGeneration),
                       ["3": status(3, "remote", "download")])
    }

    func testAnOpenedFileRowShowsItsFirstStatusWithoutAFadeWhileALiveChangeStillFades() throws {
        let view = try openFileHistory(keys: [3, 4, 5])
        XCTAssertEqual(motions(view), [])
        XCTAssertTrue(radials(view).isEmpty)

        var live: [String: Value] = ["3": status(3, "remote", "download"), "4": status(4, "remote", "download")]
        ChatLoomLiveRows.publish(live, name: ChatLoomDrawnAudioLive.stateName, on: view, continues: ChatLoomLiveRows.sameGeneration)
        XCTAssertEqual(Set(radials(view).keys), [3, 4])
        XCTAssertEqual(motions(view), [])
        XCTAssertEqual(view.structuralAnimation, 0.2)

        live["4"] = status(4, "fetching", "text")
        live["5"] = status(5, "remote", "download")
        ChatLoomLiveRows.publish(live, name: ChatLoomDrawnAudioLive.stateName, on: view, continues: ChatLoomLiveRows.sameGeneration)
        let circles = radials(view)
        XCTAssertEqual(Set(circles.keys), [3, 4, 5])
        XCTAssertNil(try XCTUnwrap(circles[5]).animation(forKey: "appear"))
        XCTAssertEqual(try XCTUnwrap(circles[5]).opacity, 1)
        let fades = motions(view).filter { $0.hasSuffix(".opacity") }
        XCTAssertEqual(fades.count, 2, "\(fades)")
        XCTAssertTrue(fades.contains { $0.hasSuffix(".appear.opacity") }, "\(fades)")
        XCTAssertTrue(fades.contains { $0.hasSuffix(".retire.opacity") }, "\(fades)")
    }
}
