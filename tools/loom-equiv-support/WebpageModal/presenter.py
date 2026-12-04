def section(source, start, end):
    begin = source.index(start)
    return source[begin:source.index(end, begin)]


def fixture_sources(repo, directory, files, destination):
    source = (directory / "WebpageModalLoomLibrary.swift").read_text()
    types = (directory / "WebpageModalTypes.swift").read_text()
    call = section(source, "let record = WebpageModalLoomLibrary.stateRecord(", "        updateLoomState(record)")
    subtitle = section(call, "            title: title,\n", "            state: state,")
    popup = section(source, "    private func showPopup(", "    private func popupDidClose")
    buttons = section(popup, "        var entries:", "        let result =").replace("            return\n", "            return [:]\n")
    popup_state = section(popup, 'context: context, state: [', '], onResult:').split("state: ", 1)[1] + "]"
    parts = [
        "import AppKit\nimport LoomCore\nimport LoomUI",
        section(types, "public struct WebpageModalState:", "public struct WebpageModalBotData"),
        section(source, "private func loomHexColor", "private final class NoScrollWebView"),
        section(source, "private struct WebpageBadgeMark", "final class WebpageModalImages"),
        section(source, "private final class WebpageBackCaption", "enum WebpageModalLoomLibrary"),
        "enum WebpageModalLoomLibrary {",
        section(source, "    fileprivate static func stateRecord(", "private final class WebpageModalSession"),
        'func pageRecord(standalone: Bool, back: Bool, light: Bool) -> Value {\n    let title = "Example Bot"\n'
        '    return WebpageModalLoomLibrary.stateRecord(standalone: standalone,\n' + subtitle +
        '        state: WebpageModalState(headerColor: light ? .white : .black, isBackButton: back),\n'
        '        inProgress: false, placeholderKind: "none", preloadSticker: "", estimatedProgress: 1,\n'
        '        canShowMenuActions: true, isFullscreen: false, canInviteToBot: false, attachMenuState: "none",\n'
        '        backCaption: WebpageBackCaption(), backingScale: 2)\n}',
        'func popupState(_ json: [String: Any]) -> [String: Value] {\n' + buttons + '        return ' + popup_state + '\n}',
    ]
    destination.mkdir(exist_ok=True)
    path = destination / "WebpagePresenter.swift"
    path.write_text("\n".join(parts))
    return [path, directory / "Strings+WebAppUI.swift"]
