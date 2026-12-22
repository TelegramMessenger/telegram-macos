import AppKit
@testable import RichTextEditorViews
import RichTextEditorCore

final class FakePasteboard: TextPasteboard {
    var string: String? { didSet { richFragment = nil } }
    var richFragment: Data?
    var hasStrings: Bool { !(string ?? "").isEmpty }
}

func cell(_ id: String, _ text: String) -> Cell {
    Cell(id: BlockID(id), blocks: [.paragraph(ParagraphBlock(id: BlockID(id + "p"), runs: [TextRun(text: text)]))])
}

private var retainedTestWindows: [NSWindow] = []

@available(macOS 12, *)
func makeCanvas(_ blocks: [Block], width: CGFloat = 320, height: CGFloat = 600, host: Bool = false) -> DocumentCanvasSession {
    let v = DocumentCanvasSession()
    v.setBlocks(blocks, width: width)
    v.frame = CGRect(x: 0, y: 0, width: width, height: height)
    if host {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 800),
                         styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView?.addSubview(v.view)
        v.view.frame = w.contentView!.bounds
        w.makeFirstResponder(v.view)
        retainedTestWindows.append(w)
    }
    v.layoutSubtreeIfNeeded()
    return v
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
func withUndo(_ v: DocumentCanvasSession, _ body: () -> Void) -> UndoManager {
    let u = UndoManager(); u.groupsByEvent = false
    v.undoManagerOverride = u
    u.beginUndoGrouping()
    body()
    u.endUndoGrouping()
    u.groupsByEvent = true
    return u
}

@available(macOS 12, *)
func canvasWith(_ text: String) -> (DocumentCanvasSession, Int) {
    let v = DocumentCanvasSession()
    v.setBlocks([.paragraph(ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: text)]))], width: 320)
    v.frame = CGRect(x: 0, y: 0, width: 320, height: 200); v.layoutSubtreeIfNeeded()
    let r = v.allLeafRegions().first { $0.ref == .paragraph(BlockID("p")) }!
    return (v, r.globalStart)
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
func cellRuns(_ v: DocumentCanvasSession, _ row: Int, _ col: Int) -> [TextRun] {
    guard let t = v.boxes.first(where: { $0 is TableBlockBox }) as? TableBlockBox,
          case .table(let model) = t.currentBlock() else { return [] }
    if case .paragraph(let p) = model.rows[row].cells[col].blocks[0] { return p.runs }
    return []
}

@available(macOS 12, *)
func hasTable(_ v: DocumentCanvasSession) -> Bool {
    v.currentBlocks().contains { if case .table = $0 { return true } else { return false } }
}

@available(macOS 12, *)
func pressReturn(_ v: DocumentCanvasSession, shift: Bool, in win: NSWindow) {
    let flags: NSEvent.ModifierFlags = shift ? [.shift] : []
    let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
        timestamp: 0, windowNumber: win.windowNumber, context: nil,
        characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
    v.view.keyDown(with: e)
}

@available(macOS 12, *)
func pressReturn(_ canvas: DocumentCanvasSession, keyCode: UInt16 = 36, shift: Bool = false) {
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.shift] : [],
                                 timestamp: 0, windowNumber: 0, context: nil, characters: "\r",
                                 charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: keyCode)!
    canvas.view.keyDown(with: event)
}

@available(macOS 12, *)
func hostedBlocks(_ provider: @escaping (String, String, Bool, CGFloat) -> NSView?) -> (String, String, Bool, CGFloat) -> HostedMediaBlock? {
    { kind, mediaID, spoiler, width in provider(kind, mediaID, spoiler, width).map { HostedMediaBlock(view: $0) } }
}

@available(macOS 12, *)
func hostedTiles(_ provider: @escaping (String, Bool, CGSize) -> NSView?) -> (String, Bool, CGSize) -> HostedMediaBlock? {
    { mediaID, spoiler, size in provider(mediaID, spoiler, size).map { HostedMediaBlock(view: $0) } }
}

@available(macOS 12, *)
func hostedSlider(_ provider: @escaping ([String], [Bool], CGFloat, NSView?) -> NSView?) -> ([String], [Bool], CGFloat, HostedMediaBlock?) -> HostedMediaBlock? {
    { ids, spoilers, width, current in
        provider(ids, spoilers, width, current?.view).map { view in current.flatMap { $0.view === view ? $0 : nil } ?? HostedMediaBlock(view: view) }
    }
}

@available(macOS 12, *)
func hostedControls(_ provider: @escaping (MediaControlsContext) -> NSView?) -> (MediaControlsContext) -> HostedMediaControls? {
    { context in provider(context).map { HostedMediaControls(view: $0, context: context) } }
}
