extra_paths = ["packages/LoomNative/Sources/LoomNative/Support/NativeAccessibility.swift"]


def fixture_sources(repo, source, files, destination):
    code = (source / files[0]).read_text()
    access = (repo / extra_paths[0]).read_text()
    trim = access[access.index("    public static func trimmingTrailingChevron"):access.index("    public static let spokenTextAttribute")]
    lines = [line for line in code.splitlines() if line.strip().startswith(("let from = L.", 'fields["fromText"]', 'fields["senderName"]'))]
    destination.mkdir(exist_ok=True)
    path = destination / files[0]
    path.write_text("import Foundation\nimport LoomCore\nenum Accessibility {\n" + trim + "}\n" + """
func draft(_ myName: String, shaped: Bool) -> Value {
    var fields: [String: Value] = ["titleText": "Gift #7", "titleColor": "#ffffffcc", "avatar": "", "backdrop": "",
        "messageBody": ["spans": [], "textWidth": 60, "textHeight": 16, "bubbleWidth": 86, "bubbleHeight": 36],
        "input": ["textHeight": 18, "rowHeight": 36, "capsuleHeight": 36, "counter": "", "emojiWidth": 24, "emojiHeight": 24]]
""" + "\n".join(lines) + """
    fields["fromAccessibility"] = .string(Accessibility.trimmingTrailingChevron(from))
    if shaped {
        fields["fromCaption"] = ["width": 80, "height": 18, "spans": [["text": .string(from)]]]
    }
    return .record(fields)
}
""")
    return [path, source / "Strings+StarsUI.swift"]
