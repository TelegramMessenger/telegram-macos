def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    body = library[library.index("enum ChannelStatsSectionsLoomLibrary {"):]
    if "let tabs: Value" in body:
        result = "FixtureTabs(state: [\"tabs\": sections.tabs], libraries: LoomLibraries())"
        defaults = "return LoomLibraries()"
    else:
        result = "FixtureTabs(state: [:], libraries: sections.libraries)"
        defaults = """
    let libraries = LoomLibraries([LoomTelegramLibraries.statsSections])
    libraries.implementSource("statsSections.available") { _, _, update in
        update(.null)
        return {}
    }
    return libraries
"""
    wrapper = """
func fixtureTabs(channel: Bool, monetization: Bool, stars: Bool, onlyMonetization: Bool,
                 available: Set<String>) -> FixtureTabs {
    let sections = ChannelStatsSectionsLoomLibrary.make(context: FixtureAccount(available: available),
        peerId: PeerId(), isChannel: channel, monetization: monetization, stars: stars,
        onlyMonetization: onlyMonetization, analyticsContext: nil)
    return RESULT
}

func defaultTabsLibraries() -> LoomLibraries {
    DEFAULTS
}
"""
    destination.mkdir(exist_ok=True)
    output = destination / files[0]
    output.write_text("import LoomCore\nimport LoomTelegram\n" + body + wrapper.replace("RESULT", result).replace("DEFAULTS", defaults))
    return [output]
