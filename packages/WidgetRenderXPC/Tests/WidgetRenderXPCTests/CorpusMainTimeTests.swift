import AppKit
import XCTest
import WidgetSandbox
import WidgetSandboxNova
@testable import WidgetRenderXPC
@testable import WidgetRenderServer

final class CorpusMainTimeTests: XCTestCase {
    func testNoCorpusWidgetTripsTheMainTimeMeter() throws {
        guard ProcessInfo.processInfo.environment["WIDGET_CORPUS_MAIN_TIME"] != nil else {
            throw XCTSkip("set WIDGET_CORPUS_MAIN_TIME=1 to open every corpus widget through the service")
        }
        QuickJSBackend.useNovaEverywhere()
        let service = WidgetRenderService()
        service.requiresSandbox = false
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        RemoteWidgetRenderer.endpoint = listener.endpoint
        defer {
            listener.invalidate()
            RemoteWidgetRenderer.endpoint = nil
        }
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 420, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.orderFrontRegardless()
        defer { window.close() }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../third-party/widget-sandbox/corpus").standardized
        let lab = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../tools/perflab/TwidgetLab/widgets").standardized
        var files: [URL] = []
        for base in [root, lab] {
            let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)
            while let url = walker?.nextObject() as? URL {
                if url.pathExtension == "html", !url.path.contains("/attacks/") {
                    files.append(url)
                }
            }
        }
        files.sort { $0.path < $1.path }
        let seconds = Double(ProcessInfo.processInfo.environment["WIDGET_CORPUS_SECONDS"] ?? "") ?? 1.2
        var peaks: [(String, CFTimeInterval, CFTimeInterval)] = []
        var trips: [String] = []
        for file in files {
            guard let html = try? String(contentsOf: file, encoding: .utf8) else { continue }
            var made: RemoteWidgetRenderer?
            var options = WidgetHost.Options()
            options.maximumHeight = 600
            options.asyncValidation = true
            guard let host = try? WidgetHost(html: html, theme: WidgetTheme(), width: 400, options: options, rendererFactory: { _, theme, width in
                let renderer = RemoteWidgetRenderer(theme: theme, width: width)!
                made = renderer
                return renderer
            }) else { continue }
            host.view.frame = NSRect(x: 0, y: 0, width: 400, height: 600)
            window.contentView?.addSubview(host.view)
            var peakOne: CFTimeInterval = 0
            var peakTwo: CFTimeInterval = 0
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                if let meter = host.mainMeter {
                    let now = CACurrentMediaTime()
                    peakOne = max(peakOne, meter.usage(over: 1, now: now).time)
                    peakTwo = max(peakTwo, meter.usage(over: 2, now: now).time)
                }
            }
            let name = file.path.replacingOccurrences(of: root.path + "/", with: "").replacingOccurrences(of: lab.path + "/", with: "lab/")
            if host.mainMeter?.tripped == true || host.diagnostics.dead == WidgetHost.mainTimeReason || made?.deathReason?.contains("main thread") == true {
                trips.append(name)
            }
            peaks.append((name, peakOne, peakTwo))
            host.destroy()
            host.view.removeFromSuperview()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        let sorted = peaks.sorted { $0.1 > $1.1 }
        let ones = peaks.map { $0.1 }.sorted()
        let median = ones.isEmpty ? 0 : ones[ones.count / 2]
        print("CORPUS-MAIN \(peaks.count) widgets, \(trips.count) tripped \(trips), 1 s window after the open, median \(String(format: "%.1f", median * 1000)) ms, p95 \(String(format: "%.1f", (ones.isEmpty ? 0 : ones[ones.count * 95 / 100]) * 1000)) ms, max \(String(format: "%.1f", (ones.last ?? 0) * 1000)) ms")
        for entry in sorted.prefix(8) {
            print("CORPUS-MAIN top \(entry.0): 1 s \(String(format: "%.1f", entry.1 * 1000)) ms, 2 s \(String(format: "%.1f", entry.2 * 1000)) ms")
        }
        XCTAssertEqual(trips, [], "corpus widgets tripped the main-time meter")
    }
}
