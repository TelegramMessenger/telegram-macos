import Foundation

struct Report {
    let runs: Int
    let count: Int
    let warm: Bool

    static let rows: [(key: String, unit: String, gated: Bool)] = [
        ("openFirst", "ms", false), ("openFirstMainCPU", "ms", true), ("openFirstMInstr", "M", true), ("settleFirstMainCPU", "ms/0.5s", false), ("settleFirstMInstr", "M", false),
        ("open", "ms", true), ("openMainCPU", "ms", true), ("openCPU", "ms", false), ("openMInstr", "M", true), ("openMCycles", "M", false),
        ("settleMainCPU", "ms/0.5s", true), ("settleCPU", "ms/0.5s", false), ("settleMInstr", "M", true),
        ("update", "ms", true), ("updateMainCPU", "ms", true), ("updateCPU", "ms", false), ("updateMInstr", "M", true), ("updateMCycles", "M", false),
        ("afterMainCPU", "ms/0.5s", true), ("afterCPU", "ms/0.5s", false), ("afterMInstr", "M", true),
        ("memoryFirst", "KB", false), ("memory", "KB", true), ("layers", "", false), ("views", "", false), ("contentLayers", "", false), ("contentViews", "", false),
        ("idleCPU", "ms/2s", false),
    ]

    func side(_ side: String, scene: String, variant: String) -> [String: Double] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        p.arguments = ["--perf-side", side, scene, variant, String(count)] + (warm ? ["--warm"] : [])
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
        if p.terminationStatus != 0 { r["crashed"] = 1 }
        return r
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    func run(scene: ScreenScene, variant: String) -> ([String], Bool) {
        var legacy: [[String: Double]] = [], loom: [[String: Double]] = []
        for r in 0..<runs {
            let order = scene.legacy == nil ? ["loom"] : r % 2 == 0 ? ["legacy", "loom"] : ["loom", "legacy"]
            for s in order {
                let result = side(s, scene: scene.name, variant: variant)
                if s == "legacy" { legacy.append(result) } else { loom.append(result) }
            }
        }
        if scene.legacy == nil {
            var lines = ["\(scene.name)/\(variant): Release, \(runs) runs x \(count) screens per process, median; loom only"]
            for row in Report.rows {
                guard let b = Report.median(loom.compactMap { $0[row.key] }) else { continue }
                lines.append(String(format: "  %@: %.3f %@", row.key, b, row.unit))
            }
            let released = Report.median(loom.compactMap { $0["released"] }) ?? 0
            lines.append(String(format: "  released after close: loom %.0f%%", released * 100))
            let broken = loom.contains { ($0["failed"] ?? 0) > 0 || ($0["crashed"] ?? 0) > 0 || $0.isEmpty }
            if broken { lines.append("  ERROR: a run crashed, or a screen never opened or never applied its update") }
            if released < 1 { lines.append("  ERROR: the Loom screen is not released after close") }
            let pass = !broken && released >= 1
            lines.append(pass ? "  gate: pass" : "  gate: FAIL")
            return (lines, pass)
        }
        var lines = ["\(scene.name)/\(variant): Release, \(runs) runs x \(count) screens per process, median\(warm ? ", other side opened first (--warm)" : ""); legacy vs loom"]
        var slower: [String] = []
        for row in Report.rows {
            guard let a = Report.median(legacy.compactMap { $0[row.key] }), let b = Report.median(loom.compactMap { $0[row.key] }) else { continue }
            let ratio = a > 0 ? String(format: " (%.2fx)", b / a) : ""
            let worse = row.key == "memory" ? b > a : b >= a && a > 0
            let mark = row.gated && worse ? "  <- not faster" : ""
            if row.gated && worse { slower.append(row.key) }
            lines.append(String(format: "  %@: %.3f vs %.3f %@%@%@", row.key, a, b, row.unit, ratio, mark))
        }
        let released = Report.median(loom.compactMap { $0["released"] }) ?? 0
        let legacyReleased = Report.median(legacy.compactMap { $0["released"] }) ?? 0
        lines.append(String(format: "  released after close: legacy %.0f%%, loom %.0f%%", legacyReleased * 100, released * 100))
        let broken = (legacy + loom).contains { ($0["failed"] ?? 0) > 0 || ($0["crashed"] ?? 0) > 0 || $0.isEmpty }
        if broken { lines.append("  ERROR: a run crashed, or a screen never opened or never applied its update") }
        if released < 1 { lines.append("  ERROR: the Loom screen is not released after close") }
        let pass = slower.isEmpty && !broken && released >= 1
        lines.append(pass ? "  gate: pass" : "  gate: FAIL" + (slower.isEmpty ? "" : " (not faster: \(slower.joined(separator: ", ")))"))
        return (lines, pass)
    }
}
