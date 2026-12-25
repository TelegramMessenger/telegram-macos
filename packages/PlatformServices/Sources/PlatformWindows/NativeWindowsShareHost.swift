#if os(Windows)
import Foundation
import PlatformServices
import WinSDK

final class NativeWindowsShareHost: WindowsShareHost {
    private final class MonitorBox {
        var monitors: [String: WindowsMonitor] = [:]
    }

    private final class WindowBox {
        var windows: [WindowsShareWindow] = []
    }

    var currentProcessIdentifier: Int32 {
        Int32(bitPattern: GetCurrentProcessId())
    }

    func monitorsOfDisplayDevices() -> [WindowsMonitor?] {
        let monitorBox = MonitorBox()
        let monitorCallback: MONITORENUMPROC = { monitor, _, _, data in
            guard let monitor, let box = UnsafeMutableRawPointer(bitPattern: Int(data)) else {
                return true
            }
            let collector = Unmanaged<MonitorBox>.fromOpaque(box).takeUnretainedValue()
            var info = MONITORINFOEXW()
            info.cbSize = DWORD(MemoryLayout<MONITORINFOEXW>.size)
            let gotInfo = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: MONITORINFO.self, capacity: 1) {
                    GetMonitorInfoW(monitor, $0)
                }
            }
            guard gotInfo else {
                return true
            }
            let deviceName = NativeWindowsShareHost.decodeWideTuple(info.szDevice)
            let bounds = NativeWindowsShareHost.rect(info.rcMonitor)
            let workArea = NativeWindowsShareHost.rect(info.rcWork)
            var mode = DEVMODEW()
            mode.dmSize = WORD(MemoryLayout<DEVMODEW>.size)
            let hasMode = deviceName.withCString(encodedAs: UTF16.self) {
                EnumDisplaySettingsW($0, DWORD(bitPattern: -1), &mode)
            }
            let refreshRate = hasMode ? Double(mode.dmDisplayFrequency) : 0
            let dpi = hasMode && mode.dmLogPixels > 0 ? Int(mode.dmLogPixels) : 96
            let isPrimary = (info.dwFlags & DWORD(MONITORINFOF_PRIMARY)) != 0
            collector.monitors[deviceName.lowercased()] = WindowsMonitor(
                devicePath: deviceName,
                bounds: bounds,
                workArea: workArea,
                dpi: dpi,
                refreshRate: refreshRate,
                isPrimary: isPrimary
            )
            return true
        }
        let monitorPointer = Unmanaged.passUnretained(monitorBox).toOpaque()
        _ = EnumDisplayMonitors(nil, nil, monitorCallback, LPARAM(Int(bitPattern: monitorPointer)))

        var devices: [WindowsMonitor?] = []
        var deviceIndex: DWORD = 0
        while true {
            var device = DISPLAY_DEVICEW()
            device.cb = DWORD(MemoryLayout<DISPLAY_DEVICEW>.size)
            guard EnumDisplayDevicesW(nil, deviceIndex, &device, 0) else {
                break
            }
            deviceIndex += 1
            guard (device.StateFlags & DWORD(DISPLAY_DEVICE_ATTACHED_TO_DESKTOP)) != 0 else {
                devices.append(nil)
                continue
            }
            let deviceName = Self.decodeWideTuple(device.DeviceName)
            devices.append(monitorBox.monitors[deviceName.lowercased()])
        }
        return devices
    }

    func windowsFromFrontToBack() -> [WindowsShareWindow] {
        let box = WindowBox()
        let callback: WNDENUMPROC = { window, data in
            guard let window, let pointer = UnsafeMutableRawPointer(bitPattern: Int(data)) else {
                return true
            }
            let collector = Unmanaged<WindowBox>.fromOpaque(pointer).takeUnretainedValue()
            var processID: DWORD = 0
            _ = GetWindowThreadProcessId(window, &processID)
            let exStyle = GetWindowLongW(window, GWL_EXSTYLE)
            var cloaked: DWORD = 0
            _ = DwmGetWindowAttribute(
                window,
                DWORD(DWMWA_CLOAKED.rawValue),
                &cloaked,
                DWORD(MemoryLayout<DWORD>.size)
            )
            var rect = RECT()
            let hasExtendedBounds = DwmGetWindowAttribute(
                window,
                DWORD(DWMWA_EXTENDED_FRAME_BOUNDS.rawValue),
                &rect,
                DWORD(MemoryLayout<RECT>.size)
            ) == S_OK
            if !hasExtendedBounds {
                _ = GetWindowRect(window, &rect)
            }
            var classBuffer = [WCHAR](repeating: 0, count: 256)
            let classLength = Int(GetClassNameW(window, &classBuffer, Int32(classBuffer.count)))
            let className = classLength > 0 ? String(decoding: classBuffer.prefix(classLength), as: UTF16.self) : ""
            let record = WindowsWindowRecord(
                handle: UInt(bitPattern: window),
                processIdentifier: Int32(bitPattern: processID),
                isEnabled: IsWindowEnabled(window),
                isVisible: IsWindowVisible(window),
                isCloaked: cloaked != 0,
                isToolWindow: (exStyle & WS_EX_TOOLWINDOW) != 0,
                isTopLevel: true,
                isMinimized: IsIconic(window)
            )
            collector.windows.append(
                WindowsShareWindow(
                    window: record,
                    className: className,
                    bounds: NativeWindowsShareHost.rect(rect),
                    hasOwner: GetWindow(window, UINT(GW_OWNER)) != nil,
                    isAppWindow: (exStyle & WS_EX_APPWINDOW) != 0
                )
            )
            return true
        }
        let pointer = Unmanaged.passUnretained(box).toOpaque()
        _ = EnumWindows(callback, LPARAM(Int(bitPattern: pointer)))
        return box.windows
    }

    func answers(_ window: UInt, withinMilliseconds limit: UInt32) -> Bool {
        guard let handle = HWND(bitPattern: window) else { return false }
        var result: DWORD_PTR = 0
        return SendMessageTimeoutW(
            handle,
            UINT(WM_NULL),
            0,
            0,
            UINT(SMTO_ABORTIFHUNG | SMTO_BLOCK),
            limit,
            &result
        ) != 0
    }

    func title(of window: UInt) -> String {
        guard let handle = HWND(bitPattern: window) else { return "" }
        let length = Int(GetWindowTextLengthW(handle))
        guard length > 0 else { return "" }
        var buffer = [WCHAR](repeating: 0, count: length + 1)
        let copied = Int(GetWindowTextW(handle, &buffer, Int32(buffer.count)))
        guard copied > 0 else { return "" }
        return String(decoding: buffer.prefix(copied), as: UTF16.self)
    }

    private enum CaptureResult {
        case frame(PlatformVideoFrame)
        case skipped
        case gone
    }

    private final class CaptureState {
        private let lock = NSLock()
        private var cancelled = false
        private var timer: PlatformObservation?
        private var lastTimestamp: Int64 = -1

        var isCancelled: Bool { lock.withLock { cancelled } }

        func attach(_ observation: PlatformObservation) {
            let cancelImmediately = lock.withLock { () -> Bool in
                guard !cancelled else { return true }
                timer = observation
                return false
            }
            if cancelImmediately {
                observation.cancel()
            }
        }

        func cancel() {
            let active = lock.withLock { () -> PlatformObservation? in
                cancelled = true
                defer { timer = nil }
                return timer
            }
            active?.cancel()
        }

        func finish() -> Bool {
            let (shouldDeliver, active) = lock.withLock { () -> (Bool, PlatformObservation?) in
                guard !cancelled else { return (false, nil) }
                cancelled = true
                defer { timer = nil }
                return (true, timer)
            }
            active?.cancel()
            return shouldDeliver
        }

        func nextTimestamp(nowNanoseconds: UInt64) -> Int64? {
            lock.withLock {
                guard !cancelled else { return nil }
                let clamped = Int64(truncatingIfNeeded: nowNanoseconds & 0x7fff_ffff_ffff_ffff)
                let timestamp = clamped > lastTimestamp ? clamped : lastTimestamp + 1
                lastTimestamp = timestamp
                return timestamp
            }
        }
    }

    func capture(_ target: WindowsShareTarget, _ settings: PlatformSharePreviewSettings, receive: @escaping (PlatformCameraEvent) -> Void) -> PlatformObservation? {
        guard settings.maximumWidth > 0, settings.maximumHeight > 0,
              settings.framesPerSecond.isFinite, settings.framesPerSecond > 0 else { return nil }
        let interval = 1.0 / min(settings.framesPerSecond, 30.0)
        guard interval < 1e9 else { return nil }
        let state = CaptureState()
        let queue = DispatchQueue(label: "org.telegram.PlatformWindows.screen-capture", qos: .userInitiated)
        let timer = PlatformBlockObservation.repeating(every: interval, on: queue) { [weak self] in
            guard let self, !state.isCancelled else { return }
            switch self.captureFrame(target: target, settings: settings) {
            case let .frame(frame):
                guard let timestamp = state.nextTimestamp(nowNanoseconds: DispatchTime.now().uptimeNanoseconds) else { return }
                receive(.frame(frame, timestampNanoseconds: timestamp))
            case .skipped:
                break
            case .gone:
                guard state.finish() else { return }
                receive(.failed(.deviceRemoved))
            }
        }
        state.attach(timer)
        return PlatformBlockObservation { state.cancel() }
    }

    private func captureFrame(target: WindowsShareTarget, settings: PlatformSharePreviewSettings) -> CaptureResult {
        switch target {
        case let .screen(displayDevice):
            return captureScreen(displayDevice: displayDevice, settings: settings)
        case let .window(handle):
            return captureWindow(handle: handle, settings: settings)
        }
    }

    private static func targetSize(width: Int, height: Int, settings: PlatformSharePreviewSettings) -> (width: Int, height: Int)? {
        guard min(width, height, settings.maximumWidth, settings.maximumHeight) > 0 else { return nil }
        let clamped = PlatformSharePreviewSettings(
            maximumWidth: min(settings.maximumWidth, PlatformVideoFrame.maximumEdge),
            maximumHeight: min(settings.maximumHeight, PlatformVideoFrame.maximumEdge),
            framesPerSecond: settings.framesPerSecond,
            showsCursor: settings.showsCursor
        )
        return clamped.size(fitting: width, height)
    }

    private func captureScreen(displayDevice: Int, settings: PlatformSharePreviewSettings) -> CaptureResult {
        let devices = monitorsOfDisplayDevices()
        guard devices.indices.contains(displayDevice), let monitor = devices[displayDevice], !monitor.bounds.isEmpty else {
            return .gone
        }
        guard let dst = Self.targetSize(width: monitor.bounds.width, height: monitor.bounds.height, settings: settings) else {
            return .skipped
        }
        guard let screenDC = GetDC(nil) else { return .skipped }
        defer { ReleaseDC(nil, screenDC) }
        guard let memDC = CreateCompatibleDC(screenDC) else { return .skipped }
        defer { DeleteDC(memDC) }
        var bits: UnsafeMutableRawPointer?
        guard let bitmap = Self.makeTopDownDIB(dc: memDC, width: dst.width, height: dst.height, bits: &bits) else {
            return .skipped
        }
        defer { DeleteObject(bitmap) }
        guard let bits, let previous = SelectObject(memDC, bitmap) else { return .skipped }
        defer { SelectObject(memDC, previous) }
        _ = SetStretchBltMode(memDC, HALFTONE)
        _ = SetBrushOrgEx(memDC, 0, 0, nil)
        guard StretchBlt(
            memDC,
            0,
            0,
            Int32(dst.width),
            Int32(dst.height),
            screenDC,
            Int32(monitor.bounds.left),
            Int32(monitor.bounds.top),
            Int32(monitor.bounds.width),
            Int32(monitor.bounds.height),
            DWORD(SRCCOPY)
        ) else {
            return .skipped
        }
        if settings.showsCursor {
            Self.drawCursor(into: memDC, source: monitor.bounds, destinationWidth: dst.width, destinationHeight: dst.height)
        }
        guard GdiFlush() else { return .skipped }
        return Self.frameFromDIB(bits: bits, width: dst.width, height: dst.height)
    }

    private func captureWindow(handle: UInt, settings: PlatformSharePreviewSettings) -> CaptureResult {
        guard let hwnd = HWND(bitPattern: handle), IsWindow(hwnd) else { return .gone }
        guard IsWindowVisible(hwnd), !IsIconic(hwnd) else { return .skipped }
        var rect = RECT()
        let hasExtendedBounds = DwmGetWindowAttribute(
            hwnd,
            DWORD(DWMWA_EXTENDED_FRAME_BOUNDS.rawValue),
            &rect,
            DWORD(MemoryLayout<RECT>.size)
        ) == S_OK
        if !hasExtendedBounds && !GetWindowRect(hwnd, &rect) {
            return .skipped
        }
        let bounds = Self.rect(rect)
        guard !bounds.isEmpty else { return .skipped }
        guard let dst = Self.targetSize(width: bounds.width, height: bounds.height, settings: settings) else {
            return .skipped
        }
        guard let srcDC = CreateCompatibleDC(nil) else { return .skipped }
        defer { DeleteDC(srcDC) }
        var srcBits: UnsafeMutableRawPointer?
        guard let srcBitmap = Self.makeTopDownDIB(dc: srcDC, width: bounds.width, height: bounds.height, bits: &srcBits) else {
            return .skipped
        }
        defer { DeleteObject(srcBitmap) }
        guard let srcBits, let previousSrc = SelectObject(srcDC, srcBitmap) else { return .skipped }
        defer { SelectObject(srcDC, previousSrc) }
        let printed = PrintWindow(hwnd, srcDC, UINT(PW_RENDERFULLCONTENT)) || PrintWindow(hwnd, srcDC, 0)
        guard printed else { return .skipped }
        if dst.width == bounds.width && dst.height == bounds.height {
            guard GdiFlush() else { return .skipped }
            return Self.frameFromDIB(bits: srcBits, width: dst.width, height: dst.height)
        }
        guard let dstDC = CreateCompatibleDC(srcDC) else { return .skipped }
        defer { DeleteDC(dstDC) }
        var dstBits: UnsafeMutableRawPointer?
        guard let dstBitmap = Self.makeTopDownDIB(dc: dstDC, width: dst.width, height: dst.height, bits: &dstBits) else {
            return .skipped
        }
        defer { DeleteObject(dstBitmap) }
        guard let dstBits, let previousDst = SelectObject(dstDC, dstBitmap) else { return .skipped }
        defer { SelectObject(dstDC, previousDst) }
        _ = SetStretchBltMode(dstDC, HALFTONE)
        _ = SetBrushOrgEx(dstDC, 0, 0, nil)
        guard StretchBlt(
            dstDC,
            0,
            0,
            Int32(dst.width),
            Int32(dst.height),
            srcDC,
            0,
            0,
            Int32(bounds.width),
            Int32(bounds.height),
            DWORD(SRCCOPY)
        ), GdiFlush() else {
            return .skipped
        }
        return Self.frameFromDIB(bits: dstBits, width: dst.width, height: dst.height)
    }

    private static func makeTopDownDIB(dc: HDC, width: Int, height: Int, bits: inout UnsafeMutableRawPointer?) -> HBITMAP? {
        var info = BITMAPINFO()
        info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        info.bmiHeader.biWidth = Int32(width)
        info.bmiHeader.biHeight = -Int32(height)
        info.bmiHeader.biPlanes = 1
        info.bmiHeader.biBitCount = 32
        info.bmiHeader.biCompression = DWORD(BI_RGB)
        return CreateDIBSection(dc, &info, UINT(DIB_RGB_COLORS), &bits, nil, 0)
    }

    private static func frameFromDIB(bits: UnsafeMutableRawPointer, width: Int, height: Int) -> CaptureResult {
        let count = width * height * 4
        let buffer = Array(UnsafeBufferPointer(start: bits.assumingMemoryBound(to: UInt8.self), count: count))
        guard let frame = WindowsScreenSharing.videoFrame(width: width, height: height, bgra: buffer) else {
            return .skipped
        }
        return .frame(frame)
    }

    private static func drawCursor(into dc: HDC, source: WindowsRect, destinationWidth: Int, destinationHeight: Int) {
        var cursorInfo = CURSORINFO()
        cursorInfo.cbSize = DWORD(MemoryLayout<CURSORINFO>.size)
        guard GetCursorInfo(&cursorInfo), (cursorInfo.flags & DWORD(CURSOR_SHOWING)) != 0, let icon = cursorInfo.hCursor else {
            return
        }
        let cursorX = Int(cursorInfo.ptScreenPos.x)
        let cursorY = Int(cursorInfo.ptScreenPos.y)
        guard source.contains(x: cursorX, y: cursorY) else { return }
        var iconInfo = ICONINFO()
        guard GetIconInfo(icon, &iconInfo) else { return }
        defer {
            if let mask = iconInfo.hbmMask { DeleteObject(mask) }
            if let color = iconInfo.hbmColor { DeleteObject(color) }
        }
        var iconWidth = Int(GetSystemMetrics(SM_CXCURSOR))
        var iconHeight = Int(GetSystemMetrics(SM_CYCURSOR))
        if let bitmapHandle = iconInfo.hbmColor ?? iconInfo.hbmMask {
            var bitmap = BITMAP()
            if GetObjectW(bitmapHandle, Int32(MemoryLayout<BITMAP>.size), &bitmap) > 0, bitmap.bmWidth > 0, bitmap.bmHeight > 0 {
                iconWidth = Int(bitmap.bmWidth)
                iconHeight = iconInfo.hbmColor == nil ? max(1, Int(bitmap.bmHeight) / 2) : Int(bitmap.bmHeight)
            }
        }
        let scaleX = Double(destinationWidth) / Double(source.width)
        let scaleY = Double(destinationHeight) / Double(source.height)
        let drawX = Int((Double(cursorX - Int(iconInfo.xHotspot) - source.left) * scaleX).rounded())
        let drawY = Int((Double(cursorY - Int(iconInfo.yHotspot) - source.top) * scaleY).rounded())
        let drawWidth = max(1, Int((Double(iconWidth) * scaleX).rounded()))
        let drawHeight = max(1, Int((Double(iconHeight) * scaleY).rounded()))
        _ = DrawIconEx(dc, Int32(drawX), Int32(drawY), icon, Int32(drawWidth), Int32(drawHeight), 0, nil, UINT(DI_NORMAL))
    }

    private static func rect(_ value: RECT) -> WindowsRect {
        WindowsRect(left: Int(value.left), top: Int(value.top), right: Int(value.right), bottom: Int(value.bottom))
    }

    private static func decodeWideTuple<T>(_ value: T) -> String {
        withUnsafePointer(to: value) { pointer in
            pointer.withMemoryRebound(to: WCHAR.self, capacity: MemoryLayout<T>.size / MemoryLayout<WCHAR>.size) {
                String(decodingCString: $0, as: UTF16.self)
            }
        }
    }
}
#endif
