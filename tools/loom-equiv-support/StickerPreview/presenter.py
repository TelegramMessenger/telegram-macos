def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    marker = "            state: "
    start = library.index(marker, library.index("        return Screen(")) + len(marker)
    ends = [
        library.index(marker, start)
        for marker in (",\n            libraries:", ",\n            media:", "\n        )")
        if marker in library[start:]
    ]
    state = library[start:min(ends)]
    folder = destination / "StickerPreview"
    folder.mkdir(parents=True, exist_ok=True)
    fixture = folder / "InitialState.swift"
    fixture.write_text(
        "import Foundation\nimport LoomCore\n\n"
        "func stickerPreviewInitialState(size: NSSize) -> [String: Value] {\n"
        f"    {state}\n"
        "}\n"
    )
    return [fixture]
