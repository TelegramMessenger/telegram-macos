import Dispatch
import Foundation
import PlatformServices

public protocol WindowsFileDialogSession: AnyObject {
    func cancel()
}

public protocol WindowsFileDialogDriver: AnyObject {
    func present(_ request: WindowsFileDialogRequest, completion: @escaping (WindowsFileDialogResponse) -> Void) -> WindowsFileDialogSession?
}

public final class WindowsFilePanels: PlatformFilePanels {
    private let driver: WindowsFileDialogDriver
    private let deliver: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var active: [ObjectIdentifier: PlatformPanel] = [:]

    public init(driver: WindowsFileDialogDriver, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.driver = driver
        self.deliver = deliver
    }

    deinit { cancelAll() }

    @discardableResult
    public func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                     completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        let dialog = WindowsFileDialogRequest(open: request, host: host)
        return present(dialog, host: host, willPresent: willPresent, result: { $0.files(for: dialog) }, completion: completion)
    }

    @discardableResult
    public func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                     completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        let dialog = WindowsFileDialogRequest(save: request, host: host)
        return present(dialog, host: host, willPresent: willPresent, result: { $0.file(for: dialog) }, completion: completion)
    }

    public func cancelAll() {
        let panels = lock.withLock { Array(active.values) }
        panels.forEach { $0.cancel() }
    }

    private func present<Value>(_ request: WindowsFileDialogRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                                result: @escaping (WindowsFileDialogResponse) -> PlatformPanelResult<Value>,
                                completion: @escaping (PlatformPanelResult<Value>) -> Void) -> PlatformPanel {
        let panel = WindowsPanel(driver: driver, result: result) { [weak self, deliver] panel, outcome in
            self?.forget(panel)
            deliver { completion(outcome) }
        }
        lock.withLock { active[ObjectIdentifier(panel)] = panel }
        if case let .sheet(window) = host, let parent = window as? WindowsParentWindow {
            panel.keep(parent.observeClose { [weak panel] in panel?.cancel() })
        }
        willPresent?(panel)
        panel.start(request)
        return panel
    }

    private func forget(_ panel: PlatformPanel) {
        lock.withLock { active[ObjectIdentifier(panel)] = nil }
    }
}

private final class WindowsPanel<Value>: PlatformPanel {
    private let driver: WindowsFileDialogDriver
    private let result: (WindowsFileDialogResponse) -> PlatformPanelResult<Value>
    private let lock = NSLock()
    private var finish: ((PlatformPanel, PlatformPanelResult<Value>) -> Void)?
    private var observations: [PlatformObservation] = []
    private var session: WindowsFileDialogSession?
    private var cancelsOnSession = false

    init(driver: WindowsFileDialogDriver, result: @escaping (WindowsFileDialogResponse) -> PlatformPanelResult<Value>,
         finish: @escaping (PlatformPanel, PlatformPanelResult<Value>) -> Void) {
        self.driver = driver
        self.result = result
        self.finish = finish
    }

    func start(_ request: WindowsFileDialogRequest) {
        guard lock.withLock({ finish != nil }) else { return }
        guard let session = driver.present(request, completion: { [weak self] response in
            if let self { self.complete(self.result(response)) }
        }) else {
            complete(.failed)
            return
        }
        let shouldCancel: Bool = lock.withLock {
            if cancelsOnSession {
                cancelsOnSession = false
                return true
            }
            if finish != nil {
                self.session = session
            }
            return false
        }
        if shouldCancel {
            session.cancel()
        }
    }

    func cancel() {
        complete(.cancelled, cancellingSession: true)
    }

    func keep(_ observation: PlatformObservation) {
        let isOpen: Bool = lock.withLock {
            if finish != nil { observations.append(observation) }
            return finish != nil
        }
        if !isOpen { observation.cancel() }
    }

    private func complete(_ outcome: PlatformPanelResult<Value>, cancellingSession: Bool = false) {
        let state: (finish: ((PlatformPanel, PlatformPanelResult<Value>) -> Void)?, observations: [PlatformObservation], session: WindowsFileDialogSession?) = lock.withLock {
            guard let finish else { return (nil, [], nil) }
            self.finish = nil
            let observations = self.observations
            self.observations = []
            let session = cancellingSession ? self.session : nil
            if cancellingSession, self.session == nil {
                self.cancelsOnSession = true
            }
            self.session = nil
            return (finish, observations, session)
        }
        guard let finish = state.finish else { return }
        state.observations.forEach { $0.cancel() }
        state.session?.cancel()
        finish(self, outcome)
    }
}
