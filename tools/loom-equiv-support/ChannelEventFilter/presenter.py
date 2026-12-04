def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    text = path.read_text()
    start = text.index("enum ChannelEventFilterLoomLibrary {")
    ends = ("    static func environment(", "    static func result(", "\n}\n")
    end = min(text.index(marker, start) for marker in ends if marker in text[start:])
    destination.mkdir(exist_ok=True)
    result = destination / path.name
    result.write_text("import LoomCore\nimport LoomTelegram\nimport SwiftSignalKit\n\n" + text[start:end] + "}\n")
    return [result]
