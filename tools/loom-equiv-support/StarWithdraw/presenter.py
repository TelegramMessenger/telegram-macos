def fixture_sources(repo, source, files, destination):
    presenter = source / files[0]
    swift = presenter.read_text()
    result = destination / presenter.name
    destination.mkdir(exist_ok=True)
    result.write_text(
        "import LoomCore\nimport LoomTelegram\nimport SwiftSignalKit\n"
        + swift[swift.index("public enum StarWithdrawLoomLibrary"):]
    )
    return [result]
