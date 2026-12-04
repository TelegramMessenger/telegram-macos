import AppKit
import Foundation
import LoomCore
@_spi(LoomTools) import LoomUI

public final class StudioFloatingBubble {
    public let session: StudioDeveloperSession
    public let view: LoomView
    public private(set) var isOpen = false
    public var onClose: (() -> Void)?
    public var onDetach: (() -> Void)?
    private let screen: StudioLoomScreen
    private let images: StudioFileImages
    private var lastEntryCount = 0
    private var constraints: [NSLayoutConstraint] = []

    static let cardSize = NSSize(width: 376, height: 488)
    static let margin: CGFloat = 32

    public init(session: StudioDeveloperSession) {
        self.session = session
        let images = StudioFileImages(directory: session.studio.environment.renderDirectory)
        self.images = images
        let frame = NSRect(x: 0, y: 0, width: Self.cardSize.width + 2 * Self.margin, height: Self.cardSize.height + 2 * Self.margin)
        let screen = StudioLoomScreen(document: StudioPanelDocuments.floatingBubble, localize: { $0 }, images: images, frame: frame)
        self.screen = screen
        view = screen.view
        view.backgroundToken = "clear"
        view.passesThroughUnpainted = true
        view.setAccessibilityIdentifier("assistant.floatingBubble")
        view.isHidden = true
        view.onEmit = { [weak self] name, args in self?.handle(name, args) }
        screen.onRefresh = { [weak self] in self?.refresh() }
        screen.follow(session)
        refresh()
    }

    public func setTheme(dark: Bool) {
        screen.setTheme(dark: dark)
    }

    public func open(in host: NSView, target: AssistantDropTarget?) {
        if let target {
            session.attachContext(target)
        }
        if view.superview !== host {
            view.removeFromSuperview()
            view.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(view)
            let margin = Self.margin
            constraints = [
                view.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: margin - 16),
                view.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: margin - 42),
                view.widthAnchor.constraint(equalToConstant: Self.cardSize.width + 2 * margin),
                view.heightAnchor.constraint(lessThanOrEqualTo: host.heightAnchor, constant: 2 * margin - 110),
                view.heightAnchor.constraint(equalToConstant: Self.cardSize.height + 2 * margin),
            ]
            constraints.last?.priority = .defaultHigh
            NSLayoutConstraint.activate(constraints)
        }
        isOpen = true
        view.isHidden = false
        refresh()
        host.layoutSubtreeIfNeeded()
    }

    public func close() {
        isOpen = false
        view.isHidden = true
        onClose?()
    }

    public func detach() {
        session.detachContext()
        refresh()
        onDetach?()
    }

    public var promptText: String {
        if case let .string(text)? = view.runtime.value(of: "prompt") { return text }
        return ""
    }

    public var chipTitle: String {
        session.attachedContext?.chipTitle ?? ""
    }

    public func setPrompt(_ text: String) {
        view.runtime.set("prompt", .string(text))
        view.updateNow()
    }

    public func send(_ text: String) {
        setPrompt(text)
        handle("send", [])
    }

    public func trigger(_ name: String, _ args: [Value] = []) {
        handle(name, args)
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

    private func handle(_ name: String, _ args: [Value]) {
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
            detach()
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
            "seq": .int(entry.seq ?? 0),
            "undoable": .bool(entry.kind == .tool && entry.seq != nil && entry.status == "ok"),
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
                "file": .string(test["file"] as? String ?? ""),
                "line": .int(test["line"] as? Int ?? 0),
            ])
        }
    }
}
