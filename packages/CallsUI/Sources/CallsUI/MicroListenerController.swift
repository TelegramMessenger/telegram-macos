import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramCallsCore

private let queue = Queue(name: "micro-listen", qos: .background)

final class MicroListenerContextObject {
    private let queue: Queue
    private let device: Signal<PlatformCaptureInput?, NoError>
    private let openMicrophone: (DispatchQueue, @escaping ([UInt8]) -> Void) -> PlatformMicrophone?
    private let deviceDisposable = MetaDisposable()
    private var active: (device: PlatformCaptureInput, microphone: PlatformMicrophone)?
    private var onLevel: ((Float) -> Void)?
    private var (peak, seen) = (Int16(0), 0)

    init(queue: Queue, device: Signal<PlatformCaptureInput?, NoError>, openMicrophone: @escaping (DispatchQueue, @escaping ([UInt8]) -> Void) -> PlatformMicrophone?) {
        (self.queue, self.device, self.openMicrophone) = (queue, device, openMicrophone)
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
        guard let device, let microphone = openMicrophone(queue.queue, { [weak self] in self?.receive($0) }) else { return }
        active = (device, microphone)
    }

    private func close() {
        guard let microphone = active?.microphone else { return }
        microphone.stop()
        (active, peak, seen) = (nil, 0, 0)
        onLevel?(0)
    }

    private func receive(_ bytes: [UInt8]) {
        guard let window = active.map({ max(1, $0.microphone.sampleRate / 40) }) else { return }
        for index in 0 ..< bytes.count / 2 {
            let sample = Int16(bitPattern: UInt16(bytes[2 * index]) | UInt16(bytes[2 * index + 1]) << 8)
            peak = max(peak, Int16(clamping: sample.magnitude))
            seen += 1
            if seen >= window {
                onLevel?(Float(peak) / 4000)
                (peak, seen) = (0, 0)
            }
        }
    }
}

public final class MicroListenerContext {
    private let contextRef: QueueLocalObject<MicroListenerContextObject>

    public init(devices: DevicesContext, deviceUID: String) {
        contextRef = .init(queue: queue) {
            MicroListenerContextObject(queue: queue, device: combineLatest(devices.signal, requestMicrophonePermission()) |> map {
                MicroListenerContextObject.input(deviceUID, in: $0, permission: $1)
            }) { Platform.current.captureDevices.startMicrophone(uniqueID: deviceUID, on: $0, $1) }
        }
    }

    deinit { contextRef.syncWith { $0.stop() } }
    public func pause() { contextRef.syncWith { $0.stop() } }

    public func resume(onLevel: @escaping (Float) -> Void) {
        contextRef.syncWith { $0.resume { level in DispatchQueue.main.async { onLevel(level) } } }
    }
}
