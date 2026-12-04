def fixture_sources(repo, source, files, destination):
    presenter = source / files[0]
    swift = presenter.read_text()
    ends = ("        let request = AdMenuRequest()", '        libraries.implementAction("monetization.showAdMenu")')
    end = min(swift.index(marker) for marker in ends if marker in swift)
    start = swift.find("        libraries.implement(", 0, end)
    implementation = swift[start:end] if start != -1 else ""
    result = destination / presenter.name
    destination.mkdir(exist_ok=True)
    result.write_text(
        "import Foundation\nimport LoomCore\nimport LoomTelegram\nimport LoomUI\n"
        "public func adInfoFixtureLibrary(text: String?) -> LoomLibraries {\n"
        "    let libraries = LoomLibraries([LoomTelegramLibraries.monetization])\n"
        + implementation.replace('args.first?.text ?? ""', 'text ?? args.first?.text ?? ""')
        + "    return libraries\n}\n"
    )
    return [result]
