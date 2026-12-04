import AppKit
import LoomCore
import LoomUI

enum CardUpdateBench {
    static let source = """
    state data = ["rows": [], "separator": "separator", "width": 380]

    VStack(spacing: 0) {
        for r in data.rows key r.id {
            ZStack(alignment: .topLeading) {
                Text(r.label).font(.body).color(.secondary).lineLimit(1).margin(leading: 14, top: r.labelY)
                Text(r.value).font(.row).frame(width: r.textWidth, height: r.textHeight).margin(leading: 14, top: r.textY)
                if r.button != "" {
                    Rect().background(.accent).frame(width: 18, height: 18).margin(leading: data.width - 32, top: r.buttonY)
                }
                if r.border {
                    Rect().background(data.separator).frame(width: max(0, data.width - 28), height: 1).margin(leading: 14, top: r.height - 1)
                }
            }.frame(height: r.height).fillWidth().clip().id(r.id)
        }
    }.fillWidth()
    """

    static func row(_ i: Int, count: Int, value: String, tall: Bool) -> Value {
        let height = tall ? 74.0 : 56.0
        return .record([
            "id": .string("r\(i)"),
            "label": .string(["phone", "bio", "username", "birthday"][i % 4]),
            "value": .string(value),
            "labelY": .double(10),
            "textY": .double(28),
            "textWidth": .double(300),
            "textHeight": .double(height - 38),
            "height": .double(height),
            "button": .string(i % 2 == 0 ? "copy" : ""),
            "buttonY": .double(19),
            "border": .bool(i < count - 1),
            "plain": .string(value),
            "index": .int(i),
        ])
    }

    static func record(_ count: Int, changed: Int, flip: Bool, grows: Bool = true) -> Value {
        var rows: [Value] = []
        for i in 0..<count {
            let value = i == changed ? (flip ? "Product designer, notes on typography" : "Designer at a lab, writes about design") : "Row \(i) value"
            rows.append(row(i, count: count, value: value, tall: grows && i == changed && flip))
        }
        return .record(["rows": .list(rows), "separator": .string("separator"), "width": .double(380)])
    }

    static func side(rows: Int, updates: Int, grows: Bool) -> [String: Double] {
        let env = Runner.env(dark: false)
        let doc = try! LabLoom.compile(source)
        let height = CGFloat(rows) * 74
        let host = LabSide(origin: NSPoint(x: 40, y: 40), size: NSSize(width: 380, height: min(height, 900)), env: env)
        let view = LoomView(document: doc, context: LoomUIContext(theme: LabLoom.theme(env), localize: { $0 }), initialState: ["data": record(rows, changed: rows / 2, flip: false)], frame: NSRect(x: 0, y: 0, width: 380, height: height), trust: .app)
        view.shapesOffMain = false
        host.canvas.addSubview(view)
        view.updateNow()
        CATransaction.flush()
        pump(0.3)
        var flip = false
        for _ in 0..<4 {
            flip.toggle()
            view.runtime.set("data", record(rows, changed: rows / 2, flip: flip, grows: grows))
            view.updateNow()
            CATransaction.flush()
        }
        let records = (0..<updates).map { record(rows, changed: rows / 2, flip: $0 % 2 == 0 ? !flip : flip, grows: grows) }
        let evaluations0 = view.runtime.stats.evaluations
        let measures0 = view.layoutEngine.measureCount
        var samples: [Double] = []
        for r in records {
            autoreleasepool {
                let c0 = PerfSide.counts().0
                view.runtime.set("data", r)
                view.updateNow()
                CATransaction.flush()
                samples.append(PerfSide.counts().0 - c0)
            }
        }
        samples.sort()
        return [
            "updateMInstr": samples[samples.count / 2],
            "evaluations": Double(view.runtime.stats.evaluations - evaluations0) / Double(updates),
            "measures": Double(view.layoutEngine.measureCount - measures0) / Double(updates),
        ]
    }

    static let letSource: String = {
        let n = 24
        var lines = ["state model = [" + (0..<n).map { "\"f\($0)\": \"v\($0)\"" }.joined(separator: ", ") + ", \"tick\": 0]", "", "func label(v) = \"* \" + v", "", "VStack(spacing: 0) {"]
        for i in 0..<n { lines.append("    let l\(i) = label(model.f\(i))") }
        for i in 0..<n { lines.append("    Text(l\(i)).font(.body).lineLimit(1)") }
        lines.append("    Text(\"\\(model.tick)\").font(.body)")
        lines.append("}.fillWidth()")
        return lines.joined(separator: "\n")
    }()

    static func letModel(_ tick: Int) -> Value {
        var r: [String: Value] = ["tick": .int(tick)]
        for i in 0..<24 { r["f\(i)"] = .string("v\(i)") }
        return .record(r)
    }

    static func letSide(updates: Int) -> [String: Double] {
        let env = Runner.env(dark: false)
        let doc = try! LabLoom.compile(letSource)
        let host = LabSide(origin: NSPoint(x: 40, y: 40), size: NSSize(width: 380, height: 600), env: env)
        let view = LoomView(document: doc, context: LoomUIContext(theme: LabLoom.theme(env), localize: { $0 }), initialState: ["model": letModel(0)], frame: NSRect(x: 0, y: 0, width: 380, height: 600), trust: .app)
        view.shapesOffMain = false
        host.canvas.addSubview(view)
        view.updateNow()
        CATransaction.flush()
        pump(0.3)
        for t in 1...4 {
            view.runtime.set("model", letModel(t % 2))
            view.updateNow()
            CATransaction.flush()
        }
        let models = (0..<updates).map { letModel($0 % 2) }
        let evaluations0 = view.runtime.stats.evaluations
        var samples: [Double] = []
        for m in models {
            autoreleasepool {
                let c0 = PerfSide.counts().0
                view.runtime.set("model", m)
                view.updateNow()
                CATransaction.flush()
                samples.append(PerfSide.counts().0 - c0)
            }
        }
        samples.sort()
        return ["updateMInstr": samples[samples.count / 2], "evaluations": Double(view.runtime.stats.evaluations - evaluations0) / Double(updates)]
    }

    static let actionSource = """
    state rows = []
    state picked = 0

    on toggle(i) {
        rows[i].selected = !rows[i].selected
        picked = i
    }

    VStack(spacing: 0) {
        Text("\\(picked)").font(.body)
    }.fillWidth()
    """

    static func actionSide(rows count: Int, updates: Int) -> [String: Double] {
        let doc = try! LabLoom.compile(actionSource)
        let rows: [Value] = (0..<count).map { i in
            .record(["id": .string("r\(i)"), "title": .string("Row \(i)"), "subtitle": .string("details"), "count": .int(i), "selected": .bool(false), "muted": .bool(i % 3 == 0), "badge": .int(i % 7), "date": .double(Double(i)), "kind": .string("peer"), "online": .bool(i % 2 == 0)])
        }
        let runtime = LoomRuntime(document: doc, initialState: ["rows": .list(rows)], trust: .app)
        _ = runtime.flush()
        var samples: [Double] = []
        for k in 0..<updates {
            let c0 = PerfSide.counts().0
            runtime.handle("toggle", [.int((k * 37) % count)])
            _ = runtime.flush()
            samples.append(PerfSide.counts().0 - c0)
        }
        samples.sort()
        return ["updateMInstr": samples[samples.count / 2]]
    }

    static func run(rows: [Int], updates: Int, runs: Int) -> [String] {
        var lines = ["card-update: one field of the middle row changes (its text alternates between two cached values; `grows` also changes its height, so the rows below move), runtime.set + updateNow + CATransaction.flush, median of \(updates) updates, median of \(runs) runs"]
        for n in rows {
            for grows in [false, true] {
                let results = (0..<runs).map { _ in measure(rows: n, updates: updates, grows: grows) }
                func median(_ key: String) -> Double {
                    let v = results.compactMap { $0[key] }.sorted()
                    return v.isEmpty ? -1 : v[v.count / 2]
                }
                lines.append(String(format: "  rows %d%@: %.4f M instr per update, %.1f evaluations, %.1f measures", n, grows ? " grows" : "", median("updateMInstr"), median("evaluations"), median("measures")))
            }
        }
        return lines
    }

    private static func measure(rows: Int, updates: Int, grows: Bool) -> [String: Double] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        p.arguments = ["--card-update-side", String(rows), String(updates)] + (grows ? ["--grows"] : [])
        let pipe = Pipe()
        p.standardOutput = pipe
        try? p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        var r: [String: Double] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where line.hasPrefix("perf ") {
            let kv = line.dropFirst(5).split(separator: "=")
            if kv.count == 2, let d = Double(kv[1]) { r[String(kv[0])] = d }
        }
        return r
    }
}
