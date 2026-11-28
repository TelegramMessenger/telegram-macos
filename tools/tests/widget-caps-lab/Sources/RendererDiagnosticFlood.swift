import AppKit
import WidgetRenderXPC

func measureRendererDiagnosticFlood() {
    _ = NSApplication.shared
    let service = OutboundFloodService()
    let listener = NSXPCListener.anonymous()
    listener.delegate = service
    listener.resume()
    defer { listener.invalidate() }
    let savedEndpoint = RemoteWidgetRenderer.endpoint
    RemoteWidgetRenderer.endpoint = listener.endpoint
    defer { RemoteWidgetRenderer.endpoint = savedEndpoint }
    guard let renderer = RemoteWidgetRenderer(theme: "light", width: 320),
          let receiver = Mirror(reflecting: renderer).children.first(where: { $0.label == "receiver" })?.value as? WidgetRenderClientXPC else {
        check(false, "renderer diagnostic flood setup failed")
        return
    }
    defer { renderer.destroy() }
    renderer.send("outbound-marker")
    pump { service.hasMarker }
    check(service.hasMarker, "renderer diagnostic flood connection did not open")
    var delivered = 0
    var retainedBytes = 0
    var oversized = false
    renderer.onDiag = { kind, detail in
        delivered += 1
        retainedBytes += kind.utf8.count + detail.utf8.count
        oversized = oversized || kind.utf8.count > 128 || detail.utf8.count > 4096
    }
    let before = residentBytes()
    var peak = before
    var samples: [UInt64] = []
    for index in 0 ..< 48 {
        autoreleasepool {
            receiver.diag("k\(index)" + String(repeating: "\u{301}", count: 1 << 20), detail: "d\(index)" + String(repeating: "\u{302}", count: 1 << 20))
        }
        let resident = residentBytes()
        samples.append(resident)
        peak = max(peak, resident)
    }
    check(delivered == 0, "renderer diagnostic flood did not stall main delivery")
    pump { delivered >= 32 }
    let growth = peak > before ? peak - before : 0
    measurements["stalledRendererDiagnostics"] = ["callbacks": 48, "delivered": delivered, "retainedBytes": retainedBytes, "peakResidentGrowthBytes": growth, "residentBytesBefore": before, "residentBytesAfterEachCallback": samples]
    check(delivered == 32 && !oversized && retainedBytes <= 32 * (128 + 4096), "renderer diagnostics exceeded retained UTF-8 byte/count limits")
    check(before > 0 && growth <= 32 << 20, "stalled renderer diagnostic flood grew peak RSS by more than 32 MiB")
    withExtendedLifetime(service) {}
}
