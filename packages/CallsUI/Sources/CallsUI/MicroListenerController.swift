import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramCallsCore

private let queue = Queue(name: "micro-listen", qos: .background)

final class MicroListenerContextObject {
    private let queue: Queue
    private let device: Signal<PlatformCaptureInput?, NoError>
    private let devices: PlatformCaptureDevices
    private let deviceDisposable = MetaDisposable()
    private var active: (device: PlatformCaptureInput, microphone: PlatformMicrophone, meter: PlatformMicrophoneMeter)?
    private var onLevel: ((Float) -> Void)?

    init(queue: Queue, device: Signal<PlatformCaptureInput?, NoError>, devices: PlatformCaptureDevices) {
        (self.queue, self.device, self.devices) = (queue, device, devices)
    }

    deinit { stop() }

    static func input(_ uniqueID: String, in devices: IODevices, permission: Bool) -> PlatformCaptureInput? {
        permission ? devices.audioInput.first { $0.uniqueID == uniqueID && $0.isConnected } : nil
    }

    func resume(onLevel: @escaping (Float) -> Void) {
        guard self.onLevel == nil else { return }
        self.onLevel = onLevel
        deviceDisposable.set((device |> deliverOn(queue)).start(next: { [weak self] in self?.listen(to: $0) }))
    }

    func stop() {
        onLevel = nil
        deviceDisposable.set(nil)
        close()
    }

    private func listen(to device: PlatformCaptureInput?) {
        guard onLevel != nil, active == nil || active?.device !== device else { return }
        close()
        guard let device, let microphone = try? devices.startMicrophone(uniqueID: device.uniqueID, on: queue.queue, { [weak self] in self?.receive($0) }) else { return }
        active = (device, microphone, PlatformMicrophoneMeter(sampleRate: microphone.sampleRate))
    }

    private func close() {
        guard let microphone = active?.microphone else { return }
        microphone.stop()
        active = nil
        onLevel?(0)
    }

    private func receive(_ event: PlatformMicrophoneEvent) {
        switch event {
        case let .sound(bytes): active?.meter.add(bytes) { onLevel?($0) }
        case .lost: close()
        case .routeChanged: break
        }
    }
}

public final class MicroListenerContext {
    private let contextRef: QueueLocalObject<MicroListenerContextObject>

    public init(devices: DevicesContext, deviceUID: String) {
        contextRef = .init(queue: queue) {
            MicroListenerContextObject(queue: queue, device: combineLatest(devices.signal, requestMicrophonePermission()) |> map {
                MicroListenerContextObject.input(deviceUID, in: $0, permission: $1)
            }, devices: Platform.current.captureDevices)
        }
    }

    deinit { contextRef.syncWith { $0.stop() } }
    public func pause() { contextRef.syncWith { $0.stop() } }

    public func resume(onLevel: @escaping (Float) -> Void) {
        contextRef.syncWith { $0.resume { level in DispatchQueue.main.async { onLevel(level) } } }
    }
}
