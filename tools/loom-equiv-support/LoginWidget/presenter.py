def permission_presenter(library, destination):
    source = library.read_text()
    start = source.index('        libraries.implement("loginWidget.permissionSpans")')
    end = source.index('        libraries.implementSource("loginWidget.operation")', start)
    marker = next((line.strip() for line in source.splitlines() if line.strip().startswith("let permissionBotMarker = ")), "")
    field = next((line.strip() for line in source.splitlines() if line.strip().startswith('"permissionBotMarker":')), "")
    destination.mkdir(exist_ok=True)
    output = destination / library.name
    output.write_text(
        "import AppKit\nimport LoomCore\nimport LoomNative\nimport LoomTelegram\n"
        + marker + "\n"
        "public func permissionTextState() -> [String: Value] {\n"
        + "    return [" + (field or ":") + "]\n"
        + "}\npublic func loginWidgetPermissions() -> LoomLibraries {\n"
        "    let libraries = LoomLibraries([LoomTelegramLibraries.loginWidget])\n"
        "    let theme = presentation\n"
        + source[start:end] + "    return libraries\n}\n"
    )
    return output


def fixture_sources(repo, source, files, destination):
    return [permission_presenter(source / files[0], destination), *(source / file for file in files[1:]), source / f"Strings+{source.name}.swift"]
