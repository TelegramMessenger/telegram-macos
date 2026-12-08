def fixture_source(library, destination):
    source = library.read_text()

    def section(start, end):
        begin = source.index(start)
        return source[begin:source.index(end, begin)]

    declarations = section("enum SelectColorType", "enum SelectColorSource")
    if "func accessibilityColorName(" in source:
        declarations += section("func accessibilityColorName(", "enum SelectColorType")
    collection = section("    enum Collection:", "    var boostLevel:")
    swatches = section("    private func swatchRecords(", "    private func boostBadgeName(")
    records = section("        var collectionRecords:", "        let selectedCollectionIndex:")
    destination.mkdir(exist_ok=True)
    output = destination / library.name
    output.write_text(
        "import LoomCore\n" + declarations + "enum SelectColorState {\n" + collection + "}\n"
        + "extension SwatchFixture {\n" + swatches.replace("private func swatchRecords", "func swatchRecords") + "}\n"
        + "func giftTabs(_ collections: [SelectColorState.Collection]) -> [Value] {\n" + records
        + "    return collectionRecords\n}\n"
    )
    return output


def fixture_sources(repo, source, files, destination):
    return [fixture_source(source / files[0], destination), *(source / file for file in files[1:]), source / f"Strings+{source.name}.swift"]
