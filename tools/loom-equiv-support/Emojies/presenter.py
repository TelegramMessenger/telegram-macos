import re

extra_paths = [f"packages/TelegramUtils/Sources/TelegramUtils/{name}.swift" for name in ["TimeFormatting", "Strings+TelegramUtils"]]


def section(text, start, end):
    begin = text.index(start)
    return text[begin:text.index(end, begin)]


def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    source = path.read_text()
    support = (path.parent / "EmojiesSupport.swift").read_text()
    root = repo
    formatting, accessors = [(root / name).read_text() for name in extra_paths]
    duration = section(formatting, "public enum TimeIntervalUnit:", "public func timerText(")
    timer = section(accessors, "    enum timer {", "\n    }") + "\n    }"
    segment = section(support, "public enum EmojiSegment:", "public let emojiesInstance")
    start = "        let segmentTitleKeys:" if "        let segmentTitleKeys:" in source else "        let segmentsValue:"
    segments = section(source, start, "        let categoriesValue:")
    status = section(source, "                    if mode == .status {\n", "                    let statuses =")
    status = status.replace("state.peer?.peer.emojiStatus?.expirationDate", "expirationDate").replace("context.timestamp", "now")
    search = [line.strip() for line in source.splitlines() if any(f'appendRow(.record(["id": .string("{key}")' in line for key in ["search_e_stick", "search_ae_stick"])]
    assert len(search) == 2
    reaction = section(source, "                    if !recent.isEmpty {\n", "                        let records = recent.map")
    unicode = section(source, "                let segId = Int(key.rawValue)", "                let mapped:")
    collectibles = next(line for line in source.splitlines() if 'appendRow(makeAnimatedBlockRecord(id: "collectibles"' in line)
    effects = re.search(r'title: (.*?), shortName:.*?items: stickerItems, installed: true, isBig: (\w+)', next(line for line in source.splitlines() if 'items: stickerItems, installed: true' in line))
    pack_gap = section(source, '            let tabId = "pack_\\(packId)"', "            let isPackPremium =")
    block = section(source, "            let blockValue = makeAnimatedBlockRecord(", "            freshPackBlocks[packId] =")
    make_block = section(source, "    private func makeAnimatedBlockRecord(", "    private func registerPackTabMedia(")
    duration_library = section(source, '        libraries.implement("emojies.duration")', '        libraries.implement("emojies.skinVariants")')
    expiry_text = 'var statusExpiryText = ""' if "var statusExpiryText" in source else ""
    destination.mkdir(exist_ok=True)
    output = destination / "EmojiRowsPresenter.swift"
    output.write_text(f'''import Foundation
import Localization
import LoomCore

private enum TimeStrings {{
{timer}
}}
{duration.replace("L.timer.", "TimeStrings.timer.")}
{segment}
func installDuration(_ libraries: LoomLibraries) {{
{duration_library}
}}
extension EmojiRows {{
    func segments() -> [Value] {{
        let blackTag = "plain", themeTag = "0:l"
{segments}
        return segmentsValue
    }}

    func appendSearchHeaders() {{
        {search[0]}
        {search[1]}
    }}

    func appendReactions(containsCustom: Bool) {{
        let recent = [1]
{reaction}
        }}
    }}

    func appendStatus(expirationDate: Int32?, now: Int32) {{
        {expiry_text}
{status}
    }}

    func appendSegment(_ key: EmojiSegment, recentAnimated: [Int]) {{
        let tabId = key == .Recent ? "recent" : "segments"
{unicode}
    }}

    func appendCollectibles() {{
        let records = [item], h: CGFloat = 62
{collectibles}
    }}

    func appendPack(id packId: String, index i: Int, title: String, group: Bool, big: Bool) {{
        let section = EmojiPackFixture(info: PackInfo(title: title), groupEmojiPack: group, isBig: big)
        let blockId = "pack_" + packId
        let isPackPremium = false, userIsPremium = true, collapsible = false
        let actionKind = "", totalCount = 1, itemRecords = [item]
{pack_gap}
{block}
        appendRow(blockValue, id: blockId, tabId: tabId, segmentId: 0, height: 27)
    }}

    func appendEffects(index: Int) {{
        appendPack(id: "1", index: index, title: {effects[1]}, group: false, big: {effects[2]})
    }}
{make_block}
}}
''')
    return [output, path.parent / "Strings+EntertainmentUI.swift"]
