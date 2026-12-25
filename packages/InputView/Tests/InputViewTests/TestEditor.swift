#if os(macOS)
import AppKit
import LoomAppKit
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

func detachedEditor(_ size: NSSize = NSMakeSize(300, 80)) -> MacTextEditor {
    MacTextEditor(NSTextContainer(size: size), attributes: [:])
}
#else
import Foundation
import FoundationUtils
import LoomSignalBridge
import LoomUI
import PlatformServices
@testable import InputView

func prepareEditors() { Hosts.prepare() }

func hosted(_ input: ChatInputTextView, size: CGSize = CGSize(width: 300, height: 80)) -> AnyObject {
    prepareEditors()
    let window = PortableWindow(size: size)
    window.root.addSubview(input.scrollView)
    return window
}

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
#endif

extension PlatformTextEditor {
    func shouldChangeText(in range: NSRange, replacementString: String) -> Bool { host?.allowsEditorChange(in: range, replacement: replacementString) ?? true }
}
