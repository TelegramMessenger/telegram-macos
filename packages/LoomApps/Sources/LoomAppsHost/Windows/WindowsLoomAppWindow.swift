#if LOOM_APP_WINDOW
import CLoomHost
import Foundation
import IsolatedProcess
import LoomDesktop
import LoomNavigation
import LoomUI
import WinSDK

final class WindowsLoomAppWindow: LoomAppHostSurface {
    private weak var host: LoomAppHost?
    private var program: LoomHostProgram?
    private var window: LoomViewWindow?
    private var title = ""
    private var icon: HICON?
    private var isDark = false
    let isContained = true

    var contentBoundsSize: CGSize? { window?.root.bounds.size }

    func attach(_ host: LoomAppHost) { self.host = host }

    func openWindow(title: String, size: CGSize, minSize: CGSize, dark: Bool) {
        self.title = title
        isDark = dark
        do {
            program = try LoomHostProgram(["--min-size", "\(Int(minSize.width))x\(Int(minSize.height))"], size: size)
            window = LoomViewWindow(size: size)
        } catch {
            terminate()
        }
    }

    func run() {
        while window == nil { RunLoop.main.run(mode: .default, before: .distantFuture) }
        guard let program, let window else { return }
        DispatchQueue.main.async { [weak self] in self?.dress() }
        Self.wake()
        _ = try? program.run(window, title: title)
        host?.windowWillClose()
        terminate()
    }

    func setApplicationIcon(_ data: Data, expectedWidth: Int, expectedHeight: Int) {
        var bytes = [UInt8](data)
        icon = CreateIconFromResourceEx(&bytes, DWORD(bytes.count), true, 0x0003_0000, 0, 0, UINT(LR_DEFAULTCOLOR))
        dress()
    }

    func applyAppearance(dark: Bool) {
        isDark = dark
        dress()
    }

    func show(_ view: any LoomPageView) {
        guard let root = window?.root else { return }
        root.subviews.forEach { $0.removeFromSuperview() }
        view.frame = root.bounds
        root.addSubview(view)
    }

    func showNotice(_ view: any LoomPageView) { window?.root.addSubview(view) }

    func terminate() {
        host?.willTerminate()
        IsolatedProgram.exit(0)
    }

    static func wake() { loom_host_signal() }

    private func dress() {
        guard let handle = HWND(bitPattern: UInt(loom_window_handle(0))) else { return }
        var dark = WindowsBool(isDark)
        DwmSetWindowAttribute(handle, DWORD(DWMWA_USE_IMMERSIVE_DARK_MODE.rawValue), &dark, DWORD(MemoryLayout.size(ofValue: dark)))
        guard let icon else { return }
        for size in [ICON_SMALL, ICON_BIG] { SendMessageW(handle, UINT(WM_SETICON), WPARAM(size), LPARAM(Int(bitPattern: icon))) }
    }
}
#endif
