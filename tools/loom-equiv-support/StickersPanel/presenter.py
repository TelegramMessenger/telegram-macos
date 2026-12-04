import re


extra_paths = ["packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift"]


def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    text = path.read_text()

    def between(start, *ends):
        begin = text.index(start)
        return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]

    def members(names):
        pattern = r"(?ms)^    (?:private )?(?:static func|struct) (" + "|".join(names) + r")\b.*?^    \}"
        return "\n".join(match[0].replace("private static func", "static func") for match in re.finditer(pattern, text))

    chat = re.search(r'(?ms)^            return \.record\(\[\n                "restriction":.*?^            \]\)', text)[0]
    destination.mkdir(exist_ok=True)
    output = destination / "StickerPanelRecords.swift"
    declarations = members(["packKey", "item", "sortedPremiumLast", "perLine", "headerHeight", "rows", "build",
                            "Built", "SearchData", "buildSearch", "categoryValue", "featuredValue"])
    constants = between("    static let mediaPrefix", "    struct Panel", "    static func ")
    layout = (repo / extra_paths[0]).read_text()
    fitted = re.search(r"(?ms)^    func aspectFitted\(_ size: CGSize\).*?^    \}", layout)[0]
    install_rows = ""
    if "static func rows(" in declarations:
        install_rows = between('        libraries.implement("stickerPanel.rows")', '        libraries.implementAction(')
    category = "return groups.map(categoryValue)" if "static func categoryValue(" in declarations else (
        between("                var groups = categories?.groups", "                return groups").replace(
            "var groups = categories?.groups ?? []", "var groups = groups")
        + "        return groups.map { group in\n"
        + between('                    .record([\n                        "id": .string(String(group.id))', "                }))")
        + "        }"
    )
    featured = "return featuredValue(count: count, loaded: loaded, unread: unread)" if "static func featuredValue(" in declarations else (
        next(line.strip()[len("update("):-1] for line in text.splitlines() if "snapshot.items.isEmpty" in line and "update(" in line)
        .replace("!snapshot.items.isEmpty", "count > 0").replace("snapshot.isLoaded", "loaded")
    )
    pack_arguments = "mode: mode, canCreate: canCreate, " if "canCreate: Bool, favLimit:" in declarations else ""
    if "recentLimit: Int" in declarations:
        pack_arguments += "recentLimit: recentLimit, "
    search_state = "categorySearch: categorySearch, relatedFinal: relatedFinal, remoteReady: remoteReady"
    pending = ""
    if "let loading: Bool" in declarations:
        pending = next(line.strip() for line in text.splitlines() if "let pending = isCategory" in line)
        pending = pending.replace("isCategory", "categorySearch").replace("related.1", "relatedFinal").replace("remote == nil", "!remoteReady")
        loading = next(line.strip().removeprefix("let loading = ") for line in text.splitlines() if "let loading = pending" in line)
        search_state = "loading: " + loading.replace("related.0", "related")
    output.write_text(f'''import Foundation
import LoomCore

extension CGSize {{
{fitted}
}}

enum StickerPanelRecords {{
{constants}
{declarations}

    static func installRows(_ libraries: LoomLibraries) {{
{install_rows}
    }}

    static func categories(_ groups: [Group], mode: EntertainmentViewControllerMode) -> [Value] {{
        guard mode != .selectAvatar else {{ return [] }}
{category}
    }}

    static func chat(stars: Int?) -> Value {{
        let restriction = ""
        let chatInteraction: FixtureChat? = FixtureChat(presentationSendPaidMessageStars: stars.map(FixtureChat.Stars.init))
{chat}
    }}

    static func featured(count: Int, loaded: Bool, unread: Bool) -> Value {{
        {featured}
    }}

    static func pack(_ info: StickerPackCollectionInfo, files: [TelegramMediaFile]) -> InstalledPack {{
        InstalledPack(info: info, items: files.map {{ item($0, section: "pack." + packKey(info.id)) }})
    }}

    static func search(sets: FoundStickerSets, related: [FoundStickerItem] = [], premium: [TelegramMediaFile] = [],
                       categorySearch: Bool = false, relatedFinal: Bool = true, remoteReady: Bool = true,
                       mode: EntertainmentViewControllerMode = .common) -> Value {{
        {pending}
        return buildSearch(.init(sets: sets, {search_state}, related: related, premium: premium), mode: mode).value
    }}

    static func packs(saved: [TelegramMediaFile?], recent: [TelegramMediaFile?], installed: [InstalledPack],
                      specific: (PeerSpecificStickerPackData, Peer)?, blocked: Bool, mode: EntertainmentViewControllerMode,
                      canCreate: Bool, recentLimit: Int = 20) -> Value {{
        let lists = [
            OrderedItemListView(items: recent.map {{ OrderedEntry(contents: .init(value: $0.map(RecentMediaItem.init))) }}),
            OrderedItemListView(items: saved.map {{ OrderedEntry(contents: .init(value: $0.map(SavedStickerItem.init))) }})
        ]
        return build(lists: lists, installedPacks: installed, specific: specific, premiumIsBlocked: blocked,
                     {pack_arguments}favLimit: 1, favPremiumLimit: 2).value
    }}
}}
''')
    notice = destination / "StickersPanelNotice.swift"
    match = re.search(r'(?ms)^        libraries\.implementAction\("stickerPanel\.favoriteLimitNotice"\).*?^        \}', text)
    action = match[0] if match else ""
    notice.write_text(f'''import LoomCore
import LoomUI

func installFavoriteNotice(_ libraries: LoomLibraries, context: NoticeContext) {{
{action}
}}
''')
    return [output, notice, path.parent / "Strings+EntertainmentUI.swift"]
