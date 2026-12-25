import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest
#if os(Linux)
#if canImport(Musl)
import Musl
#elseif canImport(Glibc)
import Glibc
#endif
#endif

final class LinuxX11DesktopTests: XCTestCase {
    private final class MockWindow: PlatformWindow {
        let windowNumber: Int
        let frame = CGRect(x: 0, y: 0, width: 0, height: 0)
        let isKeyWindow = false
        let canBecomeKey = true
        let backingScaleFactor: CGFloat = 1
        let visibleScreenFrame: CGRect? = nil
        let contentHost: PlatformHost? = nil
        let pointerLocation = CGPoint(x: 0, y: 0)
        let isExposed = true
        init(_ number: Int) { self.windowNumber = number }
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        @discardableResult func setCaptureExclusion(_ rect: CGRect?) -> Bool { false }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? { nil }
    }

    private final class MockApplicationHost: LinuxApplicationHost {
        var windows: [AnyObject] = []
        var states: [Int: PlatformWindowState] = [:]
        var badge: String?
        var icon: PlatformApplicationIcon?
        var isRightToLeft = false
        var effectiveAppearance = PlatformAppearance.dark
        var accentColor: PlatformDeviceRGBA?
        let deviceModelName = "Linux"
        func run(_ application: LinuxApplication) {}
        func quit() {}
        func dispatchModalEvent(for window: AnyObject) -> Bool { false }
        func sendAction(named name: String, from sender: AnyObject?) -> Bool { false }
        func hide() {}
        func setActivationPolicy(_ policy: PlatformActivationPolicy) {}
        func activate(force: Bool) {}
        func requestAttention(critical: Bool) -> Int { 0 }
        func makeStatusItem() -> PlatformStatusItem? { nil }
        func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func windowState(_ window: AnyObject) -> PlatformWindowState {
            guard let platformWindow = window as? PlatformWindow else { return PlatformWindowState() }
            return states[platformWindow.windowNumber] ?? PlatformWindowState(isMinimized: false, isOrderedIn: true)
        }
        func windowHit(at point: CGPoint) -> PlatformWindowHit? { nil }
        func observeWindow(_ window: AnyObject, events: [PlatformWindowEvent], handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func competingWindow(excluding window: AnyObject?) -> PlatformWindow? { nil }
        func relaunchAfterExit() throws {}
        func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance) -> PlatformColor {
            PlatformColor(red: 0, green: 0, blue: 0)
        }
    }

    private final class MockDisplaySource: LinuxDisplaySource {
        let monitors: [LinuxMonitor]
        init(_ monitors: [LinuxMonitor]) { self.monitors = monitors }
        func currentMonitors() -> [LinuxMonitor] { monitors }
        func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    private final class MockWindowSource: LinuxWindowSource, LinuxWindowStacking {
        var hit: Int = 0
        var lastPoint: CGPoint?
        var lastBelow: Int?
        func window(_ handle: UInt) -> LinuxWindowDetails? { nil }
        func windowNumber(at screenPoint: CGPoint, below number: Int, in layout: LinuxDisplayLayout) -> Int {
            lastPoint = screenPoint
            lastBelow = number
            return hit
        }
    }

    func testScaleAndClassNameParsing() {
        XCTAssertEqual(LinuxX11Display.scale(fromResources: nil), 1)
        XCTAssertEqual(LinuxX11Display.scale(fromResources: "Xcursor.size: 24\nXft.dpi: 192\n"), 2)
        XCTAssertEqual(LinuxX11Display.scale(fromResources: "  Xft.dpi:\t144"), 1.5)
        XCTAssertEqual(LinuxX11Display.scale(fromResources: "Xft.dpi: 9999"), 1)
        XCTAssertEqual(LinuxX11Display.scale(fromResources: "Xft.dpi: invalid"), 1)
        XCTAssertEqual(LinuxX11Display.className([UInt8]("xterm\0XTerm\0".utf8)[...]), "XTerm")
        XCTAssertEqual(LinuxX11Display.className([UInt8]("editor\0\0".utf8)[...]), "editor")
        XCTAssertNil(LinuxX11Display.className([][...]))
    }

    func testScreensStoreAndApplicationWindowListingForwardStacking() {
        let display = MockDisplaySource([LinuxMonitor(name: "DP-1", geometry: LinuxRect(x: 0, y: 0, width: 1920, height: 1080), isPrimary: true)])
        let windows = MockWindowSource()
        windows.hit = 42
        let screens = LinuxScreens(source: display, windows: windows)
        XCTAssertEqual(screens.windowNumber(at: CGPoint(x: 100, y: 200), below: 7), 42)
        XCTAssertEqual(windows.lastPoint, CGPoint(x: 100, y: 200))
        XCTAssertEqual(windows.lastBelow, 7)

        let host = MockApplicationHost()
        let first = MockWindow(10), second = MockWindow(20), hidden = MockWindow(30)
        host.windows = [first, second, hidden]
        host.states[30] = PlatformWindowState(isMinimized: false, isOrderedIn: false)
        var sequence = [30, 20]
        let app = LinuxApplication(host: host, windowNumberAt: { _, _ in sequence.isEmpty ? 0 : sequence.removeFirst() })
        XCTAssertEqual(app.window(number: 20)?.windowNumber, 20)
        XCTAssertNil(app.window(number: 99))
        XCTAssertTrue(app.receiver(at: CGPoint(x: 10, y: 20), below: first) === second)
    }

    #if os(Linux)
    func testLiveX11ServerDisplaysWindowInfoAndStacking() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let display = LinuxX11Display(environment: environment),
              let server = LinuxX11ShareServer(environment: environment),
              let client = X11TestClient.connect(display: display.number) else {
            throw XCTSkip("No reachable local X11 server")
        }
        defer { client.close() }
        let monitors = server.currentMonitors()
        guard !monitors.isEmpty else {
            throw XCTSkip("Local X11 server reported no monitors")
        }
        let observation = server.observeDisplayChanges {}
        defer { observation.cancel() }

        let bottom = client.createWindow(x: 120, y: 120, width: 320, height: 240, pid: 1234, title: "Bottom", wmClass: "app\0BottomApp\0", extents: [4, 4, 24, 4])
        let top = client.createWindow(x: 160, y: 160, width: 220, height: 180, pid: 5678, title: "Top", wmClass: "app\0TopApp\0", extents: [0, 0, 0, 0])
        defer {
            client.destroyWindow(top)
            client.destroyWindow(bottom)
            client.sync()
        }
        client.mapWindow(bottom)
        client.mapWindow(top)
        client.raiseWindow(top)
        client.sync()
        guard client.waitUntilMapped(bottom), client.waitUntilMapped(top) else {
            throw XCTSkip("Window manager did not map test windows")
        }

        let bottomDetails = try XCTUnwrap(server.window(UInt(bottom)))
        XCTAssertEqual(bottomDetails.window.processIdentifier, 1234)
        XCTAssertEqual(bottomDetails.window.applicationName, "BottomApp")
        XCTAssertEqual(bottomDetails.title, "Bottom")
        XCTAssertTrue(bottomDetails.window.isVisible)
        XCTAssertGreaterThanOrEqual(bottomDetails.frameBounds.width, 320)
        XCTAssertGreaterThanOrEqual(bottomDetails.frameBounds.height, 240)

        let topDetails = try XCTUnwrap(server.window(UInt(top)))
        let screens = LinuxScreens(source: server, windows: server)
        let deadline = Date().addingTimeInterval(5)
        var foundTopInfo = screens.windowInfo(number: Int(top))
        while foundTopInfo == nil, Date() < deadline {
            usleep(25_000)
            foundTopInfo = screens.windowInfo(number: Int(top))
        }
        let topInfo = try XCTUnwrap(foundTopInfo)
        XCTAssertEqual(topInfo.processIdentifier, 5678)
        XCTAssertEqual(topInfo.ownerName, "TopApp")
        XCTAssertEqual(topInfo.title, "Top")

        let hitPoint = CGPoint(x: topInfo.frame.origin.x + topInfo.frame.size.width * 0.5, y: topInfo.frame.origin.y + topInfo.frame.size.height * 0.5)
        XCTAssertEqual(screens.windowNumber(at: hitPoint, below: 0), Int(top))
        XCTAssertEqual(screens.windowNumber(at: hitPoint, below: Int(top)), Int(bottom))
        XCTAssertEqual(topDetails.window.processIdentifier, 5678)
    }

    private final class X11TestClient {
        private let fd: Int32
        private let root: UInt32
        private let idBase: UInt32
        private var nextID: UInt32 = 1
        private var atomPID: UInt32 = 0
        private var atomExtents: UInt32 = 0
        private var atomName: UInt32 = 0
        private var atomUTF8: UInt32 = 0

        private init(fd: Int32, root: UInt32, idBase: UInt32) {
            (self.fd, self.root, self.idBase) = (fd, root, idBase)
        }

        static func connect(display: Int) -> X11TestClient? {
            let fd = Foundation.socket(AF_UNIX, streamSocket, 0)
            guard fd >= 0, Foundation.connect(fd, HandoverSocket.address(of: "/tmp/.X11-unix/X\(display)"), socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 else {
                if fd >= 0 { Foundation.close(fd) }
                return nil
            }
            var timeout = timeval(tv_sec: 2, tv_usec: 0)
            _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            guard sendAll(fd, [0x6c, 0, 11, 0, 0, 0, 0, 0, 0, 0, 0, 0]), let head = readAll(fd, 8), head[0] == 1,
                  let body = readAll(fd, Int(u16(head, 6)) * 4), body.count >= 24 else {
                Foundation.close(fd)
                return nil
            }
            let screenOffset = 32 + ((Int(u16(body, 16)) + 3) & ~3) + Int(body[21]) * 8
            guard screenOffset + 4 <= body.count else { Foundation.close(fd); return nil }
            let client = X11TestClient(fd: fd, root: u32(body, screenOffset), idBase: u32(body, 4))
            client.atomPID = client.intern("_NET_WM_PID")
            client.atomExtents = client.intern("_NET_FRAME_EXTENTS")
            client.atomName = client.intern("_NET_WM_NAME")
            client.atomUTF8 = client.intern("UTF8_STRING")
            return client
        }

        func close() { Foundation.close(fd) }

        func createWindow(x: Int16, y: Int16, width: UInt16, height: UInt16, pid: UInt32, title: String, wmClass: String, extents: [UInt32]) -> UInt32 {
            let wid = idBase | nextID
            nextID += 1
            var payload = Self.bytes(wid) + Self.bytes(root)
            payload += Self.bytes(UInt16(bitPattern: x)) + Self.bytes(UInt16(bitPattern: y))
            payload += Self.bytes(width) + Self.bytes(height)
            payload += [0, 0, 1, 0] + Self.bytes(UInt32(0)) + Self.bytes(UInt32(0))
            sendReq(1, payload)
            changeProp(wid, atomPID, 6, 32, Self.bytes(pid))
            changeProp(wid, atomExtents, 6, 32, extents.flatMap(Self.bytes))
            changeProp(wid, atomName, atomUTF8, 8, [UInt8](title.utf8))
            changeProp(wid, 67, 31, 8, [UInt8](wmClass.utf8))
            return wid
        }

        func mapWindow(_ wid: UInt32) { sendReq(8, Self.bytes(wid)) }
        func destroyWindow(_ wid: UInt32) { sendReq(4, Self.bytes(wid)) }
        func raiseWindow(_ wid: UInt32) { sendReq(12, Self.bytes(wid) + [0x40, 0, 0, 0] + Self.bytes(UInt32(0))) }
        func sync() { sendReq(43, []); _ = readReply() }

        func waitUntilMapped(_ wid: UInt32) -> Bool {
            for _ in 0 ..< 40 {
                sendReq(3, Self.bytes(wid))
                if let reply = readReply(), reply[26] == 2 { return true }
                usleep(25_000)
            }
            return false
        }

        private func intern(_ name: String) -> UInt32 {
            let bytes = [UInt8](name.utf8)
            sendReq(16, Self.bytes(UInt16(bytes.count)) + [0, 0] + bytes)
            return readReply().map { Self.u32($0, 8) } ?? 0
        }

        private func changeProp(_ wid: UInt32, _ atom: UInt32, _ type: UInt32, _ format: UInt8, _ data: [UInt8]) {
            sendReq(18, Self.bytes(wid) + Self.bytes(atom) + Self.bytes(type) + [format, 0, 0, 0] + Self.bytes(UInt32(data.count / max(1, Int(format) / 8))) + data)
        }

        private func sendReq(_ opcode: UInt8, _ payload: [UInt8]) {
            let padded = payload + [UInt8](repeating: 0, count: (4 - (payload.count & 3)) & 3)
            _ = Self.sendAll(fd, [opcode, 0] + Self.bytes(UInt16(1 + padded.count / 4)) + padded)
        }

        private func readReply() -> [UInt8]? {
            for _ in 0 ..< 32 {
                guard let head = Self.readAll(fd, 32) else { return nil }
                if head[0] == 1 {
                    let extra = Int(Self.u32(head, 4)) * 4
                    if extra > 0 { _ = Self.readAll(fd, extra) }
                    return head
                }
                if head[0] == 0 { return nil }
            }
            return nil
        }

        private static func u16(_ bytes: [UInt8], _ offset: Int) -> UInt16 { UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8 }
        private static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 { UInt32(u16(bytes, offset)) | UInt32(u16(bytes, offset + 2)) << 16 }
        private static func bytes(_ value: UInt16) -> [UInt8] { [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)] }
        private static func bytes(_ value: UInt32) -> [UInt8] { bytes(UInt16(truncatingIfNeeded: value)) + bytes(UInt16(truncatingIfNeeded: value >> 16)) }

        private static func sendAll(_ fd: Int32, _ bytes: [UInt8]) -> Bool {
            var sent = 0
            while sent < bytes.count {
                let chunk = sent == 0 ? bytes : Array(bytes[sent...])
                let count = send(fd, chunk, chunk.count, Int32(MSG_NOSIGNAL))
                if count > 0 { sent += count } else if count < 0 && errno == EINTR { continue } else { return false }
            }
            return true
        }

        private static func readAll(_ fd: Int32, _ count: Int) -> [UInt8]? {
            var out: [UInt8] = []
            while out.count < count {
                var buf = [UInt8](repeating: 0, count: count - out.count)
                let n = recv(fd, &buf, buf.count, 0)
                if n > 0 { out.append(contentsOf: buf[0..<n]) } else if n < 0 && errno == EINTR { continue } else { return nil }
            }
            return out
        }
    }
    #endif
}
