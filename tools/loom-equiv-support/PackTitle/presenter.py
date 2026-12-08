import re


factories = {"stickers.set": "stickerPackPreviewExamples"}


def fixture_sources(repo, source, files, destination):
    preview = source / files[0]
    source = preview.parent
    host = (source / "StickerPackTitleController.swift").read_text()
    calls = [path.read_text() for path in (preview, source / "StickerPackEditing.swift")]

    def arguments(call):
        return re.search(r"StickerPackTitleController\(context: context, (.*?), analyticsContext:", call)[1]

    parameters = re.search(r"context: any AccountContextProtocol, (.*?), analyticsContext:", host)[1]
    title, state = re.search(r", title: (.*?), state: (\[.*?\]), libraries:", host).groups()
    destination.mkdir(exist_ok=True)
    output = destination / "PackTitlePresenter.swift"
    output.write_text(f'''import LoomCore

private func presentation({parameters}) -> (title: String, state: [String: Value]) {{
    ({title}, {state})
}}

func renamePresentation(_ args: [Value]) -> (title: String, state: [String: Value]) {{
    presentation({arguments(calls[0])})
}}

func createState() -> [String: Value] {{
    presentation({arguments(calls[1])}).state
}}
''')
    return [output, source / "Strings+EntertainmentUI.swift"]
