import re


def fixture_sources(repo, source, files, destination):
    host = (source / "EntertainmentSidebarController.swift").read_text()
    library = (source / "EntertainmentSidebarLoomLibrary.swift").read_text()
    state = re.search(r"state: (\[.*?\]), libraries:", host)[1]
    property_name = re.search(r"EntertainmentSidebarLoomLibrary\.(\w+)", state)[1]
    value_type, body = re.search(rf"static var {property_name}: (\w+) \{{\n(.*?)\n    \}}", library, re.S).groups()
    body = body.replace("#available(macOS 26.0, *)", "macOS26")
    destination.mkdir(exist_ok=True)
    output = destination / "EntertainmentSidebarPresenter.swift"
    output.write_text(f'''import LoomCore

func sidebarState(macOS26: Bool) -> [String: Value] {{
    func platformValue() -> {value_type} {{
{body}
    }}
    return {state.replace("EntertainmentSidebarLoomLibrary." + property_name, "platformValue()")}
}}
''')
    return [output]
