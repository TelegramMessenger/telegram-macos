import Foundation
import LoomCore
import LoomTools
@_spi(LoomTools) import LoomUI

public final class StudioFloatingBubble {
    public let session: StudioDeveloperSession
    public let view: LoomView
    public private(set) var isOpen = false
    public var onClose: (() -> Void)?
    private let screen: StudioLoomScreen
    private let hostSize = LoomLayerSlot()
    private var lastEntryCount = 0

    public init(session: StudioDeveloperSession) {
        self.session = session
        let images = StudioFileImages(directory: session.studio.environment.renderDirectory)
        let frame = CGRect(origin: .zero, size: StudioBubbleLayout.size)
        let screen = StudioLoomScreen(document: StudioPanelDocuments.floatingBubble, localize: { $0 }, images: images, frame: frame)
        self.screen = screen
        view = screen.view
        view.backgroundToken = "clear"
        view.passesThroughUnpainted = true
        view.setAccessibilityIdentifier("assistant.floatingBubble")
        view.isHidden = true
        hostSize.view.autoresizingMask = [.width, .height]
        hostSize.onResize = { [weak self] in self?.view.frame = StudioBubbleLayout.frame(in: $0) }
        view.onEmit = { [weak self] name, args in self?.trigger(name, args) }
        screen.onRefresh = { [weak self] in self?.refresh() }
        screen.follow(session)
        refresh()
    }

    public func open(in host: LoomEditorView, target: AssistantDropTarget?) {
        if let target {
            session.attachContext(target)
        }
        if view.superview !== host {
            hostSize.view.removeFromSuperview()
            hostSize.view.frame = host.bounds
            host.addSubview(hostSize.view)
            host.addSubview(view)
            view.frame = StudioBubbleLayout.frame(in: host.bounds.size)
        }
        isOpen = true
        view.isHidden = false
        refresh()
    }

    public func close() {
        isOpen = false
        view.isHidden = true
        onClose?()
    }

    public func detach() {
        session.detachContext()
        refresh()
    }

    public var promptText: String {
        if case let .string(text)? = view.runtime.value(of: "prompt") { return text }
        return ""
    }

    public func setPrompt(_ text: String) {
        view.runtime.set("prompt", .string(text))
        view.updateNow()
    }

    public func refresh() {
        let runtime = view.runtime
        runtime.set("phase", .string(session.phase.rawValue))
        runtime.set("busy", .bool(session.isBusy || session.streamer.isStreaming))
        runtime.set("status", .string(session.statusLine))
        runtime.set("model", .string(session.model.label))
        runtime.set("chipTitle", .string(session.attachedContext?.chipTitle ?? ""))
        runtime.set("chipSymbol", .string(session.attachedContext?.symbol ?? "doc.text"))
        runtime.set("entries", .list(session.entries.map(Self.value)))
        view.updateNow()
        if session.entries.count != lastEntryCount || session.isBusy {
            lastEntryCount = session.entries.count
            view.reveal(id: "end:\(session.entries.count)", animated: false, flash: false)
        }
    }

    public func trigger(_ name: String, _ args: [Value] = []) {
        let number: Int? = args.first.flatMap { if case let .int(value) = $0 { return value } else if case let .double(value) = $0 { return Int(value) } else { return nil } }
        switch name {
        case "send":
            let text = promptText
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            setPrompt("")
            session.send(text)
        case "stop":
            session.stop()
        case "undo":
            if let number { session.undo(number) }
        case "close":
            close()
        case "detach":
            return detach()
        default:
            break
        }
        refresh()
    }

    static func value(_ entry: StudioDeveloperSession.Entry) -> Value {
        .record(LoomRecord([
            "id": .int(entry.id),
            "kind": .string(entry.kind.rawValue),
            "title": .string(entry.title),
            "detail": .string(entry.detail),
            "status": .string(entry.status),
            "seq": entry.seq.map(Value.int) ?? .null,
            "items": .list(entry.items.enumerated().map { .record(["index": .int($0.offset), "text": .string($0.element.text), "done": .bool($0.element.done)]) }),
            "tests": .list(tests(entry.tests)),
            "day": .string(entry.day.map { StudioFileImages.prefix + $0 } ?? ""),
            "night": .string(entry.night.map { StudioFileImages.prefix + $0 } ?? ""),
        ]))
    }

    static func tests(_ list: [[String: Any]]) -> [Value] {
        list.enumerated().map { index, test in
            .record([
                "key": .string("\(index)"),
                "name": .string(test["name"] as? String ?? ""),
                "passed": .bool(test["passed"] as? Bool == true),
                "error": .string(test["error"] as? String ?? ""),
            ])
        }
    }
}
