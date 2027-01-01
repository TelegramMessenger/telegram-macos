import ColorPalette
import Foundation
import LoomCore
import PlatformServices
import LoomUI

public struct InputEmojiFrame {
    public let key: String
    public let mode: String
    public let tint: String?
    public let dimensions: CGSize?
    public let registration: FrameSourceRegistration?

    public init(key: String, mode: String, tint: String? = nil,
                dimensions: CGSize? = nil, registration: FrameSourceRegistration? = nil) {
        (self.key, self.mode, self.tint, self.dimensions, self.registration) = (key, mode, tint, dimensions, registration)
    }
}

final class EditableEditorNativeMount: LoomHostedControl, LoomHostFramedControl {}

final class EditableEmojiOverlay {
    private struct Entry {
        let fileId: Int64
        let hasFile: Bool
        let color: PlatformColor?
        let theme: InputViewTheme
        let emoji: InputEmojiFrame
        var frame: CGRect
        var mediaSize: CGSize
        var sourceRect: CGRect

        func matches(_ attribute: TextInputTextCustomEmojiAttribute, theme: InputViewTheme) -> Bool {
            fileId == attribute.fileId && hasFile == (attribute.file != nil) && color == attribute.color && self.theme == theme
        }
    }

    private static let document = EditableLoom.document("input.editable.emoji") ?? Document(nodes: [Node(kind: .spacer)])

    var emojiFrameProvider: ((TextInputTextCustomEmojiAttribute, CGSize, InputViewTheme) -> InputEmojiFrame?)?

    private let page: LoomApplicationPage
    var documentView: any LoomPageView { page.platformView }
    private var entries: [String: Entry] = [:]
    private var entryOrder: [String] = []
    private var opacities: [Float] = []
    private var lastViewport: CGRect = .zero
    private var lastEmojis: [Value] = []

    var emojiFrames: [(key: String, frame: CGRect, mode: String)] {
        entryOrder.compactMap { entries[$0].map { ($0.emoji.key, $0.frame, $0.emoji.mode) } }
    }
    var emojiFileIds: [Int64] { entryOrder.compactMap { entries[$0]?.fileId } }

    func setOpacities(_ values: [Float]) {
        guard opacities != values else { return }
        opacities = values
        pushEmojis()
    }

    init(editorMount: LoomHostFramedControl) {
        page = LoomApplicationPage(id: "input.editable.emoji", document: Self.document, context: .init(theme: .light, localize: { $0 }), initialState: [:], frame: .zero,
                                   media: { element, _ in element.style.image == "editableTextKit" ? editorMount : nil }, trust: .app)
        page.startSources()
        documentView.acceptsFocus = false
        documentView.passesThroughUnpainted = true
        documentView.backgroundToken = "clear"
        documentView.clipsEditor(true)
    }

    func invalidate() {
        entryOrder.removeAll()
        pushEmojis()
        entries.removeAll()
    }

    func place(at frame: CGRect, curve: LoomCurve? = nil) {
        guard lastViewport != frame else { return }
        lastViewport = frame
        documentView.set("motion", Self.motionValue(curve))
        documentView.set("textViewport", .list([.double(frame.minX), .double(frame.minY),
                                                .double(frame.width), .double(frame.height)]))
        documentView.updateNow()
    }

    func update(emojiRects: [(CGRect, TextInputTextCustomEmojiAttribute)], theme: InputViewTheme) {
        if emojiRects.count == entryOrder.count && emojiRects.indices.allSatisfy({ index in
            guard let entry = entries[entryOrder[index]] else { return false }
            let (rect, attribute) = emojiRects[index]
            return entry.sourceRect == rect && entry.matches(attribute, theme: theme)
        }) { return }
        var nextEntries: [String: Entry] = [:]
        var nextOrder: [String] = []
        if !emojiRects.isEmpty {
            documentView.dispatch("reset")
            for start in stride(from: 0, to: emojiRects.count, by: 64) {
                let batch = emojiRects[start ..< min(start + 64, emojiRects.count)]
                let input: [Value] = batch.map { rect, attr in
                    .list([.string(String(attr.fileId)), .list([.double(rect.minX), .double(rect.minY), .double(rect.width), .double(rect.height)])])
                }
                documentView.dispatch("place", [.list(input)])
                for (index, value) in (documentView.value(of: "placements")?.asList ?? []).enumerated() where index < batch.count {
                    guard case let .record(placement) = value, let key = placement["key"]?.asString,
                          let frame = Self.rect(placement["frame"]), let size = Self.size(placement["mediaSize"]) else { continue }
                    let (sourceRect, attribute) = emojiRects[start + index]
                    let entry: Entry
                    if var existing = entries[key], existing.matches(attribute, theme: theme) {
                        existing.sourceRect = sourceRect
                        existing.frame = frame
                        existing.mediaSize = size
                        entry = existing
                    } else if let created = emojiFrameProvider?(attribute, size, theme) {
                        entry = Entry(fileId: attribute.fileId, hasFile: attribute.file != nil, color: attribute.color, theme: theme,
                                      emoji: created, frame: frame, mediaSize: size, sourceRect: sourceRect)
                    } else {
                        continue
                    }
                    nextEntries[key] = entry
                    nextOrder.append(key)
                }
            }
        }
        let oldEntries = entries
        entries = nextEntries
        entryOrder = nextOrder
        pushEmojis()
        withExtendedLifetime(oldEntries) {}
    }

    private func pushEmojis() {
        var nextValues: [Value] = []
        nextValues.reserveCapacity(entryOrder.count)
        for (index, key) in entryOrder.enumerated() {
            guard let entry = entries[key] else { continue }
            var fields: [String: Value] = [
                "id": .string(key), "k": .string(entry.emoji.key), "m": .string(entry.emoji.mode),
                "x": .double(entry.frame.minX), "y": .double(entry.frame.minY),
                "w": .double(entry.frame.width), "h": .double(entry.frame.height),
                "s": .list([.double(entry.mediaSize.width), .double(entry.mediaSize.height)]),
            ]
            if let tint = entry.emoji.tint { fields["c"] = .string(tint) }
            if let dims = entry.emoji.dimensions { fields["d"] = .list([.double(dims.width), .double(dims.height)]) }
            if index < opacities.count, opacities[index] != 1 { fields["o"] = .double(Double(opacities[index])) }
            nextValues.append(.record(fields))
        }
        guard lastEmojis != nextValues else { return }
        lastEmojis = nextValues
        documentView.dispatch("sync", [.list(nextValues)])
        documentView.updateNow()
    }

    private static func motionValue(_ curve: LoomCurve?) -> Value {
        guard let curve, curve.duration > 0 else { return .double(0) }
        switch curve.kind {
        case let .timing(name):
            return .record(["duration": .double(curve.duration), "delay": .double(curve.delay), "curve": .string(name)])
        case let .bezier(a, b, c, d):
            return .record(["duration": .double(curve.duration), "delay": .double(curve.delay), "curve": .list([.double(a), .double(b), .double(c), .double(d)])])
        case let .spring(m, k, d, sd):
            return .record(["duration": .double(curve.duration), "delay": .double(curve.delay), "mass": .double(m), "stiffness": .double(k), "damping": .double(d), "springDuration": .double(sd > 0 ? sd : curve.duration)])
        }
    }

    private static func rect(_ value: Value?) -> CGRect? {
        guard let v = value?.asList, let x = v.finiteDouble(at: 0), let y = v.finiteDouble(at: 1), let w = v.finiteDouble(at: 2), let h = v.finiteDouble(at: 3) else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private static func size(_ value: Value?) -> CGSize? {
        guard let v = value?.asList, let w = v.finiteDouble(at: 0), let h = v.finiteDouble(at: 1) else { return nil }
        return CGSize(width: w, height: h)
    }
}
