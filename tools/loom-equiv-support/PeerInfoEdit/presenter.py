def between(text, start, end):
    offset = text.index(start)
    return text[offset:text.index(end, offset)]


def user_entries(source):
    user = (source / "UserInfoEntries.swift").read_text()
    cases = ["setFirstName", "setLastName", "setNotes", "setNotesInfo", "section"]
    declarations = [next(line for line in user.splitlines() if line.startswith(f"    case {name}(")) for name in cases]
    positions = between(user, "    func withUpdatedViewType(", "    func isEqual(")
    updates = [next(line for line in positions.splitlines() if f": return .{name}(" in line) for name in cases[:-1]]
    build = between(user, "    var headerBlock: [UserInfoEntry<Context>] = []", "    if let peer = view.peers[view.peerId] {")
    return "\n".join([
        "enum UserInfoEntry<Context>: PeerInfoEntry {", *declarations,
        "    func withUpdatedViewType(_ viewType: PeerInfoViewType) -> Self {",
        "        switch self {", *updates, "        case .section: return self", "        }", "    }", "}",
        "func fixtureUserRows(view: FixtureUserView, state: FixtureUserState, positions: [PeerInfoViewType]) -> [PeerInfoEntry] {",
        "    typealias Context = Void", "    var sectionId = 1", "    let editing = true",
        "    var entries: [UserInfoEntry<Context>] = []",
        "    func applyBlock(_ block: [UserInfoEntry<Context>]) {",
        "        entries += zip(block, positions).map { $0.withUpdatedViewType($1) }", "    }",
        build, "    return entries", "}",
    ])


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    library = (source / "PeerInfoEditLoomLibrary.swift").read_text()
    rows = (source / "PeerInfoRowItem.swift").read_text()
    actions = (source / "PeerInfoEditActions.swift").read_text()
    card = between(library, "struct PeerInfoEditCard", "protocol PeerInfoEditFieldProviding")
    kind = 'kind: rows == nil ? "unknown" : "rows", ' if "let kind: String" in card else ""
    parts = [
        "import AppKit\nimport LoomCore",
        user_entries(source),
        between(rows, "struct PeerInfoRowCorners:", "struct PeerInfoRowTheme:"),
        between(library, "enum PeerInfoEditFieldId:", "extension PeerInfoLoomEditEntry"),
        "extension PeerInfoLoomEditEntry {",
        between(library, "    static func fold(", "struct PeerInfoEditEditing"),
        "enum PeerInfoEditActionRecords {",
        between(actions, "    static func addBackground(", "    private static func withBackground("),
        "}",
        "enum PeerInfoEditLoomLibrary {",
        library[library.index("    static func record(session:"):],
        "func fieldlessCard(section: Int, rows: Range<Int>? = nil) -> PeerInfoEditCard {",
        f"    PeerInfoEditCard(section: section, {kind}fields: [], rowRange: rows)",
        "}",
    ]
    file = destination / "PeerInfoEditPresenter.swift"
    file.write_text("\n".join(parts))
    return [file, source / "Strings+PeerInfoUI.swift"]
