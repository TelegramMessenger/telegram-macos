def declaration(text, prefix):
    start = text.index(prefix)
    indent = prefix[:len(prefix) - len(prefix.lstrip())]
    end = text.index("\n" + indent + "}\n", start)
    return text[start:end + len(indent) + 3]


def fixture_sources(repo, source, files, destination):
    library, controller = [(source / file).read_text() for file in files]
    state = declaration(library, "struct WalletImportState:")
    initializer = "WalletImportState(words: words)"
    if "var displayNumbers:" in state:
        initializer = "WalletImportState(words: words, displayNumbers: indices.map { $0 + 1 })"
    pieces = [
        "import Foundation\nimport LoomCore\nimport SwiftSignalKit",
        declaration(controller, "public enum WalletImportMode:"),
        declaration(library, "struct WalletWordSuggestions:"),
        state,
        declaration(library, "func walletNormalizeWord("),
        declaration(library, "func walletIsPhraseValid("),
        declaration(library, "func walletCanSubmitImport("),
        "enum WalletImportLoomLibrary {",
        declaration(library, "    static func record("),
        "}",
        "extension ImportFixture {",
        "    static func state(words: [String], indices: [Int]) -> WalletImportState { " + initializer + " }",
    ]
    for name in ["canSubmit", "isInvalidWord", "currentRecord"]:
        prefix = "    private func " + name + "("
        if prefix in library:
            pieces.append(declaration(library, prefix).replace("private func currentRecord", "func currentRecord", 1))
    destination.mkdir(exist_ok=True)
    path = destination / files[0]
    path.write_text("\n".join(pieces + ["}"]))
    return [path]
