import Foundation
import LoomCore
import LoomUI

public enum LoomCaptionTarget {
    case date(TextViewFormattedDateData)
    case link(LoomCaptionContent.Link)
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

    public func panelRecord(serial: Int, index: Int, text: [Value], headers: [(rect: CGRect, firstLine: NSRange)], spoken: String,
                            inks: (TextViewBlockQuoteData) -> LoomRecord) -> Value {
        let fadeLineBottom = collapsed ? shape.lines.first?.frame.maxY : nil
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
