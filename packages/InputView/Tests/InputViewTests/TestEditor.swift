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

func detachedEditor(_ size: NSSize = NSMakeSize(300, 80)) -> MacTextEditor {
    MacTextEditor(NSTextContainer(size: size), attributes: [:])
}

extension PlatformTextEditor {
    func shouldChangeText(in range: NSRange, replacementString: String) -> Bool { host?.allowsEditorChange(in: range, replacement: replacementString) ?? true }
}
