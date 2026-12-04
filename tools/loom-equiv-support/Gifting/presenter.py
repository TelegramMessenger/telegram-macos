extra_paths = ["packages/LoomNative/Sources/LoomNative/Presentation/Markdown.swift"]


def fixture_sources(repo, source, files, destination):
    code = (source / files[0]).read_text()
    intro_end = code.index("        static func paymentOptions(")
    intro_start = min(code.index(marker) for marker in ["        private static func intro(", "        static let introMarker"]
                      if marker in code)
    intro = code[intro_start:intro_end]
    fields = [line for line in code.splitlines() if line.startswith(('                "premiumIntro":', '                "starsIntro":', '                "introMarker":'))]
    bindings = code[code.index('        }\n', code.index('libraries.implementSource("gifting.catalog"')) + 10:
                    code.index('        libraries.implementAction("gifting.checkLock"')]
    fixture = """import AppKit
import LoomCore
import LoomTelegram

public enum FontSize { case text }
extension NSFont {
    public static func normal(_ size: FontSize) -> NSFont { .systemFont(ofSize: 13) }
    public static func bold(_ size: FontSize) -> NSFont { .boldSystemFont(ofSize: 13) }
}
public enum presentation { public enum colors { public static let grayText = NSColor.gray } }
enum theme { enum colors { static let text = NSColor.black } }
enum Catalog {
    static func fixture(_ peerName: String) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
""" + bindings + """
        libraries.implementSource("gifting.catalog") { _, _, update in
            update(["ready": true, "peerName": .string(peerName), "avatar": "peer", "user": true,
                    "products": [["key": "premium.6", "id": "p", "payment": true]], "gifts": [], "collectibles": [], "resale": [],
""" + "\n".join(fields) + """
            ])
            return {}
        }
        return libraries
    }
""" + intro + "}\n"
    destination.mkdir(exist_ok=True)
    result = destination / files[0]
    result.write_text(fixture)
    markdown = destination / "GiftingMarkdown.swift"
    markdown.write_text((repo / extra_paths[0]).read_text().replace("import ColorPalette", ""))
    return [result, markdown, source / "Strings+StarsUI.swift"]
