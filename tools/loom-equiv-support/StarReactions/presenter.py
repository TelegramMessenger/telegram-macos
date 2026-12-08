extra_paths = [
    "packages/StarsUI/Sources/StarsUI/StarsWidgets.swift",
    "packages/TelegramTheme/Sources/TelegramTheme/StarAmountColor.swift",
    "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift",
    "packages/LoomNative/Sources/LoomNative/Graphics/TGColor.swift",
]


def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    root = path.parents[4]
    widgets, colors, appkit, color_type = [(root / name).read_text() for name in extra_paths]
    source = path.read_text()

    def between(text, start, end):
        return text[text.index(start):text.index(end, text.index(start))]

    helpers = "import AppKit\nimport LoomCore\nimport LoomUI\nimport LoomTelegram\n"
    helpers += widgets[widgets.index("public struct Star_SliderAmount:"):]
    helpers += next(line for line in widgets.splitlines() if "let starsGradient =" in line) + "\n"
    helpers += colors[colors.index("public func getStarAmountColorMapping"):]
    helpers += "extension NSColor {\n" + between(color_type, "    convenience init(rgb: UInt32)", "    convenience init(argb:")
    helpers += between(color_type, "    var rgb: UInt32 {", "        return 0x000000") + "        return 0x000000\n    }\n}\n"
    helpers += "extension Int64 {\n" + between(appkit, "    func prettyFormatter(_ n: Int64", "    var separatedNumber:") + "}\n"
    helpers += between(source, "public final class StarsAmountBadgeText", "final class LiveReactionSliderGesture")
    helpers += "enum StarReactionsLoomLibrary {\n"
    helpers += between(source, "    private static func peerRecord(", "    private static func privacy(")
    opening = between(source, '                            state: [', '],\n')
    helpers += "    static func initialState(_ source: ReactionInput, live: Bool, maximum: Int) -> [String: Value] {\n        [" + opening.split("state: [", 1)[1] + "]\n    }\n"
    helpers += """    static func fixture(_ input: ReactionInput) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        let badgeText = StarsAmountBadgeText()
        libraries.implementSource("starReactions.details") { _, _, update in
            let context = input
            let current = input
            let leaders = input.leaders
            let results = input.results
            let ownPeer = input.results[input.peerId] ?? nil
            func details() -> Value {
"""
    start = source.index("images.update(results.values.")
    helpers += source[source.index("\n", start):source.index("\n                    }", start)]
    helpers += """
            }
            if input.ready { update(details()) }
            return {}
        }
"""
    helpers += between(source, '        libraries.implement("starReactions.sliderPosition")', '        libraries.implementAction("starReactions.haptic")')
    helpers += "        return libraries\n    }\n}\n"
    destination.mkdir(exist_ok=True)
    result = destination / path.name
    result.write_text(helpers.replace("Locale.current.decimalSeparator", "ReactionLocale.current.decimalSeparator"))
    return [result]
