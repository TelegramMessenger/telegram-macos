#if os(macOS)
import AppKit
import LoomAppKit
import LoomCore
import LoomUI
import PlatformServices
@testable import InputView
@testable import ChatInputText

extension ChatInputTextView {
    var loomEditor: MacTextEditor { textView as! MacTextEditor }
}

extension PlatformTextEditor {
    private var native: MacTextEditor { self as! MacTextEditor }
    var layoutManager: NSLayoutManager? { native.textLayout.manager }
    var textContainer: NSTextContainer? { native.textLayout.container }
    var undoManager: UndoManager? { native.editor.undoManager }
}

func prepareEditors() {}

func hosted(_ input: ChatInputTextView, size: CGSize = CGSize(width: 300, height: 80)) -> AnyObject {
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView?.addSubview(input.scrollView)
    return window
}

extension PlatformTextEditor {
    func undo() { undoManager?.undo() }
    func redo() { undoManager?.redo() }
}

func focus(_ input: ChatInputTextView, in window: AnyObject) { (window as? NSWindow)?.makeFirstResponder(input.editorResponder as? NSResponder) }

func detachedEditor(_ size: NSSize = NSMakeSize(300, 80)) -> MacTextEditor {
    MacTextEditor(NSTextContainer(size: size), attributes: [:])
}

func withoutTextChanges(_ view: PlatformTextEditor) { (view as! MacTextEditor).editor.onTextChange = nil }

final class EditRecorder: NSObject, NSTextStorageDelegate {
    var ranges: [NSRange] = []

    init(_ view: PlatformTextEditor) {
        super.init()
        (view as! MacTextEditor).editor.textStorage.delegate = self
    }

    func textStorage(_: NSTextStorage, didProcessEditing _: NSTextStorageEditActions, range editedRange: NSRange, changeInLength _: Int) {
        ranges.append(editedRange)
    }
}

enum RunParagraph {
    static func make(rightToLeft: Bool, lineSpacing: CGFloat = 0) -> Any {
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = rightToLeft ? .rightToLeft : .natural
        style.lineSpacing = lineSpacing
        return style
    }

    static func isRightToLeft(_ value: Any?) -> Bool { (value as? NSParagraphStyle)?.baseWritingDirection == .rightToLeft }
    static func lineSpacing(_ value: Any?) -> CGFloat? { (value as? NSParagraphStyle)?.lineSpacing }
}

final class EditorWindow {
    private let window: NSWindow

    init(_ size: CGSize) {
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
    }

    var takesTyping: Bool { window.hasEditableTextResponder }
    func close() { window.close() }
    func add(_ view: NSView) { window.contentView?.addSubview(view) }
    func focus(_ target: LoomFocusTarget?) -> Bool { window.makeFirstResponder(target) }
    func focuses(_ view: NSView) -> Bool { window.firstResponder === view }

    func send(_ kind: PlatformEventKind, to view: PlatformTextEditor, at point: CGPoint) {
        let type = NSEvent.EventType(rawValue: UInt(kind.mask.trailingZeroBitCount))!, surface = (view as! MacTextEditor).view
        let event = NSEvent.mouseEvent(with: type, location: surface.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: kind == .mouseUp ? 0 : 1)!
        _ = (view as! MacTextEditor).editor.handlePointer(event, at: point)
    }
}

func snapshotPixels(_ image: LoomPixelImage) -> [(red: CGFloat, blue: CGFloat, alpha: CGFloat)] {
    let bitmap = NSBitmapImageRep(cgImage: image)
    return (0..<bitmap.pixelsHigh).flatMap { y in
        (0..<bitmap.pixelsWide).compactMap { x in
            bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB).map { ($0.redComponent, $0.blueComponent, $0.alphaComponent) }
        }
    }
}

func hiddenTexts(in input: ChatInputTextView) -> [HiddenText] {
    func dust(in layer: CALayer) -> [CAEmitterLayer] {
        if let emitter = layer as? CAEmitterLayer, emitter.emitterCells?.first?.name == "dustCell" { return [emitter] }
        return (layer.sublayers ?? []).flatMap(dust)
    }
    return input.loomEditor.view.subviews.compactMap { ($0 as? LoomView)?.layer }.flatMap(dust).map { emitter in
        let cell = emitter.emitterCells?.first
        return HiddenText(layer: emitter, rects: emitter.value(forKey: "emitterRects") as? [CGRect] ?? [], rate: cell?.birthRate ?? 0, color: cell?.color)
    }
}
#else
import Foundation
import FoundationUtils
import LoomCore
import LoomSignalBridge
@testable import LoomUI
import PlatformServices
@testable import InputView

func prepareEditors() {
    Hosts.prepare()
    if LoomPictureBackends.current == nil { LoomPictureBackends.current = TextBoxes() }
}

private final class TextBoxes: LoomTextPictureBackend {
    func image(of picture: LoomVectorPicture) -> LoomPixelImage? { nil }

    func image(of texts: [LoomPlacedText], width: Int, height: Int, scale: CGFloat) -> LoomPixelImage? {
        guard let context = LoomRasterSpace.context(width: width, height: height) else { return nil }
        for text in texts {
            for (line, origin) in zip(text.layout.lines, text.layout.origins) {
                for run in line.runs {
                    guard let color = LoomColor.attribute(run.attributes[.foregroundColor]) else { continue }
                    let start = line.caret(at: run.range.location).primary, end = line.caret(at: NSMaxRange(run.range)).primary
                    context.setFillColor(color)
                    context.fill(CGRect(x: (text.origin.x + origin.x + min(start, end)) * scale, y: (text.origin.y + origin.y) * scale, width: abs(end - start) * scale, height: 8 * scale))
                }
            }
        }
        return context.makeImage()
    }
}

func hosted(_ input: ChatInputTextView, size: CGSize = CGSize(width: 300, height: 80)) -> AnyObject {
    prepareEditors()
    let window = PortableWindow(size: size)
    window.root.addSubview(input.scrollView)
    return window
}

func focus(_ input: ChatInputTextView, in window: AnyObject) { (window as? PortableWindow)?.makeFirstResponder(input.editorResponder) }

private final class PlainLines: PlatformTextLineRules {
    func adjustLine(_ rect: inout CGRect, at index: Int, in text: NSAttributedString) {}
    func spacing(at index: Int, before: Bool, in text: NSAttributedString) -> CGFloat { 0 }
}

func detachedEditor(_ size: CGSize = CGSize(width: 300, height: 80)) -> PlatformTextEditor {
    prepareEditors()
    guard let editors = Platform.textEditors else { preconditionFailure("Missing platform text editor") }
    return editors.makeEditor(size: size, attributes: [:], rules: PlainLines())
}

extension PlatformTextEditor {
    func undo() { _ = (surface as? LoomView)?.documentTextInput?.performCommand("undo:") }
    func redo() { _ = (surface as? LoomView)?.documentTextInput?.performCommand("redo:") }
}

private func typesetEditor(_ view: PlatformTextEditor) -> LoomTypesetEditor { (view.surface as! LoomView).documentTextInput as! LoomTypesetEditor }

func withoutTextChanges(_ view: PlatformTextEditor) { typesetEditor(view).onTextChange = nil }

final class EditRecorder {
    var ranges: [NSRange] = []

    init(_ view: PlatformTextEditor) {
        let editor = typesetEditor(view), previous = editor.onProcessEditing
        editor.onProcessEditing = { [weak self] in
            if self?.ranges.last != $0 { self?.ranges.append($0) }
            previous?($0)
        }
    }
}

enum RunParagraph {
    static func make(rightToLeft: Bool, lineSpacing: CGFloat = 0) -> Any {
        var style = TextEditorParagraphStyle()
        (style.baseIsRightToLeft, style.lineSpacing) = (rightToLeft ? true : nil, lineSpacing)
        return TextEditorParagraphValue(style)
    }

    static func isRightToLeft(_ value: Any?) -> Bool { TextEditorParagraphStyle(value).baseIsRightToLeft == true }
    static func lineSpacing(_ value: Any?) -> CGFloat? { TextEditorParagraphStyle(value).lineSpacing }
}

final class EditorWindow {
    private let window: PortableWindow

    init(_ size: CGSize) { window = PortableWindow(size: size) }

    var takesTyping: Bool { window.hasEditableTextResponder }
    func close() { window.close() }
    func add(_ view: LoomHostView) { window.root.addSubview(view) }
    func focus(_ target: LoomFocusTarget?) -> Bool { window.makeFirstResponder(target) }
    func focuses(_ view: LoomHostView) -> Bool { window.focusTarget === view }

    func send(_ kind: PlatformEventKind, to view: PlatformTextEditor, at point: CGPoint) {
        window.sendEvent(DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: window, clickCount: 1, modifiers: [], location: view.surface.point(point, toHost: nil)))
    }
}

func snapshotPixels(_ image: LoomPixelImage) -> [(red: CGFloat, blue: CGFloat, alpha: CGFloat)] {
    let parts = image.pixels.map { CGFloat($0) / 255 }
    return stride(from: 0, to: parts.count, by: 4).map { (parts[$0 + 2], parts[$0], parts[$0 + 3]) }
}

func hiddenTexts(in input: ChatInputTextView) -> [HiddenText] {
    func layers(of element: Element, in view: LoomView) -> [EditableSpoilerLayer] {
        ((view.hostedLayers?(element) as? EditableSpoilerLayer).map { [$0] } ?? []) + element.children.flatMap { layers(of: $0, in: view) }
    }
    return input.editorMount.view.subviews.compactMap { $0 as? LoomView }.flatMap { layers(of: $0.runtime.root, in: $0) }.map {
        HiddenText(layer: $0.nativeContent, rects: $0.words, rate: $0.rate, color: $0.color)
    }
}
#endif

struct HiddenText {
    let layer: LoomHostLayer
    let rects: [CGRect]
    let rate: Float
    let color: LoomColor?
}

extension PlatformTextEditor {
    func shouldChangeText(in range: NSRange, replacementString: String) -> Bool { host?.allowsEditorChange(in: range, replacement: replacementString) ?? true }
}

protocol PassiveChatInputTestDelegate: ChatInputTextViewDelegate {}

extension PassiveChatInputTestDelegate {
    func chatInputTextViewDidChangeSelection(dueToEditing: Bool) {}
    func chatInputTextViewDidBeginEditing() {}
    func chatInputTextViewDidFinishEditing() {}
    func chatInputTextView(shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool { true }
    func inputTextCanTransform() -> Bool { false }
    func inputTextSimpleTransform() -> Bool { false }
    func inputApplyTransform(_ reason: InputViewTransformReason) {}
    func inputViewIsEnabled(_ event: PlatformInputEvent) -> Bool { true }
    func inputViewProcessEnter(_ theEvent: PlatformInputEvent) -> Bool { false }
    func inputViewMaybeClosed() -> Bool { false }
    func inputViewProcessPastepoard(_ pboard: PlatformPasteboard) -> Bool { false }
    func inputViewCopyAttributedString(_ attributedString: NSAttributedString) -> Bool { false }
    func inputViewRevealSpoilers() {}
    func inputViewResponderDidUpdate() {}
    func inputTextCanTranslate() -> Bool { false }
    func inputTextTranslateLockIcon() -> LoomImage? { nil }
    func inputTextTranslateSelected() {}
    func inputTextShowMenu(_ items: [PlatformTextMenuItem], commands: [PlatformTextCommand], event: PlatformInputEvent) -> Bool { false }
}
