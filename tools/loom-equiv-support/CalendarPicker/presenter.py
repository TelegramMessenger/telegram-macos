def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    picker = (source / "CalendarPickerLoomLibrary.swift").read_text()
    search = (source / "CalendarSearchLoomLibrary.swift").read_text()
    modal = (source / "CalendarModalLoomLibrary.swift").read_text()

    def section(text, start, *ends):
        begin = text.index(start)
        stop = min((text.index(end, begin) for end in ends if end in text[begin:]), default=len(text))
        return text[begin:stop]

    text = "import Cocoa\nimport CalendarUtils\nimport LoomCore\nimport LoomTelegram\n"
    text += picker[picker.index("struct CalendarPickerDates {"):]
    text += "\nfunc pickerDateLibrary(_ dates: CalendarPickerDates) -> LoomLibraries {\n"
    text += picker[picker.index("        let libraries = LoomLibraries("):picker.index("        self.libraries = libraries")]
    text += "    return libraries\n}\n"
    text += "\nenum CalendarSearchLoomLibrary {\n"
    text += next(line for line in search.splitlines() if "static let lowYear =" in line) + "\n"
    text += section(search, "    static func initialState(", "    static func make(", "    static func implementDateFunctions(")
    text += section(search, "    static func implementDateFunctions(", "    public static func chevron(", "    private static func formatter(", "\n}")
    if "    private static func formatter(" in search:
        text += section(search, "    private static func formatter(", "\n}")
    text += "}\n"
    text += "\nenum CalendarModalLoomLibrary {\n"
    text += next(line for line in modal.splitlines() if "static let lowYear =" in line) + "\n"
    text += modal[modal.index("    static func implementDateFunctions("):modal.index("    private static func previewName(")]
    text += modal[modal.index("    private static func date("):modal.index("\nprivate final class CalendarRangeDeletion")]
    result = destination / "CalendarDates.swift"
    result.write_text(text.replace("now: Date = Date()", "now: Date = fixtureNow"))
    return [result]
