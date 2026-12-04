def section(text, start, *ends):
    offset = text.index(start)
    return text[offset:min(text.index(end, offset) for end in ends if end in text[offset:])]


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    library, hooks = [(source / file).read_text() for file in files]
    path = destination / "PasscodeSettingsPresenter.swift"
    path.write_text(
        "import LoomCore\n\n"
        + section(hooks, "public struct PasscodeWalletProtection", "public typealias PasscodeCredentialSyncCompletion")
        + "public enum PasscodeSettingsFixture {\n"
        + "    public " + section(library, "static func record(", "    static func make(", "\n}\n")
        + "}\n"
    )
    return [path]
