import Foundation
import LoomCore
import LoomUI

public struct LoomCaptionPanelFold {
    public private(set) var target: CGRect?
    public private(set) var boxTop: CGFloat = 0
    private var generation = 0

    public var isActive: Bool { target != nil }

    public init() {}

    public mutating func begin() -> Int {
        generation += 1
        return generation
    }

    public mutating func move(to final: CGRect) {
        target = final
    }

    public func isCurrent(_ generation: Int) -> Bool {
        self.generation == generation
    }

    public mutating func cancel() -> Bool {
        generation += 1
        guard isActive else { return false }
        target = nil
        return true
    }

    public mutating func box(_ insets: (top: CGFloat, bottom: CGFloat)) -> Value {
        boxTop = insets.top
        return .record([
            "top": .double(Double(insets.top)),
            "bottom": .double(Double(insets.bottom)),
        ])
    }
}

public struct LoomCaptionPanelFades {
    public private(set) var shown = Set<Int>()
    private var generation = 0

    public init() {}

    public mutating func reset() {
        shown.removeAll()
        generation += 1
    }

    public mutating func refresh(collapsed: Set<Int>?, animated: Bool) -> Int? {
        generation += 1
        guard let collapsed else { return nil }
        guard animated else {
            shown = collapsed
            return nil
        }
        shown.formIntersection(collapsed)
        return shown == collapsed ? nil : generation
    }

    public mutating func settle(_ generation: Int, collapsed: Set<Int>) -> Bool {
        guard self.generation == generation else { return false }
        shown = collapsed
        return true
    }
}

public struct LoomCaptionPanelKeys {
    public static let sectionLimit = 512

    public private(set) var serials: [Int] = []
    private var counter = 0

    public init() {}

    public static func textId(_ serial: Int) -> String { "caption.\(serial)" }
    public static func sectionId(_ serial: Int) -> String { "captionSection.\(serial)" }

    public mutating func renew(_ count: Int) {
        serials = (0 ..< count).map { _ in
            counter += 1
            return counter
        }
    }

    public mutating func clear() {
        serials = []
    }

    public func index(textId: String) -> Int? {
        serials.firstIndex { Self.textId($0) == textId }
    }

    public func index(target: String) -> Int? {
        guard let serial = Int(target.dropFirst().prefix(while: { $0 != "." })) else { return nil }
        return serials.firstIndex(of: serial)
    }
}

extension Array where Element: LoomCaptionSection {
    public var collapsedIndices: Set<Int> {
        Set(indices.filter { self[$0].collapsed })
    }

    public var hasMenuSelection: Bool {
        contains { ($0.menuSelection?.length ?? 0) > 0 }
    }

    public func inheritMenuSelection(from previous: [Element]) {
        for (section, old) in zip(self, previous) where old.shape.blocks.isEmpty == section.shape.blocks.isEmpty {
            section.inheritMenuSelection(from: old)
        }
    }
}

extension LoomCaptionSectionLayout {
    public func target(_ id: String) -> LoomCaptionTarget? {
        dates[id].map { .date($0) } ?? links[id].map { .link($0) }
    }
}

extension LoomCaptionSection {
    private static func frameFields(_ frame: CGRect) -> LoomRecord {
        ["x": .double(Double(frame.minX)), "y": .double(Double(frame.minY)),
         "width": .double(Double(frame.width)), "height": .double(Double(frame.height))]
    }

    private func disclosureBlocks(inks: (TextViewBlockQuoteData) -> LoomRecord) -> [Value] {
        guard canDisclose else { return [] }
        return shape.blocks.map { block in
            let data = content.blockData[block.index]
            var fields = Self.frameFields(block.frame)
            for (key, ink) in inks(data) { fields[key] = ink }
            fields["header"] = data.header.map { layout in
                .record(["title": .string(layout.label.string),
                         "width": .double(Double(layout.size.width)), "height": .double(Double(layout.size.height))])
            } ?? .null
            return .record(fields)
        }
    }

    public func panelRecord(serial: Int, index: Int, text: [Value], headers: [(rect: CGRect, firstLine: NSRange)], fades: Bool, spoken: String,
                            inks: (TextViewBlockQuoteData) -> LoomRecord) -> Value {
        let fadeLineBottom = fades ? shape.lines.first?.frame.maxY : nil
        let headers: [Value] = headers.enumerated().map { headerIndex, header in
            var fields = Self.frameFields(header.rect)
            fields["index"] = .int(headerIndex)
            return .record(fields)
        }
        return .record([
            "key": .string("s\(serial)"),
            "id": .string(LoomCaptionPanelKeys.sectionId(serial)),
            "index": .int(index),
            "textId": .string(LoomCaptionPanelKeys.textId(serial)),
            "text": .list(text),
            "width": .double(Double(size.width)),
            "height": .double(Double(size.height)),
            "textWidth": .double(Double(shape.size.width)),
            "textHeight": .double(Double(shape.size.height)),
            "quote": .bool(!shape.blocks.isEmpty),
            "disclosureBlocks": .list(disclosureBlocks(inks: inks)),
            "collapsed": .bool(collapsed),
            "fadeLineBottom": fadeLineBottom.map { .double(Double($0)) } ?? .null,
            "headers": .list(headers),
            "spoken": .string(spoken),
        ])
    }
}
