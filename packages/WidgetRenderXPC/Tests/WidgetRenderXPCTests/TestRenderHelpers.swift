import AppKit
import IOSurface
import PlatformServices
import PlatformMac
import XCTest
import WidgetSandbox
import WidgetSandboxNova
@testable import WidgetRenderXPC
@testable import WidgetRenderServer

final class WidgetHelperRig {
    let helpers = HeadlessIsolatedHelpers()
    let service: IsolatedService
    let channels: IsolatedChannels
    var launches: Int { helpers.launchCount(of: WidgetServiceHelper.name) }

    init(_ accept: @escaping (IsolatedChannel) -> IsolatedChannel.Handlers? = { _ in nil }) {
        let service = IsolatedTransport(helper: WidgetServiceHelper.helper, backend: helpers)
        self.service = service
        channels = WidgetServiceHelper.channels { service }
        helpers.handleChannels(WidgetServiceHelper.name) { WidgetServiceHelper.host { $0 == .renderer ? accept($1) : nil } }
    }

    convenience init(_ renders: WidgetRenderService) {
        self.init { renders.renderer(on: $0) }
    }

    func crash() { helpers.crash(WidgetServiceHelper.name) }
}

final class StubRenderService: WidgetRenderServiceXPC {
    private(set) lazy var rig = WidgetHelperRig { [weak self] _ in
        IsolatedChannel.Handlers(onMessage: { message in
            if let self { XCTAssertTrue(WidgetRenderChannel.receive(message, for: self)) }
        }, onEnd: {})
    }
    private let lock = NSLock()
    private var received: [String] = []
    var onSend: ((String) -> Void)?
    var onPrewarm: (() -> Void)?

    var messages: [String] {
        lock.lock()
        defer { lock.unlock() }
        return received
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

final class MainWatch {
    private var timer: Timer?
    private var last = CACurrentMediaTime()
    private(set) var worst: CFTimeInterval = 0

    func start() {
        last = CACurrentMediaTime()
        let timer = Timer(timeInterval: 0.001, repeats: true) { [weak self] _ in
            guard let self = self else {
                return
            }
            let now = CACurrentMediaTime()
            self.worst = max(self.worst, now - self.last)
            self.last = now
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
    }
}

func drainMainGap(_ seconds: TimeInterval, until condition: (() -> Bool)? = nil) -> CFTimeInterval {
    let watch = MainWatch()
    watch.start()
    let end = Date().addingTimeInterval(seconds)
    while Date() < end && !(condition?() ?? false) {
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
    watch.stop()
    return watch.worst
}

extension PlatformServices.PlatformImage {
    var tiffRepresentation: Data? { nsImage.tiffRepresentation }
}

func opaquePixelCount(_ image: PlatformServices.PlatformImage?) -> Int {
    guard let cgImage = image?.cgImage, let data = cgImage.dataProvider?.data else {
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

extension RemoteWidgetRenderer {
    convenience init(channels: IsolatedChannels, theme: String, width: CGFloat, selectsTextByDefault: Bool) {
        self.init(channels: channels, host: Platform.current.makeRemoteWidgetHost(width: width)!, theme: theme, width: width, selectsTextByDefault: selectsTextByDefault)
    }
}

class WidgetRenderTestCase: XCTestCase {
    var rig: WidgetHelperRig!
    var service: WidgetRenderService!
    var window: NSWindow!

    override class func setUp() {
        super.setUp()
        QuickJSBackend.useNovaEverywhere()
    }

    override func setUpWithError() throws {
        service = WidgetRenderService()
        service.requiresSandbox = false
        rig = WidgetHelperRig(service)
        RemoteWidgetRenderer.channels = rig.channels
        window = makeTestWindow()
    }

    override func tearDownWithError() throws {
        window.orderOut(nil)
        window.close()
        RemoteWidgetRenderer.channels = nil
        rig = nil
    }
}
