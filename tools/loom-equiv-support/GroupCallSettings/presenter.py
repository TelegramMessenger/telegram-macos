import re


display_as = "packages/CallsUI/Sources/CallsUI/GroupCallDisplayAsLoomLibrary.swift"
call_state = "packages/GroupCallScreenUI/Sources/GroupCallScreenUI/GroupCallUIState.swift"
time_formatting = "packages/TelegramUtils/Sources/TelegramUtils/TimeFormatting.swift"
timer_strings = "packages/TelegramUtils/Sources/TelegramUtils/Strings+TelegramUtils.swift"
extra_paths = [display_as, call_state, time_formatting, timer_strings]


def section(text, start, *ends):
    begin = text.index(start)
    return text[begin:min((text.index(end, begin) for end in ends if end in text[begin:]), default=len(text))]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    display = (repo / display_as).read_text()
    state = (repo / call_state).read_text()
    formatting = (repo / time_formatting).read_text()
    captions = section(library, 'implementSource("groupcall.captions")', 'libraries.implementAction("groupcall.setCaptions")', '        return (libraries, avatars)')
    caption_value = re.search(r"\|> map \{ available, state -> Value in (.*) \}", captions)[1]
    code = "import Foundation\nimport LoomCore\n"
    code += "extension GroupCallUIState {\n"
    code += section(state, "    public var commentsEnabled:", "    public var canUnmute:", "    deinit")
    code += "}\n"
    code += "enum GroupCallSettingsLoomLibrary {\n"
    code += section(library, "    public static func mode(", "    public static func make(", "        let libraries =")
    code += "}\n"
    code += "enum GroupCallDisplayAsLoomLibrary {\n"
    code += section(display, "    public static func implementCountdown(", "    public static func implementSchedule(", "    public static func defaultScheduleDate(")
    code += section(display, "    public static func peerRecord(", "    public static func make(", "        let libraries =")
    code += "}\n"
    code += section(formatting, "public enum TimeIntervalUnit:", "public func timeIntervalString_", "public func shortTimerText(", "public func textForCallDuration(")
    code += f"\nfunc captionsRecord(_ available: Bool, _ state: CaptionsState) -> Value {{ {caption_value} }}\n"
    destination.mkdir(exist_ok=True)
    fixture = destination / "SettingsSourceValues.swift"
    fixture.write_text(code.replace("public ", ""))
    return [fixture, repo / timer_strings]
