import RichTextEditorCore

@available(macOS 12, *)
func quoteAuthorRenderRuns(_ runs: [TextRun], textColor: RGBAColor?) -> [TextRun] {
    runs.map { var r = $0; r.attributes.bold = true; r.attributes.italic = true
               if r.attributes.foreground == nil { r.attributes.foreground = textColor }; return r }
}

@available(macOS 12, *)
func quoteAuthorStripAmbientStyle(_ runs: [TextRun], textColor: RGBAColor?) -> [TextRun] {
    runs.map { var r = $0; r.attributes.bold = false; r.attributes.italic = false
               if r.attributes.foreground == textColor { r.attributes.foreground = nil }; return r }
}

@available(macOS 12, *)
var quoteAuthorPlaceholderText: String { RichTextEditorView.localize("RichTextEditor.Placeholder.AddAuthor", "Add author") }
