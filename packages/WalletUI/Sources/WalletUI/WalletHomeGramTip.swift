import PlatformMac
import Foundation
import TelegramContext
import TelegramUtils
import SwiftSignalKit
import LoomCore
import LoomUI

@available(macOS 10.15, *)
final class WalletHomeGramTip {
    private let context: any AccountContextProtocol
    private let countRequest = MetaDisposable()
    private weak var view: LoomView?
    private var inputMonitor: PlatformObservation?

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    deinit {
        countRequest.dispose()
        stopMonitoringInput()
    }

    func attach(_ view: LoomView) {
        guard self.view !== view else { return }
        self.view = view
        _ = view.runtime.handle("gramTipAccount", [.int(Int(context.peerId.id._internalGetInt64Value()))])
    }

    func visibilityChanged(_ visible: Bool) {
        _ = view?.runtime.handle("gramTipVisibility", [.bool(visible), .double(ProcessInfo.processInfo.systemUptime)])
    }

    func invalidate() {
        countRequest.dispose()
        stopMonitoringInput()
        view = nil
    }

    func handle(_ event: String, arguments: [Value]) {
        switch event {
        case "gramTipReadCount":
            guard let request = arguments.first else { return }
            countRequest.set((ApplicationSpecificNotice.getWalletGramTooltip(accountManager: context.sharedContext.accountManager)
            |> deliverOnMainQueue).start(next: { [weak self] count in
                self?.view?.handle("gramTipCount", [request, .int(Int(count))])
            }))
        case "gramTipPresented":
            _ = ApplicationSpecificNotice.incrementWalletGramTooltip(accountManager: context.sharedContext.accountManager).startStandalone()
            startMonitoringInput()
        case "gramTipDismissed":
            stopMonitoringInput()
        default:
            break
        }
    }

    private func startMonitoringInput() {
        stopMonitoringInput()
        let window = view?.window
        inputMonitor = Platform.current.input.monitorLocal(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { [weak self, weak window] event in
            if let window, event.window === window {
                self?.view?.handle("gramTipInput")
            }
            return event
        }
    }

    private func stopMonitoringInput() {
        if let inputMonitor {
            inputMonitor.cancel()
            self.inputMonitor = nil
        }
    }
}
