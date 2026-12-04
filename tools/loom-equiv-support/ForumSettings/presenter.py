import re


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    declarations = re.search(r"(?m)^enum (?:ForumDisplayMode|ForumSettingsLoomLibrary)\b", library).start()
    make = library.index("    static func make(", declarations)
    registration = library.index('        libraries.implementSource("forumSettings.state")', make)
    end = min(library.index(marker, registration) for marker in (
        '        libraries.implementAction("forumSettings.save")',
        '\n        return libraries',
    ) if marker in library[registration:])

    destination.mkdir(exist_ok=True)
    path = destination / files[0]
    path.write_text(
        "import LoomCore\nimport LoomTelegram\nimport SwiftSignalKit\n\n"
        + library[declarations:make]
        + "    static func fixture(peer: Signal<EnginePeer?, NoError>) -> LoomLibraries {\n"
        + "        let libraries = LoomLibraries([LoomTelegramLibraries.forumSettings])\n"
        + library[registration:end]
        + "\n        return libraries\n    }\n}\n"
    )
    return [path]
