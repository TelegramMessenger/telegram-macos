extra_paths = ["packages/PhoneNumberUtils/Sources/PhoneNumberUtils/CountryDisplay.swift"]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    update = next(line.strip() for line in library.splitlines() if line.strip().startswith("update("))
    start = library.index("    private static let countryShape")
    display = (repo / extra_paths[0]).read_text().replace("import TelegramCore\n", "")
    destination.mkdir(exist_ok=True)
    output = destination / files[0]
    output.write_text(
        "import LoomCore\n"
        "enum SelectCountryLoomLibrary {\n"
        "    static func fixtureRecords(_ countries: [Country]) -> Value {\n"
        f"        return {update.removeprefix('update(').removesuffix(')')}\n"
        "    }\n\n"
        + library[start:] + "\n" + display
    )
    return [output]
