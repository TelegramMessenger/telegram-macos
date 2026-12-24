import Foundation
import LoomCore
import LoomTelegramAPI
import PlatformServices

final class ClientCameraSettings: LoomAppDataBackend {
    let hub = LoomAppDataHub()
    private let devices: PlatformCaptureDevices?
    private let preview: ClientCameraPreview
    private var selected: String?
    private var initialDefault: String?
    private var visible = false
    private var emit: ((LoomAppDataUpdate) -> Void)?
    private var observation: PlatformObservation?
    private var timer: ClientTimer?
    private let sample: HeadlessCameraSession?
    private weak var screen: Screen?

    init(devices: PlatformCaptureDevices, makeSession: @escaping (String) -> PlatformCameraSession?) {
        self.devices = devices
        preview = ClientCameraPreview(makeSession: makeSession)
        sample = nil
    }

    init() {
        let camera = HeadlessCameraSession(width: 320, height: 180)
        sample = camera
        devices = nil
        preview = ClientCameraPreview { _ in camera }
    }

    deinit { observation?.cancel() }

    func attach(_ page: Screen) {
        screen = page
        page.draw { [weak preview] in preview?.draw($0, $1, $2) ?? false }
        preview.failed = { [weak page] reason in
            page?.show(["cameraFailure": reason == .permissionDenied ? "denied" : "unavailable"])
        }
    }

    func setVisible(_ visible: Bool) {
        guard self.visible != visible else { return }
        self.visible = visible
        observation?.cancel()
        observation = nil
        timer = nil
        guard visible else { return preview.show(nil) }
        observation = devices?.observeChanges(on: .main) { [weak self] in self?.refresh() }
        refresh()
        if let sample {
            timer = ClientTimer(1.0 / 30, repeats: true) {
                sample.tick(timestampNanoseconds: Int64(DispatchTime.now().uptimeNanoseconds))
            }
        }
    }

    private func refresh(retry: Bool = false) {
        guard visible else { return }
        let inputs = devices?.cameras(includingMuxed: false) ?? []
        let cameras: [Value] = inputs.map {
            ["id": .string($0.uniqueID), "title": .string($0.localizedName), "isConnected": .bool($0.isConnected), "isSuspended": .bool($0.isSuspended)]
        }
        if initialDefault == nil { initialDefault = sample == nil ? devices?.defaultCamera?.uniqueID : "sample" }
        let choice = selected ?? initialDefault
        let id = sample != nil || inputs.contains(where: { $0.uniqueID == choice && $0.isConnected && !$0.isSuspended }) ? choice : nil
        let values = sample == nil ? cameras : [["id": "sample", "title": "Sample", "isConnected": true, "isSuspended": false]]
        let value = LoomAppData.callDevices(camera: values, input: [], output: [], defaultCamera: selected == nil ? id : initialDefault, defaultInput: nil,
                                            selected: LoomAppData.selectedCallDevices(camera: selected, input: nil, output: nil))
        emit?(LoomAppDataUpdate(value))
        if retry || id == nil || id != preview.device {
            screen?.show(["cameraFailure": id == nil ? "unavailable" : ""])
            preview.show(id, retry: retry)
        }
    }

    func setting(_ key: String) -> LoomAppSetting? { nil }
    func present(_ native: Any, for call: LoomCall) {}

    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        guard case .callDevices = request.fields else { return {} }
        self.emit = emit
        refresh()
        return { [weak self] in self?.emit = nil }
    }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        guard case let .setCallDevice(kind, id) = request.fields, kind == "camera" else { return }
        selected = id.isEmpty ? nil : id
        initialDefault = nil
        refresh(retry: true)
    }
}
