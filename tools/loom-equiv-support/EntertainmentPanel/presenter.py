import re


extra_paths = [
    "packages/EntertainmentUI/Sources/EntertainmentUI/EntertainmentViewController.swift",
    "packages/PremiumStatusUI/Sources/PremiumStatusUI/StickerPremiumPreview.swift",
]


def fixture_sources(repo, source, files, destination):
    panel = (source / files[0]).read_text().replace("import InAppSettings\n", "")
    appearance = "overrideDark: overrideDark" if "overrideDark: Bool?" in panel else 'appearance: overrideDark.map { $0 ? "dark" : "light" } ?? ""'
    if "struct ShellSettings" in panel:
        shell = "return EntertainmentPanelLoomLibrary.ShellSettings(floating: floating, liquidGlass: liquidGlass, blurEnabled: blurEnabled, liteBlur: liteBlur).value"
    else:
        host = (repo / extra_paths[0]).read_text()
        shell = re.search(r"private var shellMaterial: String \{\n(.*?)\n    \}", host, re.S)[1]
        shell = (shell.replace("genericView.showsGlassBackground", "floating")
                 .replace("#available(macOS 26.0, *), System.liquidGlass, System.liquidGlassAvailable", "liquidGlass")
                 .replace("System.blurEnabled", "blurEnabled")
                 .replace("TelegramUtilsHooks.shared.isLite(.blur)", "liteBlur"))
        shell = re.sub(r'return ("\w+")', r'return .string(\1)', shell)
    premium = (repo / extra_paths[1]).read_text()
    if "public func rawRecord" in premium:
        geometry = re.split(r"\n    (?:private func register|private static func effectFile|public func reset)", premium.split("    public func rawRecord", 1)[1], maxsplit=1)[0]
        geometry = "    func rawRecord" + geometry
        geometry = geometry.replace("let media = register(file: file)", 'let media = (sticker: "premiumSticker:42", effect: "premiumEffect:42")')
        method = "rawRecord"
    else:
        record = premium.split("    public func record", 1)[1].split("    private static func effectFile", 1)[0]
        fitted = re.search(r"    private static func fitted\(.*?\n    \}", premium, re.S)[0]
        geometry = "    func record" + re.sub(r"(?m)^ *files(?:\[.*|\.removeAll\(\))\n", "", record) + fitted
        method = "record"
    destination.mkdir(exist_ok=True)
    output = destination / "EntertainmentPanelPresenter.swift"
    output.write_text(panel + f'''
enum EntertainmentState: String {{
    case emoji, stickers, gifs
}}

func populateTabs(_ tabs: [String], edge: Bool, backing: NSColor, overrideDark: Bool?, dark: Bool) -> Value {{
    let knownTabs = tabs.compactMap(EntertainmentState.init(rawValue:))
    let fields = EntertainmentPanelLoomLibrary.record(tabs: knownTabs, edge: edge, backing: backing, {appearance}, dark: dark)
    guard tabs.count != knownTabs.count, case let .record(record) = fields else {{ return fields }}
    return .record(record.dictionary.merging(["tabs": .list(tabs.map(Value.string))]) {{ _, fixture in fixture }})
}}

func shellState(floating: Bool, liquidGlass: Bool, blurEnabled: Bool, liteBlur: Bool) -> Value {{
{shell}
}}

struct TelegramMediaFile {{
    struct Dimensions {{
        let size: CGSize
    }}

    struct Thumbnail {{
        let dimensions: Dimensions
    }}

    struct FileId {{
        let id = 42
    }}

    let fileId = FileId()
    let dimensions: Dimensions?
    let premiumEffect: Thumbnail?
}}

private struct PremiumGeometry {{
{geometry}
}}

func premiumState(width: CGFloat, sticker: CGSize?, effect: CGSize?, dark: Bool) -> Value {{
    let file = TelegramMediaFile(dimensions: sticker.map(TelegramMediaFile.Dimensions.init),
                                 premiumEffect: effect.map {{ .init(dimensions: .init(size: $0)) }})
    return PremiumGeometry().{method}(file: file, width: width, dark: dark)
}}
''')
    return [output]
