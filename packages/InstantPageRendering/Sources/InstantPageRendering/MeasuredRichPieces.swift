import Foundation
import LoomCore
import LoomUI
import PlatformServices

public struct MeasuredRichPieces: RichRevealGeometry {
    public var revealCount: Int { root.count }
    public private(set) var revealBottom: CGFloat = 0, bleeds = false, topLines = 0
    public func allMedias() -> [InstantPageMedia] { media }
    public struct Text {
        public let frame: CGRect, text: InstantPageText, label: LoomCoreTextBackend.Label
        public let lines: [InstantPageTextLine], aligned: [CGRect], codeHighlight: InstantPageCodeHighlight<LoomShapedLine>?
        fileprivate init(_ value: InstantPageTextItem) {
            frame = value.frame; text = value.text; label = value.label
            lines = value.lines; aligned = lines.map(value.alignedLineFrame); codeHighlight = value.codeHighlight
        }
    }
    public struct Code {
        public let frame: CGRect, backgroundColor: PlatformColor, cornerRadius: CGFloat, text: Text
        public let headerText: String?, headerHeight: CGFloat, headerColor: PlatformColor
    }
    public struct Details {
        public let frame: CGRect, index: Int, sideInset: CGFloat, title: Text, titleFrame: CGRect, isExpanded: Bool, rtl: Bool
        public let body: Range<Int>?
    }
    public struct Table {
        public let frame: CGRect, title: Range<Int>?, titleFrame: CGRect?, contentSize: CGSize
        public let cells: [(frame: CGRect, backgroundColor: PlatformColor?, content: Range<Int>?)]
        public let horizontalLines: [CGRect], verticalLines: [CGRect], outerFrame: CGRect, outerCornerRadius: CGFloat
        public let bordered: Bool, borderColor: PlatformColor, isHorizontallyScrollable: Bool
    }
    public enum Piece {
        case text(CGRect, Text, Bool), codeBlock(Code), details(Details), table(Table)
        case divider(InstantPageColoredRect), listMarker(InstantPageV2ListMarkerItem), blockQuoteDecoration(InstantPageV2BlockQuoteDecorationItem)
        case shape(InstantPageColoredRect, CGFloat), pullQuoteMark(InstantPageV2PullQuoteMarkItem), mediaPlaceholder(InstantPageV2MediaPlaceholderItem)
        case mediaImage(InstantPageV2MediaItem), mediaMap(InstantPageV2MediaItem), mediaVideo(InstantPageV2MediaItem), buttonRow(InstantPageV2ButtonRowItem)
        case anchor, formula(InstantPageV2FormulaItem), unsupported(InstantPageV2UnsupportedItem)
    }
    public private(set) var records: [Piece] = [], root = 0 ..< 0, collapsed = Set<Int>()
    public private(set) var unsupported: [InstantPageV2UnsupportedItem] = [], slides: [Int: InstantPageV2MediaPlaceholderItem] = [:]
    public let contentSize: CGSize, lastLine: CGRect?, firstBottom: CGFloat?, costs: InstantPageV2RevealCostMap?
    private var media: [InstantPageMedia] = []
    public static let empty = MeasuredRichPieces(.init(contentSize: .zero, items: []))

    public init(_ layout: InstantPageV2Layout) {
        contentSize = layout.contentSize; lastLine = lastTextLineFrameV2IfLastItemIsText(in: layout)
        firstBottom = layout.items.first?.frame.maxY; costs = layout.streamCosts
        root = append(layout, top: true)
    }

    private mutating func append(_ layout: InstantPageV2Layout, top: Bool = false) -> Range<Int> {
        var level: [Piece] = []
        level.reserveCapacity(layout.items.count)
        for item in layout.items {
            if top {
                let frame = item.frame
                bleeds = bleeds || frame.minX < -0.5
                revealBottom = max(revealBottom, frame.maxY)
                topLines += item.text?.textItem.lines.count ?? 0
            }
            switch item {
            case let .text(v): level.append(.text(v.frame, Text(v.textItem), v.isThinking))
            case let .codeBlock(v): level.append(.codeBlock(.init(frame: v.frame, backgroundColor: v.backgroundColor, cornerRadius: v.cornerRadius,
                text: Text(v.textItem), headerText: v.headerText, headerHeight: v.headerHeight, headerColor: v.headerColor)))
            case let .details(v):
                if !v.isExpanded { collapsed.insert(v.index) }
                level.append(.details(.init(frame: v.frame, index: v.index, sideInset: v.sideInset, title: Text(v.titleTextItem), titleFrame: v.titleFrame,
                    isExpanded: v.isExpanded, rtl: v.rtl, body: v.innerLayout.map { append($0) })))
            case let .table(v):
                let title = v.titleSubLayout.map { append($0) }
                let cells = v.cells.map { ($0.frame, $0.backgroundColor, $0.subLayout.map { append($0) }) }
                level.append(.table(.init(frame: v.frame, title: title, titleFrame: v.titleFrame, contentSize: v.contentSize, cells: cells,
                    horizontalLines: v.horizontalLines, verticalLines: v.verticalLines, outerFrame: v.outerFrame, outerCornerRadius: v.outerCornerRadius,
                    bordered: v.bordered, borderColor: v.borderColor, isHorizontallyScrollable: v.isHorizontallyScrollable)))
            case let .blockQuoteDecoration(v):
                if let d = v.disclosure, !d.isExpanded { collapsed.insert(d.index) }
                level.append(.blockQuoteDecoration(v))
            case let .mediaPlaceholder(v):
                media += v.slideshowMedias
                if let first = v.slideshowMedias.first { slides[first.index] = v }
                level.append(.mediaPlaceholder(v))
            case let .divider(v): level.append(.divider(v))
            case let .listMarker(v): level.append(.listMarker(v))
            case let .shape(v, radius): level.append(.shape(v, radius))
            case let .pullQuoteMark(v): level.append(.pullQuoteMark(v))
            case let .mediaImage(v): media.append(v.media); level.append(.mediaImage(v))
            case let .mediaMap(v): media.append(v.media); level.append(.mediaMap(v))
            case let .mediaVideo(v): media.append(v.media); level.append(.mediaVideo(v))
            case let .buttonRow(v): level.append(.buttonRow(v))
            case .anchor: level.append(.anchor)
            case let .formula(v): level.append(.formula(v))
            case let .unsupported(v):
                if top { unsupported.append(v) }
                level.append(.unsupported(v))
            }
        }
        let start = records.count
        if start == 0 { records = level } else { records += level }
        return start ..< records.count
    }
}
