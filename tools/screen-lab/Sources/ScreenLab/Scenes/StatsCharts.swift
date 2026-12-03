import AppKit
import TGUIKit
import TelegramCore
import InputDataUI
import LoomCore
import LoomUI
import LoomCompiler
import LoomTelegram
import StatisticsUI

enum StatsChartsScene {
    static func prepare() {
        LabAccount.open()
        _ = binary
    }

    private struct Graph {
        let id: String
        let title: String
        let kind: String
        let type: ChartItemType
    }

    private static let graphs: [Graph] = [
        Graph(id: "growth", title: "Growth", kind: "lines", type: .lines),
        Graph(id: "hours", title: "Views by hours", kind: "step", type: .step),
        Graph(id: "sources", title: "New followers by source", kind: "bars", type: .bars),
        Graph(id: "languages", title: "Languages", kind: "pie", type: .pie),
    ]

    static func json(_ kind: String, count: Int = 60, phase: Int = 0) -> String {
        let interval: Int64 = count > 60 ? 300_000 : 86_400_000
        let axis = (0 ..< count).map { "\(Int64(1_700_000_000_000) + Int64($0) * interval)" }
        let column: String
        let series: Int
        var flags = ""
        switch kind {
        case "pie":
            column = "area"; series = 4; flags = ", \"percentage\": true, \"stacked\": true"
        case "bars":
            column = "bar"; series = 3; flags = ", \"stacked\": true"
        case "step":
            column = "step"; series = 2
        default:
            column = "line"; series = 2
        }
        let colors = ["#3497ED", "#F34C44", "#4BD964", "#FAC737"]
        let names = ["Joined", "Left", "Views", "Shares"]
        var columns = ["[\"x\", " + axis.joined(separator: ", ") + "]"]
        var types = ["\"x\": \"x\""]
        var nameList: [String] = []
        var colorList: [String] = []
        for s in 0 ..< series {
            let values = (0 ..< count).map { i in "\(max(1, 120 + 40 * s + Int(60 * sin(Double(i + s * 7 + phase) / 6.0)) + (i * 37 + s * 11) % 23))" }
            columns.append("[\"y\(s)\", " + values.joined(separator: ", ") + "]")
            types.append("\"y\(s)\": \"\(column)\"")
            nameList.append("\"y\(s)\": \"\(names[s])\"")
            colorList.append("\"y\(s)\": \"\(colors[s])\"")
        }
        return "{\"columns\": [" + columns.joined(separator: ", ") + "], \"types\": {" + types.joined(separator: ", ") + "}, \"names\": {" + nameList.joined(separator: ", ") + "}, \"colors\": {" + colorList.joined(separator: ", ") + "}" + flags + "}"
    }

    private static let data: [String: String] = Dictionary(uniqueKeysWithValues: graphs.map { ($0.id, json($0.kind)) })

    private static let longData = json("lines", count: 10_000)
    private static let updatedLongData = json("lines", count: 10_000, phase: 1)

    private static func states(_ variant: String, updated: Bool) -> [StatsGraph] {
        if variant == "long" || variant == "drag-long" {
            return [.Loaded(token: "growth", data: updated ? updatedLongData : longData)]
        }
        if variant == "drag" {
            return [.Loaded(token: "growth", data: data["growth"]!)]
        }
        return graphs.enumerated().map { index, graph in
            let loading = variant == "skeleton" ? !(updated && index == 0) : (index == graphs.count - 1 && !updated)
            return loading ? .OnDemand(token: graph.id) : .Loaded(token: graph.id, data: data[graph.id]!)
        }
    }

    static let source = """
    state charts = []
    Screen {
        for c in charts key c.id {
            SectionGap()
            Header(text: c.title)
            StatsChart(chart: c)
        }
        SectionGap()
    }
    """

    static let binary: Data = try! LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded()

    private static func records(_ charts: StatisticsLoomCharts, _ states: [StatsGraph]) -> Value {
        .list(zip(graphs, states).map { graph, state in
            var record = charts.update(graph.id, graph: state, type: graph.type)
            if case var .record(fields) = record {
                fields["title"] = .string(graph.title)
                record = .record(fields)
            }
            return record
        })
    }

    static func loom(_ variant: String) -> ScreenSide {
        let charts = StatisticsLoomCharts()
        let controller = LoomScreens.make(.binary(binary), environment: LabLoom.environment, account: nil, title: "Statistics", state: ["charts": records(charts, states(variant, updated: false))])
        guard let controller, let screen = controller as? LoomScreenController else {
            fatalError("LoomScreens.make returned nil")
        }
        var delivered = true
        return ScreenSide(controller: controller, content: screen, update: { [weak screen] in
            delivered = false
            let next = states(variant, updated: true)
            DispatchQueue.global(qos: .userInitiated).async {
                let value = records(charts, next)
                DispatchQueue.main.async {
                    screen?.set("charts", value)
                    delivered = true
                }
            }
        }, applied: { [weak screen] in
            delivered && screen?.loomView?.hasPendingUpdate != true
        })
    }
}
