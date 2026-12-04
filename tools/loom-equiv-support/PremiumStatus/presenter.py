def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    source = path.read_text()
    start = source.index("        func value(id: String) -> Value {")
    item_value = source[start:source.index("    private struct Pack {", start)]
    destination.mkdir(exist_ok=True)
    output = destination / "PremiumStatusItem.swift"
    output.write_text("import LoomCore\nextension StatusItemFixture {\n" + item_value)
    return [output, path.parent / "Strings+EntertainmentUI.swift"]
