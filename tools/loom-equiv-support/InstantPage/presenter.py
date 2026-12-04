def section(source, start, end):
    first = source.index(start)
    return source[first:source.index(end, first)]


def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    source = path.read_text()
    related = section(source, "                    hasCover = true\n", "], estimatedHeight: 74")
    related = related.split("                }\n", 1)[1].replace("recordBlock([", "return .record([")
    embed = section(source, '            let key = nextItemKey("embed_', "            return true")
    setup = section(embed, "            var ", "            if let rawUrl")
    blocked = section(embed, " == .never {\n", "                hostedEmbeds").split("{\n", 1)[1]
    tile = embed[embed.index("                tile = nativeTile"):]
    media = section(source, "    private func appendMediaBlock(", "        populateCaptionFields")
    media = media.replace("    ) {", "    ) -> Value {")
    direction = section(source, "static func containsRTL(", "    static func hexColor(")
    date = section(source, "    private func formatDate(", "    private struct SpanStyle")
    date = date.replace("formatter.locale = appAppearance.locale", "formatter.locale = locale\n        formatter.timeZone = timeZone")
    register = ""
    if 'libraries.implement("instantPage.containsRTL")' in source:
        register = section(source, '        libraries.implement("instantPage.containsRTL")', "\n        }") + "\n        }"
    output = f"""import Foundation
import Localization
import LoomCore
import LoomTelegram

extension InstantPageDocumentBuilder {{
    {direction}
    func related(_ article: ArticleInput, pageRTL: Bool) -> Value {{
        let idx = 0, articleIdx = 0, articles = [article], rowId = "row"
        let titleAttrs = Attributes(size: 18), descAttrs = Attributes(size: 15)
        let coverImage = "cover", hasCover = true
{related}])
    }}

    func embed(blockWebEmbeds: Bool) -> Value {{
        let key = "embed", size = CGSize(width: 240, height: 80)
{setup}        if blockWebEmbeds {{
{blocked}{tile.replace("            appendMediaBlock(", "            return appendMediaBlock(")}
    }}

{media}        return .record(fields)
    }}

{section(source, "    private func nativeTile(", "    private func drawnTile(")}
{section(source, "    private func detailsPathValue(", "    private func detailsIndicesValue(")}
{date}
    func library(block: Value, rtl: Bool) -> LoomLibraries {{
        let libraries = LoomLibraries([LoomTelegramLibraries.instantPage])
{register}
        libraries.implementSource("instantPage.document") {{ _, _, update in
            update(["blocks": .list([block]), "rtl": .bool(rtl), "slideshows": [], "pageUrl": ""])
            return {{}}
        }}
        return libraries
    }}
}}
"""
    destination.mkdir(exist_ok=True)
    result = destination / path.name
    result.write_text(output)
    return [result, path.with_name("Strings+InstantPageUI.swift")]
