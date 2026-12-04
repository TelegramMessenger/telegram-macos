text_view = "packages/LoomNative/Sources/LoomNative/Controls/TextView.swift"
extra_paths = [text_view]


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    validator = (repo / text_view).read_text()
    start = validator.index("public func isValidEmail(")
    end = validator.index("\n}\n", start) + 3
    library = (source / files[0]).read_text()
    begin = library.index("        let libraries = LoomLibraries(")
    output = destination / files[0]
    output.write_text(
        "import Foundation\nimport LoomCore\nimport LoomTelegram\n\n"
        + validator[start:end]
        + "\npublic func emailValidationFixture() -> LoomLibraries {\n"
        + library[begin:library.index('        libraries.implementSource("loginEmail.sendCode")', begin)]
        + "        return libraries\n}\n"
    )
    return [output]
