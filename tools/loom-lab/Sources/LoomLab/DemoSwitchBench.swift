import AppKit
import LoomBenchSupport
import LoomTools
import LoomGalleryDemos

enum DemoSwitchBench {
    private struct Sample {
        let main: Double
        let ready: Double
        let selectInstructions: UInt64?
        let readyInstructions: UInt64?
    }

    static func run(check: Bool, programmatic: Bool) -> Bool {
        let ids = ["layout", "text", "controls", "visuals"]
        let allItems = GalleryHost.items()
        let items = ids.map { id in allItems[LoomGallery.pages.firstIndex { $0.id == id }!] }
        let size = NSSize(width: 1440, height: 820)
        let browser = LoomEditorBrowserView(items: items, frame: NSRect(origin: .zero, size: size))
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -12000, y: 40), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = browser
        window.orderFrontRegardless()
        defer { window.close() }
        func findSidebar(_ view: NSView) -> NSTableView? {
            if let table = view as? NSTableView, table.tableColumns.first?.identifier.rawValue == "item" { return table }
            return view.subviews.lazy.compactMap(findSidebar).first
        }
        let sidebar = findSidebar(browser)!
        let rows = (0..<sidebar.numberOfRows).filter {
            sidebar.delegate?.tableView?(sidebar, isGroupRow: $0) != true &&
            sidebar.delegate?.tableView?(sidebar, shouldSelectRow: $0) != false
        }
        precondition(rows.count == ids.count)
        print(programmatic ? "switch entry: browser.select" : "switch entry: sidebar selection")
        func ready(_ index: Int) -> Bool {
            browser.editor?.title == "Demo · \(items[index].title)" && browser.editor?.preview != nil
        }
        func settle(_ index: Int, until deadline: CFTimeInterval) {
            while !ready(index), CACurrentMediaTime() < deadline { pump(0.001) }
            precondition(ready(index), "preview failed to become ready: \(ids[index])")
        }
        settle(0, until: CACurrentMediaTime() + 10)
        pump(0.2)
        let startingFootprint = LoomBenchCounters.footprintKB()
        var cold: [Sample] = []
        var warm: [Sample] = []
        for pass in 0...10 {
            for index in [1, 2, 3, 0] {
                let first = pass == 0 && index != 0
                let sample = autoreleasepool {
                    let baseline = LoomBenchCounters.counters()?.instructions
                    let start = CACurrentMediaTime()
                    if programmatic {
                        browser.select(index)
                    } else {
                        sidebar.selectRowIndexes(IndexSet(integer: rows[index]), byExtendingSelection: false)
                        sidebar.scrollRowToVisible(rows[index])
                    }
                    browser.layoutSubtreeIfNeeded()
                    let main = (CACurrentMediaTime() - start) * 1000
                    let mainEnd = LoomBenchCounters.counters()?.instructions
                    settle(index, until: start + 10)
                    let total = (CACurrentMediaTime() - start) * 1000
                    let readyEnd = LoomBenchCounters.counters()?.instructions
                    func delta(_ last: UInt64?) -> UInt64? { baseline.flatMap { before in last.map { $0 - before } } }
                    let result = Sample(main: main, ready: total, selectInstructions: delta(mainEnd), readyInstructions: delta(readyEnd))
                    print(String(format: "%@ %@ %.3f ms main %.3f ms ready %@ select insn %@ ready insn",
                                 first ? "first" : "repeat", ids[index], main, total,
                                 result.selectInstructions.map(String.init) ?? "unavailable",
                                 result.readyInstructions.map(String.init) ?? "unavailable"))
                    pump(0.02)
                    return result
                }
                if first { cold.append(sample) } else { warm.append(sample) }
            }
        }
        pump(0.2)
        func percentile(_ samples: [Double], _ q: Double) -> Double {
            let sorted = samples.sorted()
            return sorted[max(0, Int(ceil(Double(sorted.count) * q)) - 1)]
        }
        for (label, samples) in [("first", cold), ("repeat", warm)] {
            print(String(format: "%@: main p50 %.3f, p95 %.3f ms · ready p50 %.3f, p95 %.3f ms · select %.3f, ready %.3f Minsn p50",
                         label, percentile(samples.map(\.main), 0.5), percentile(samples.map(\.main), 0.95),
                         percentile(samples.map(\.ready), 0.5), percentile(samples.map(\.ready), 0.95),
                         percentile(samples.map { Double($0.selectInstructions ?? 0) / 1e6 }, 0.5),
                         percentile(samples.map { Double($0.readyInstructions ?? 0) / 1e6 }, 0.5)))
        }
        print(String(format: "footprint delta %.0f KB", LoomBenchCounters.footprintKB() - startingFootprint))
        return !check || (percentile(warm.map(\.main), 0.95) < 16 && percentile(cold.map(\.ready), 0.95) < 100)
    }
}
