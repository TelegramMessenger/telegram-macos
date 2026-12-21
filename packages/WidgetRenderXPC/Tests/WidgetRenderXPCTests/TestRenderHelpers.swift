import AppKit
import CoreVideo
import IOSurface
import XCTest
import WidgetSandbox
import WidgetSandboxNova
@testable import WidgetRenderXPC
@testable import WidgetRenderServer

final class StubRenderService: NSObject, NSXPCListenerDelegate, WidgetRenderServiceXPC {
    let listener = NSXPCListener.anonymous()
    private let lock = NSLock()
    private var received: [String] = []
    var serverConnection: NSXPCConnection?
    var onSend: ((String) -> Void)?
    var onPrewarm: (() -> Void)?

    var messages: [String] {
        lock.lock()
        defer { lock.unlock() }
        return received
    }

    override init() {
        super.init()
        listener.delegate = self
        listener.resume()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        serverConnection = connection
        connection.exportedInterface = WidgetRenderXPCInterface.service()
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func open(theme: String, width: Double, scale: Double, settings: Data, reply: @escaping (String?) -> Void) { reply(nil) }
    func prewarm(width: Double, scale: Double) { onPrewarm?() }
    func load() {}
    func send(_ json: String) {
        lock.lock()
        received.append(json)
        lock.unlock()
        onSend?(json)
    }
    func setTheme(_ theme: String) {}
    func setVisible(_ visible: Bool) {}
    func setSize(width: Double, height: Double, scale: Double) {}
    func setViewport(top: Double, height: Double) {}
    func update(settings: Data) {}
    func input(_ event: Data) {}
    func ask(_ request: Data, reply: @escaping (Data) -> Void) { reply(Data()) }
    func shown(frame: Int) {}
    func destroy() {}
}

final class StubPayloadService: NSObject, NSXPCListenerDelegate, WidgetPayloadServiceXPC {
    let listener = NSXPCListener.anonymous()
    var replyText: String
    var shouldDropFirst: Bool

    init(replyText: String = "<div>ok</div>", dropFirst: Bool = false) {
        self.replyText = replyText
        self.shouldDropFirst = dropFirst
        super.init()
        listener.delegate = self
        listener.resume()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: WidgetPayloadServiceXPC.self)
        connection.exportedObject = self
        connection.resume()
        if shouldDropFirst {
            shouldDropFirst = false
            connection.invalidate()
        }
        return true
    }

    func decodePayload(_ payload: Data, gzipOnly: Bool, reply: @escaping (String?) -> Void) {
        reply(replyText)
    }
}

func makeTestWindow(width: CGFloat = 400, height: CGFloat = 600) -> NSWindow {
    let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.alphaValue = 0.01
    window.ignoresMouseEvents = true
    window.contentView?.wantsLayer = true
    window.orderFrontRegardless()
    return window
}

func makeTestSurface(_ width: Int, _ height: Int) -> IOSurface {
    IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .bytesPerRow: width * 4, .pixelFormat: kCVPixelFormatType_32BGRA])!
}

@discardableResult
func spinMain(until condition: () -> Bool, timeout: TimeInterval = 20, step: TimeInterval = 0.02) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(step))
    }
    return condition()
}

func drainMainGap(_ seconds: TimeInterval, until condition: (() -> Bool)? = nil) -> CFTimeInterval {
    var worst: CFTimeInterval = 0
    var last = CACurrentMediaTime()
    let timer = Timer(timeInterval: 0.001, repeats: true) { _ in
        let now = CACurrentMediaTime()
        worst = max(worst, now - last)
        last = now
    }
    RunLoop.main.add(timer, forMode: .common)
    let end = Date().addingTimeInterval(seconds)
    while Date() < end && !(condition?() ?? false) {
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
    timer.invalidate()
    return worst
}

func opaquePixelCount(_ image: NSImage?) -> Int {
    guard let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil), let data = cgImage.dataProvider?.data else {
        return 0
    }
    let bytes = [UInt8](data as Data)
    var count = 0
    let row = cgImage.bytesPerRow
    for y in stride(from: 0, to: cgImage.height, by: 2) {
        for x in stride(from: 0, to: cgImage.width, by: 2) where bytes[y * row + x * 4 + 3] > 0 {
            count += 1
        }
    }
    return count
}

func makeRemoteHost(_ html: String, in window: NSWindow? = nil, height: CGFloat = 300, maxHeight: CGFloat = 600, asyncValidation: Bool = false, visible: Bool = true) throws -> (WidgetHost, RemoteWidgetRenderer) {
    var made: RemoteWidgetRenderer?
    var options = WidgetHost.Options()
    options.maximumHeight = maxHeight
    options.asyncValidation = asyncValidation
    options.visible = visible
    let host = try WidgetHost(html: html, theme: WidgetTheme(), width: 320, options: options, rendererFactory: { _, theme, width in
        let renderer = RemoteWidgetRenderer(theme: theme, width: width)!
        made = renderer
        return renderer
    })
    host.view.frame = NSRect(x: 0, y: 0, width: 320, height: height)
    window?.contentView?.addSubview(host.view)
    return (host, try XCTUnwrap(made))
}

func widgetTaskBytes<T>(_ type: T.Type, flavor: task_flavor_t, field: KeyPath<T, UInt64>) -> UInt64 {
    let size = MemoryLayout<integer_t>.stride
    var words = [integer_t](repeating: 0, count: MemoryLayout<T>.size / size)
    var count = mach_msg_type_number_t(words.count)
    guard task_info(mach_task_self_, flavor, &words, &count) == KERN_SUCCESS,
          let offset = MemoryLayout<T>.offset(of: field), offset / size + 1 < count else { return 0 }
    let index = offset / size
    return UInt64(UInt32(bitPattern: words[index])) | UInt64(UInt32(bitPattern: words[index + 1])) << 32
}

func testFootprintBytes() -> Int {
    Int(widgetTaskBytes(task_vm_info_data_t.self, flavor: task_flavor_t(TASK_VM_INFO), field: \.phys_footprint))
}

func testLiveMallocBytes() -> Int {
    var stats = malloc_statistics_t()
    malloc_zone_statistics(nil, &stats)
    return Int(stats.size_in_use)
}
