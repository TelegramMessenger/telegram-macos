
public enum RichTextEditorLocalization {
    public static var localize: (_ key: String, _ fallback: String) -> String = { _, fallback in fallback }
}

func editorLocalized(_ key: String, _ fallback: String) -> String {
    return RichTextEditorLocalization.localize(key, fallback)
}
