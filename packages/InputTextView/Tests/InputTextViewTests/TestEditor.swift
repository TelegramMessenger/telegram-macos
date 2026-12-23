import AppKit
import LoomAppKit

extension PlatformTextEditor {
    var native: MacTextEditor { self as! MacTextEditor }
    var layoutManager: NSLayoutManager? { native.textLayout.manager }
    var undoManager: UndoManager? { native.editor.undoManager }
}
