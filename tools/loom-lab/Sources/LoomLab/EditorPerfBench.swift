import AppKit
import LoomBenchSupport
import LoomCompiler
import LoomCore
import LoomTelegram
@_spi(LoomTools) import LoomUI
import LoomTools
import LoomGalleryDemos

enum EditorPerfBench {
    static func run(check: Bool) -> Bool {
        let isolatedDefaults = UserDefaults(suiteName: "LoomLab.PerfBench.\(UUID().uuidString)") ?? .standard
        let layoutStore = LoomEditorLayoutStore(defaults: isolatedDefaults, prefix: "bench.")
        var lines: [String] = ["state count = 0", "VStack(spacing: 8) {"]
        for i in 0..<2000 {
            lines.append("    Text(\"Line \(i) value \\(count)\").font(.body).color(.accent).id(\"line_\(i)\")")
        }
        lines.append("}")
        let largeSource = lines.joined(separator: "\n")

        var config = LoomEditorConfiguration(title: "large.loom", source: largeSource, context: GalleryHost.context(), prelude: LoomPrelude.telegram, completion: GalleryHost.completion, themes: GalleryHost.themes)
        config.layoutStore = layoutStore
        let editor = LoomEditorView(config, frame: NSRect(x: 0, y: 0, width: 1320, height: 800))
        let window = NSWindow(contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        window.orderFrontRegardless()
        pump(0.15)

        let target = (editor.source as NSString).range(of: "Line 10 value")
        editor.select(NSRange(location: NSMaxRange(target), length: 0))
        pump(0.05)

        var typeSamples: [Double] = []
        let typedChars = Array(" abcdefghijklmnopqrstuvwxyz0123456789abcdefghijklm")
        for ch in typedChars {
            let t0 = CACurrentMediaTime()
            editor.replaceSource(in: NSRange(location: NSMaxRange(target), length: 0), with: String(ch), reveal: false)
            let dt = (CACurrentMediaTime() - t0) * 1000
            typeSamples.append(dt)
        }
        window.close()

        var previewSamples: [Double] = []
        for id in ["layout", "controls", "visuals"] {
            guard let page = LoomGallery.page(id) else { continue }
            var pageConfig = GalleryHost.configuration(page)
            pageConfig.layoutStore = layoutStore
            let pageEditor = LoomEditorView(pageConfig, frame: NSRect(x: 0, y: 0, width: 1320, height: 800))
            let pw = NSWindow(contentRect: pageEditor.frame, styleMask: [.titled], backing: .buffered, defer: false)
            pw.isReleasedWhenClosed = false
            pw.contentView = pageEditor
            pw.orderFrontRegardless()
            pump(0.1)
            for pass in 0..<10 {
                let t0 = CACurrentMediaTime()
                pageEditor.selectTheme(pass % 2)
                pageEditor.preview?.updateNow()
                let dt = (CACurrentMediaTime() - t0) * 1000
                previewSamples.append(dt)
            }
            pageEditor.releasePreviewRuntime()
            pw.close()
        }

        func percentile(_ values: [Double], _ q: Double) -> Double {
            let s = values.sorted()
            return s[max(0, min(s.count - 1, Int(ceil(Double(s.count) * q)) - 1))]
        }
        let typeP50 = percentile(typeSamples, 0.5)
        let typeP95 = percentile(typeSamples, 0.95)
        let typeMax = typeSamples.max() ?? 0
        let prevP50 = percentile(previewSamples, 0.5)
        let prevP95 = percentile(previewSamples, 0.95)
        let prevMax = previewSamples.max() ?? 0

        print(String(format: "editor typing (2003 lines, %d edits): p50 %.3f ms · p95 %.3f ms · max %.3f ms", typeSamples.count, typeP50, typeP95, typeMax))
        print(String(format: "preview update (layout/controls/visuals, %d updates): p50 %.3f ms · p95 %.3f ms · max %.3f ms", previewSamples.count, prevP50, prevP95, prevMax))

        weak var weakEditor: LoomEditorView?
        weak var weakPreview: LoomView?
        weak var weakRuntime: LoomRuntime?
        autoreleasepool {
            let items = GalleryHost.items().prefix(4).map { $0 }
            let browser = LoomEditorBrowserView(items: Array(items), selected: 0, frame: NSRect(x: 0, y: 0, width: 1320, height: 800), warmCapacity: 4, layoutStore: layoutStore)
            let bw = NSWindow(contentRect: browser.frame, styleMask: [.titled], backing: .buffered, defer: false)
            bw.isReleasedWhenClosed = false
            bw.contentView = browser
            bw.orderFrontRegardless()
            let deadline = CACurrentMediaTime() + 5
            while browser.editor?.preview == nil && CACurrentMediaTime() < deadline { pump(0.005) }
            weakEditor = browser.editor
            weakPreview = browser.editor?.preview
            weakRuntime = browser.editor?.preview?.runtime
            browser.select(1)
            let d2 = CACurrentMediaTime() + 5
            while browser.editor === weakEditor && CACurrentMediaTime() < d2 { pump(0.005) }
            browser.closeTab(at: 0)
            pump(0.05)
            browser.releaseAllEditors()
            bw.contentView = nil
            bw.close()
        }
        for _ in 0..<8 {
            autoreleasepool { pump(0.02) }
        }
        let released = weakEditor == nil && weakPreview == nil && weakRuntime == nil
        print("closed tab runtime released: \(released)")
        return !check || (typeP95 < 8.0 && prevP95 < 16.0 && released)
    }
}
