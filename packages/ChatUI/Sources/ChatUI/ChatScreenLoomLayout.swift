import Foundation
import LoomCore
import LoomUI
import LoomTelegram
import InputDataUI

struct ChatScreenFacts: LoomEncodableRecord {
    var w, h, windowHeight, shadowX, shadowWidth: CGFloat
    var tolerance, overflow, barHeight, headerHeight, inset, pinHeight, minimumSearch: CGFloat
    var inputHeight, chipsHeight, selectorHeight: CGFloat
    var inline, pinned: [CGFloat]?
    var themeSelector, hasHistory, vertical, pinInline, search: Bool
    var composer, selecting, assistant, recording, blur, serviceBlur: Bool
    var scrollerBadge, mentions, reactions, pollVotes: Int32
}

extension LoomRecord {
    func rect(_ key: String) -> NSRect? { ChatScreenLoomLayout.rect(self[key]) }
    func number(_ key: String) -> CGFloat { CGFloat(self[key]?.asFiniteDouble ?? 0) }
    func flag(_ key: String) -> Bool { self[key]?.isTruthy == true }
}

final class ChatScreenLoomLayout: LoomRuntimeDelegate {
    static func point(_ value: Value?) -> NSPoint? {
        guard let v = value?.asList, v.count == 2, let x = v[0].asFiniteDouble, let y = v[1].asFiniteDouble else { return nil }
        return NSPoint(x: x, y: y)
    }

    static func rectValue(_ rect: NSRect) -> Value {
        .list([.double(Double(rect.minX)), .double(Double(rect.minY)), .double(Double(rect.width)), .double(Double(rect.height))])
    }

    static func rect(_ value: Value?) -> NSRect? {
        guard let v = value?.asList, v.count == 4, let x = v[0].asDouble, let y = v[1].asDouble,
              let w = v[2].asDouble, let h = v[3].asDouble, x.isFinite, y.isFinite, w.isFinite, h.isFinite else { return nil }
        return NSRect(x: x, y: y, width: w, height: h)
    }

    private weak var view: LoomView?
    private let standalone: LoomRuntime?
    private var result: LoomRecord?

    private static let presentationDocument: Document? = {
        let bundle = Bundle.module
        let bundled = bundle.resourceURL.flatMap { try? Data(contentsOf: $0.appendingPathComponent("Loom/chat.screen.loomb")) }
        let data = bundled ?? bundle.url(forResource: "chat.screen", withExtension: "loomb", subdirectory: "Loom").flatMap { try? Data(contentsOf: $0) }
        if let data, let document = try? Document(data: data, limits: .bundled) { return document }
        guard let source = LoomScreenSource.bundled(id: "chat.screen", bundle: bundle).bundledSource else { return nil }
        return try? LoomScreenSource.source(source).document()
    }()

    static func presentation(_ name: String, _ facts: [String: Value]) -> LoomRecord? {
        let storage = Thread.current.threadDictionary
        let key = "ChatUI.ScreenPresentation"
        let planner: ChatScreenLoomLayout
        if let existing = storage[key] as? ChatScreenLoomLayout {
            planner = existing
        } else {
            guard let document = presentationDocument, let layout = ChatScreenLoomLayout(standaloneDocument: document) else { return nil }
            planner = layout
            storage[key] = planner
        }
        return planner.request(name, [.record(LoomRecord(facts))])
    }

    init?(view: LoomView? = nil, standaloneDocument: Document? = nil) {
        self.view = view
        if let view {
            standalone = nil
            let forward = view.onEmit
            view.onEmit = { [weak self] name, args in
                if name == "screenResult" { self?.receive(name, args) } else { forward?(name, args) }
            }
        } else {
            guard let document = standaloneDocument ?? (try? LoomScreenSource.bundled(id: "chat.screen", bundle: .module).bundledDocument()) else { return nil }
            standalone = LoomRuntime(document: document, trust: .app)
            standalone?.delegate = self
        }
    }

    private func receive(_ name: String, _ args: [Value]) {
        if name == "screenResult", case let .record(record)? = args.first {
            result = record
        }
    }

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        receive(name, args)
    }

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    func loomRuntimeWillScheduleActions(_ _: LoomRuntime) {}

    func request(_ name: String, _ arguments: [Value]) -> LoomRecord? {
        defer { result = nil }
        guard let runtime = view?.runtime ?? standalone, runtime.handle(name, arguments) else { return nil }
        return result
    }

    func accessory(field: NSRect, height: CGFloat, chips: Bool) -> NSRect {
        let plan = request("accessory", [Self.rectValue(field), .double(Double(height)), .bool(chips)])
        return Self.rect(plan?["frame"]) ?? .zero
    }

    func dictation(field: NSRect, anchor: CGFloat, size: NSSize, scale: CGFloat, attached: Bool) -> NSRect {
        let plan = request("dictation", [
            Self.rectValue(field), .double(Double(anchor)), .double(Double(size.width)),
            .double(Double(size.height)), .double(Double(scale)), .bool(attached)
        ])
        return Self.rect(plan?["frame"]) ?? .zero
    }
}
