import Foundation
import LoomCore
import LoomUI
import PlatformServices
@testable import RichTextEditorViews
import RichTextEditorCore
import XCTest

final class FakePasteboard: TextPasteboard {
    var string: String? { didSet { richFragment = nil } }
    var richFragment: Data?
    var hasStrings: Bool { !(string ?? "").isEmpty }
    func write(_ string: String, richFragment: Data?) { (self.string, self.richFragment) = (string, richFragment) }
}

func cell(_ id: String, _ text: String) -> Cell {
    Cell(id: BlockID(id), blocks: [.paragraph(ParagraphBlock(id: BlockID(id + "p"), runs: [TextRun(text: text)]))])
}

private var retainedTestWindows: [TestWindow] = []

@discardableResult
func showInWindow(_ view: TestHostView) -> TestWindow {
    let window = makeTestWindow()
    guard let content = window.contentView else { preconditionFailure("The window has no content") }
    content.addSubview(view)
    view.frame = content.bounds
    window.makeFirstResponder(view)
    return window
}

@available(macOS 12, *)
func makeCanvas(_ blocks: [Block], width: CGFloat = 320, height: CGFloat = 600, host: Bool = false) -> DocumentCanvasSession {
    makeCanvas(blocks.map { .core($0) }, width: width, height: height, host: host)
}

@available(macOS 12, *)
func makeCanvas(_ blocks: [CanvasModelBlock], width: CGFloat = 320, height: CGFloat = 600, host: Bool = false) -> DocumentCanvasSession {
    prepareTestPlatform()
    let v = DocumentCanvasSession()
    v.setModelBlocks(blocks, width: width)
    v.frame = CGRect(x: 0, y: 0, width: width, height: height)
    if host { retainedTestWindows.append(showInWindow(v.view)) }
    v.layoutSubtreeIfNeeded()
    return v
}

@available(macOS 12, *)
func canvas(_ texts: [String], height: CGFloat = 300) -> DocumentCanvasSession {
    makeCanvas(texts.enumerated().map { para("p\($0.offset)", $0.element) }, width: 300, height: height)
}

func tableBlock(_ rows: [Cell]..., header: Bool = false, id: String = "t", compact: Bool = false, bordered: Bool = true) -> Block {
    .table(TableBlock(id: BlockID(id), columns: rows[0].map { _ in ColumnSpec(width: 120) },
                      rows: rows.enumerated().map { Row(id: BlockID("r\($0.offset)"), isHeader: header && $0.offset == 0, cells: $0.element) },
                      compact: compact, bordered: bordered))
}

func sampleTable(_ id: String = "t", twoRows: Bool = false) -> Block {
    let first = [cell("a", "Alpha"), cell("b", "Beta")]
    return twoRows ? tableBlock(first, [cell("c", "Gamma"), cell("d", "Delta")], id: id) : tableBlock(first, id: id)
}

@available(macOS 12, *)
func canvasWithTable(_ table: Block = sampleTable(), height: CGFloat = 600) -> DocumentCanvasSession {
    makeCanvas([para("top", "Top"), table, para("bot", "Bot")], height: height)
}

@available(macOS 12, *)
func twoParagraphCanvas() -> DocumentCanvasSession {
    makeCanvas([para("a", "Alpha"), para("b", "Beta")], width: 300, height: 200)
}

func para(_ id: String, _ text: String = "", style: ParagraphStyleName = .body, list: ListMembership? = nil) -> Block {
    .paragraph(ParagraphBlock(id: BlockID(id), style: style, list: list, runs: text.isEmpty ? [] : [TextRun(text: text)]))
}

func codeBlock(_ id: String, language: String? = nil, _ text: String = "") -> Block {
    .code(CodeBlock(id: BlockID(id), language: language, runs: text.isEmpty ? [] : [TextRun(text: text)]))
}

@available(macOS 12, *)
func region(_ v: DocumentCanvasSession, _ ref: TextNodeRef) -> LeafTextRegion? {
    v.allLeafRegions().first { $0.ref == ref }
}

@available(macOS 12, *)
func undoManager(_ canvas: DocumentCanvasSession) -> UndoManager {
    let manager = UndoManager()
    manager.groupsByEvent = false
    canvas.undoManagerOverride = manager
    return manager
}

func edit(_ manager: UndoManager, _ body: () -> Void) {
    manager.beginUndoGrouping()
    body()
    manager.endUndoGrouping()
}

@available(macOS 12, *)
func withUndo(_ v: DocumentCanvasSession, byEvent: Bool = true, _ body: () -> Void) -> UndoManager {
    let u = undoManager(v)
    edit(u, body)
    u.groupsByEvent = byEvent
    return u
}

@available(macOS 12, *)
func assertUndo<Value: Equatable>(_ manager: UndoManager, in canvas: DocumentCanvasSession, _ value: @autoclosure () -> Value?, from old: Value, to new: Value, file: StaticString = #filePath, line: UInt = #line) {
    for (step, expected) in [({}, new), ({ manager.undo() }, old), ({ manager.redo() }, new)] as [(() -> Void, Value)] {
        step()
        layout(canvas)
        XCTAssertEqual(value(), expected, file: file, line: line)
    }
}

@available(macOS 12, *)
func canvasWith(_ text: String) -> (DocumentCanvasSession, Int) {
    let v = makeCanvas([para("p", text)], height: 200)
    return (v, region(v, .paragraph(BlockID("p")))!.globalStart)
}

@available(macOS 12, *)
func layout(_ canvas: DocumentCanvasSession) {
    canvas.layoutSubtreeIfNeeded()
    canvas.layoutSubtreeIfNeeded()
}

@available(macOS 12, *)
func caret(_ v: DocumentCanvasSession, _ pos: Int) {
    v.selectedGlobalRange = (pos, pos)
}

@available(macOS 12, *)
func selectParagraph(_ v: DocumentCanvasSession, _ id: String, _ lo: Int, _ hi: Int) {
    let r = v.allLeafRegions().first { $0.ref == .paragraph(BlockID(id)) }!
    v.anchor = r.globalStart + lo; v.head = r.globalStart + hi
}

@available(macOS 12, *)
func runs(_ v: DocumentCanvasSession, _ id: String) -> [TextRun] {
    for b in v.currentBlocks() { if case .paragraph(let p) = b, p.id == BlockID(id) { return p.runs } }
    return []
}

@available(macOS 12, *)
func cellInfo(_ v: DocumentCanvasSession, _ row: Int, _ col: Int, table: Int? = nil) -> (blocks: Int, firstText: String, runs: [TextRun])? {
    let box = table.map { v.boxes[$0] } ?? v.boxes.first { $0 is TableBlockBox }
    guard let box = box as? TableBlockBox, case .table(let model) = box.currentBlock(),
          model.rows.indices.contains(row), model.rows[row].cells.indices.contains(col) else { return nil }
    let blocks = model.rows[row].cells[col].blocks
    guard case .paragraph(let first)? = blocks.first else { return nil }
    return (blocks.count, first.text, first.runs)
}

@available(macOS 12, *)
func cellRuns(_ v: DocumentCanvasSession, _ row: Int, _ col: Int) -> [TextRun] {
    cellInfo(v, row, col)?.runs ?? []
}

@available(macOS 12, *)
func tables(_ v: DocumentCanvasSession) -> [TableBlock] {
    v.currentBlocks().compactMap { if case .table(let t) = $0 { return t }; return nil }
}

@available(macOS 12, *)
func hasTable(_ v: DocumentCanvasSession) -> Bool { !tables(v).isEmpty }

@available(macOS 12, *)
func pressReturn(_ canvas: DocumentCanvasSession, keyCode: UInt16 = 36, shift: Bool = false, in window: LoomPlatformWindow? = nil) {
    sendKey(keyEvent("\r", code: keyCode, shift: shift, in: window), to: canvas)
}

@available(macOS 12, *)
func shownParagraph(_ attribute: Any?, _ expected: PlatformParagraph) -> PlatformParagraph? {
    (attribute as? NSObject)?.isEqual(expected.attribute) == true ? expected : nil
}

@available(macOS 12, *)
func shownParagraph(of box: BlockBox) -> PlatformParagraph? {
    shownParagraph(box.layout.attributedString.attribute(.paragraphStyle, at: 0, effectiveRange: nil),
                   box.mapper.styleSheet.paragraphStyle(for: box.style, attributes: box.displayParagraphAttributes, list: box.listMembership))
}

@available(macOS 12, *)
class AppKitTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        prepareTestPlatform()
    }

    func host(_ paragraphs: [ParagraphBlock]) -> (DocumentCanvasSession, TestWindow) { host(blocks: paragraphs.map { .paragraph($0) }) }

    func host(blocks: [Block]) -> (DocumentCanvasSession, TestWindow) {
        let canvas = DocumentCanvasSession()
        canvas.setBlocks(blocks, width: 400)
        let window = hostInWindow(canvas)
        canvas.layoutSubtreeIfNeeded()
        return (canvas, window)
    }

    @discardableResult
    func hostInWindow(_ canvas: DocumentCanvasSession) -> TestWindow { showInWindow(canvas.view) }

    @discardableResult
    func hostInWindow(_ view: TestHostView) -> TestWindow { showInWindow(view) }
}

@available(macOS 12, *)
func hostedBlocks(_ provider: @escaping (String, String, Bool, CGFloat) -> TestHostView?) -> (String, String, Bool, CGFloat) -> HostedMediaBlock? {
    { kind, mediaID, spoiler, width in provider(kind, mediaID, spoiler, width).map { HostedMediaBlock(view: $0) } }
}

@available(macOS 12, *)
func hostedTiles(_ provider: @escaping (String, Bool, CGSize) -> TestHostView?) -> (String, Bool, CGSize) -> HostedMediaBlock? {
    { mediaID, spoiler, size in provider(mediaID, spoiler, size).map { HostedMediaBlock(view: $0) } }
}

@available(macOS 12, *)
func hostedSlider(_ provider: @escaping ([String], [Bool], CGFloat, TestHostView?) -> TestHostView?) -> ([String], [Bool], CGFloat, HostedMediaBlock?) -> HostedMediaBlock? {
    { ids, spoilers, width, current in
        provider(ids, spoilers, width, current?.view.appKitView).map { view in current.flatMap { $0.view === view ? $0 : nil } ?? HostedMediaBlock(view: view) }
    }
}

@available(macOS 12, *)
func hostedControls(_ provider: @escaping (MediaControlsContext) -> TestHostView?) -> (MediaControlsContext) -> HostedMediaControls? {
    { context in provider(context).map { HostedMediaControls(view: $0, context: context) } }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    func box(containingGlobal pos: Int) -> (box: CanvasBlock, local: Int)? {
        for box in boxes where pos >= box.textStart && pos <= box.textStart + box.textLength { return (box, pos - box.textStart) }
        return nil
    }

    func setParagraphs(_ paragraphs: [ParagraphBlock], width: CGFloat) { setBlocks(paragraphs.map { .paragraph($0) }, width: width) }
    func currentParagraphs() -> [ParagraphBlock] { boxes.compactMap { ($0 as? BlockBox)?.currentParagraph() } }

    func mediaBoxesInSelection<T: CanvasBlock>(of type: T.Type) -> [T] {
        guard selFrom != selTo else { return [] }
        return boxes.compactMap { box in
            guard let media = box as? T, selFrom <= media.nodeStart, media.nodeStart < selTo else { return nil }
            return media
        }
    }
}

extension PlatformColor {
    static let purple = PlatformColor(red: 0.5, green: 0, blue: 0.5)
    static let red = PlatformColor(red: 1, green: 0, blue: 0)
    static let blue = PlatformColor(red: 0, green: 0, blue: 1)
}
