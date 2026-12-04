import re

extra_paths = ["packages/TelegramLinks/Sources/TelegramLinks/PeerMediaCollectionMode.swift"]


def block(source, start):
    match = re.search(r"(?m)^( *)" + re.escape(start) + r"[^\n]*", source)
    if not match:
        return ""
    end = source.index("\n" + match[1] + "}", match.end())
    return source[match.start():end + len(match[1]) + 2]


def before(source, *markers):
    return source[:min((source.index(marker) for marker in markers if marker in source), default=len(source))]


def fixture_sources(repo, source, files, destination):
    library, rules = [(source / name).read_text() for name in files]
    mode = block((repo / extra_paths[0]).read_text(), "public enum PeerMediaCollectionMode")
    mode = before(mode, "    public var ", "    public func ", "\n}") + "\n}"
    snapshot = re.search(r"(?ms)^    private var snapshot: LoomRecord = \[.*?\]$", library)[0]
    selection = block(library, "private func presentationChanged(")
    selection = selection.split("selectingChanged(selection.isSelecting)\n        }", 1)[1]
    shown = block(library, "private func didSelect(").split("let searchable = self.searchable(for: mode)", 1)[1]
    shown = before(shown, "        searchDisposable.set(", "\n    }")
    shown = shown.replace("        screenProvider()?.searchIsLoading = false\n", "")
    cleared = block(library, "private func clearVisibleMode()").split("screenProvider()?.searchIsLoading = false", 1)[1]
    stories = before(block(library, "private func startMyStories()"),
                     "        let count =", "        let subtitle =", "        countersDisposable.set(", "\n    }")
    story_selection = block(library, "stories.onSelectionChanged =")
    story_update = next(line.strip().removeprefix("self?.") for line in story_selection.splitlines() if "self?.set(" in line)
    parts = [
        "import LoomCore", "import LoomTelegram", mode,
        block(rules, "enum PeerMediaSearchKind"), block(rules, "func peerMediaSearchKind("),
        block(rules, "func peerMediaShowsSelectionPanel("),
        "enum PeerMediaMyStories {",
        next(line for line in rules.splitlines() if "static let mode:" in line),
        block(rules, "static var initialData:"), block(rules, "static func selectionData("), "}",
        "final class PeerMediaPresenter {", snapshot.replace("private var", "var", 1),
        "var mode: PeerMediaCollectionMode?",
        "func selectionChanged(_ selection: FixtureSelection) {", selection,
        "func show(_ mode: PeerMediaCollectionMode, searchable: Bool?, interactions: FixtureInteractions) {",
        "self.mode = mode", shown, "}",
        "func clear() {", "    mode = nil", cleared,
        stories.replace("private func", "func"), "}",
        "func storySelection(_ selecting: Bool) {", story_update, "}",
        "func registerFormatters(in libraries: LoomLibraries) {",
        block(library, 'libraries.implement("peerMedia.selectedText")'), "}", "}",
    ]
    destination.mkdir(exist_ok=True)
    file = destination / "PeerMediaPresenter.swift"
    file.write_text("\n".join(parts))
    return [file, source / "Strings+PeerInfoUI.swift"]
