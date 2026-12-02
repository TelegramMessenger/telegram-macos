import AppKit
import LoomTools

public final class StudioEditorAdapter: StudioEditorSurface {
    public weak var editor: LoomEditorView?
    public var onUserEdit: ((String) -> Void)?
    public var onShow: ((String, String) -> Void)?
    public private(set) var path: String?
    private var observation: LoomEditorObservation?
    private var applying = false
    private var fallback = ""

    public init(editor: LoomEditorView? = nil, path: String? = nil) {
        self.path = path
        attach(editor, path: path)
    }

    public func attach(_ editor: LoomEditorView?, path: String?) {
        self.editor = editor
        self.path = path
        observation = editor?.observe { [weak self] _, change in
            guard let self, change == .source, !self.applying else { return }
            self.onUserEdit?(self.text)
        }
    }

    public var text: String { editor?.source ?? fallback }

    public var problems: [String] {
        (editor?.compileDiagnostics ?? []).filter(\.isError).map { "\(path ?? ""):\($0.line):\($0.column): \($0.message)" }
    }

    public func show(path: String, text: String) {
        self.path = path
        if let onShow {
            applying = true
            onShow(path, text)
            applying = false
            if editor?.source != text { replace(NSRange(location: 0, length: (self.text as NSString).length), with: text) }
        } else if let editor {
            applying = true
            editor.setSource(text)
            applying = false
        } else {
            fallback = text
        }
    }

    public func replace(_ range: NSRange, with text: String) {
        applying = true
        defer { applying = false }
        guard let editor else {
            fallback = (fallback as NSString).replacingCharacters(in: range, with: text)
            return
        }
        editor.replaceSource(in: range, with: text)
    }

    public func mark(inserted: NSRange?, removed: NSRange?, caret: Int?) {
        editor?.markAssistantEdit(inserted: inserted, removed: removed, caret: caret)
    }

    public func clearMarks() {
        editor?.clearAssistantMarks()
    }

    public func setEditable(_ editable: Bool) {
        editor?.isCodeEditable = editable
    }

    public func compileIfReady() {
        editor?.compileNow()
    }
}
