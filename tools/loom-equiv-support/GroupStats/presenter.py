import re


stats = "packages/StatisticsUI/Sources/StatisticsUI"
extra_paths = [
    f"{stats}/ChartItemType.swift",
    f"{stats}/ChannelOverviewItem.swift",
    f"{stats}/StatisticsLoomCharts.swift",
    f"{stats}/StatisticsOverviewLoomLibrary.swift",
    "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift",
    "packages/LoomNative/Sources/LoomNative/Support/NativeAccessibility.swift",
    "packages/TelegramUtils/Sources/TelegramUtils/InputDataSupportTypes.swift",
]


def section(text, start, *ends):
    begin = text.index(start)
    end = min(text.index(marker, begin + len(start)) for marker in ends if marker in text[begin + len(start):])
    return text[begin:end]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    chart_type, overview_item, charts, overview, numbers, accessibility, dates = [
        (repo / path).read_text() for path in extra_paths
    ]
    graph_sources = section(library, "            let graphSources:", "            var requested:", "            let signal =")
    graph_sources = re.sub(r"statsContext\.load\w+", "{}", graph_sources)
    graph_init = "Graph(id: source.id, value: stats[keyPath: source.value], type: source.type)"
    if "let titleKey: String" in library:
        graph_init = graph_init.replace("value:", "titleKey: source.titleKey, value:", 1)
    start = library.index("enum GroupStatsLoomLibrary {")
    live_start = library.index("    static func make(", start)
    live_end = library.index("\n    }\n", live_start) + len("\n    }\n")
    presenter = library[start:live_start] + library[live_end:library.rindex("}")]
    presenter += """
    static func fixtureValue(_ stats: GroupStats?, peers: [PeerId: Peer], timeZone: TimeZone) -> Value {
        dateFormatter.timeZone = timeZone
        let charts = StatisticsLoomCharts()
        guard let stats else { return Snapshot().record(charts: charts, loadDetails: { _, _ in .complete() }) }
GRAPH_SOURCES
        let graphs = graphSources.map { source in GRAPH_INIT }
        var value: Value = .null
        _ = snapshot(stats, graphs: graphs, postbox: Postbox(peers: peers)).start(next: {
            value = $0.record(charts: charts, loadDetails: { _, _ in .complete() })
        })
        return value
    }
}
""".replace("GRAPH_SOURCES", graph_sources).replace("GRAPH_INIT", graph_init)
    code = "\n".join([
        "import Cocoa\nimport LoomCore\nimport LoomUI\nimport SwiftSignalKit\nimport Localization\n",
        chart_type,
        section(overview_item, "public struct ChannelOverviewItem", "public extension StatsPercentValue"),
        "extension Int {\n" + section(numbers, "    func prettyFormatter(_ n: Int,", "    var separatedNumber:") + "}\n",
        "enum TGUIKitAccessibility {\n" + section(accessibility, "    public static let spokenTextAttribute", "    public static func isVisuallyHidden") + "}\n",
        charts[charts.index("public final class StatisticsLoomCharts"):],
        overview[overview.index("enum StatisticsOverviewLoomLibrary"):],
        section(dates, "public let dateFormatter:", "public protocol PeerMediaSearchable"),
        presenter,
    ])
    destination.mkdir(exist_ok=True)
    output = destination / files[0]
    output.write_text(code.replace("public extension StatsValue", "extension StatsValue"))
    return [output]
