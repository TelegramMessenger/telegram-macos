import Foundation

public protocol PlatformMicrophone: AnyObject {
    var sampleRate: Int { get }
    func stop()
}

public enum PlatformMicrophoneEvent: Equatable {
    case sound([UInt8])
    case routeChanged
    case lost
}

public enum PlatformMicrophoneError: Error {
    case denied, unavailable
}

public struct PlatformMicrophoneMeter {
    private let window: Int
    private var (peak, seen) = (Int16(0), 0)

    public init(sampleRate: Int) { window = max(1, sampleRate / 40) }

    public mutating func add(_ bytes: [UInt8], report: (Float) -> Void) {
        for index in 0 ..< bytes.count / 2 {
            let sample = Int16(bitPattern: UInt16(bytes[2 * index]) | UInt16(bytes[2 * index + 1]) << 8)
            (peak, seen) = (max(peak, Int16(clamping: sample.magnitude)), seen + 1)
            guard seen >= window else { continue }
            report(Float(peak) / 4000)
            (peak, seen) = (0, 0)
        }
    }
}

public final class HeadlessMicrophoneInput: PlatformCaptureInput {
    public let uniqueID: String
    public let isConnected: Bool
    public var localizedName: String { uniqueID }
    public let isSuspended = false, capturesVideo = false, capturesMuxedMedia = false

    public init(uniqueID: String, isConnected: Bool = true) { (self.uniqueID, self.isConnected) = (uniqueID, isConnected) }
}

public final class HeadlessMicrophone: PlatformMicrophone {
    public let uniqueID: String
    public let sampleRate: Int
    let followsDefault: Bool
    private var handler: ((PlatformMicrophoneEvent) -> Void)?
    private var played = 0

    init(uniqueID: String, sampleRate: Int, followsDefault: Bool, handler: @escaping (PlatformMicrophoneEvent) -> Void) {
        (self.uniqueID, self.sampleRate, self.followsDefault, self.handler) = (uniqueID, sampleRate, followsDefault, handler)
    }

    public var isStopped: Bool { handler == nil }
    public func stop() { handler = nil }

    public func playTone(seconds: Double, amplitude: Int16 = 8000) {
        let end = played + Int((seconds * Double(sampleRate)).rounded())
        while played < end {
            let next = min(end, played + sampleRate / 100)
            send(.sound((played ..< next).flatMap { index -> [UInt8] in
                let sample = UInt16(bitPattern: Int16((sin(Double(index) * 880 * .pi / Double(sampleRate)) * Double(amplitude)).rounded()))
                return [UInt8(truncatingIfNeeded: sample), UInt8(sample >> 8)]
            }))
            played = next
        }
    }

    func send(_ event: PlatformMicrophoneEvent) {
        let handler = self.handler
        if event == .lost { stop() }
        handler?(event)
    }
}

public final class HeadlessCaptureDevices: PlatformCaptureDevices {
    public var microphones: [PlatformCaptureInput]
    public var cameras: [PlatformCaptureInput] = []
    public var isMicrophoneDenied = false
    public var sampleRate = 48000
    public private(set) var opened: [HeadlessMicrophone] = []
    private var observers: [UUID: () -> Void] = [:]

    public init(microphones: [PlatformCaptureInput] = []) { self.microphones = microphones }

    public func cameras(includingMuxed: Bool) -> [PlatformCaptureInput] { cameras }
    public var defaultCamera: PlatformCaptureInput? { cameras.first }
    public var defaultMicrophone: PlatformCaptureInput? { microphones.first }
    public var audioOutputs: [PlatformAudioOutput] { [] }
    public var defaultAudioOutputID: String { "" }
    public func observeSampleRates(of outputs: [PlatformAudioOutput], _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
    public func cameraPreview(uniqueID: String, mirrored: Bool?, fills: Bool) -> PlatformCameraPreview? { nil }
    public func afterCameraPreviewChanges(_ action: @escaping () -> Void) { DispatchQueue.main.async(execute: action) }

    public func observeChanges(on queue: DispatchQueue, _ handler: @escaping () -> Void) -> PlatformObservation {
        let id = UUID()
        observers[id] = handler
        return PlatformBlockObservation { [weak self] in self?.observers[id] = nil }
    }

    public func startMicrophone(uniqueID: String?, on queue: DispatchQueue, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformMicrophone {
        guard !isMicrophoneDenied else { throw PlatformMicrophoneError.denied }
        guard let input = uniqueID == nil ? defaultMicrophone : microphones.first(where: { $0.uniqueID == uniqueID }) else { throw PlatformMicrophoneError.unavailable }
        let microphone = HeadlessMicrophone(uniqueID: input.uniqueID, sampleRate: sampleRate, followsDefault: uniqueID == nil, handler: handler)
        opened.append(microphone)
        return microphone
    }

    public func makeDefault(_ uniqueID: String) {
        microphones = microphones.filter { $0.uniqueID == uniqueID } + microphones.filter { $0.uniqueID != uniqueID }
        opened.filter(\.followsDefault).forEach { $0.send(.routeChanged) }
        observers.values.forEach { $0() }
    }

    public func unplug(_ uniqueID: String) {
        microphones.removeAll { $0.uniqueID == uniqueID }
        opened.filter { $0.uniqueID == uniqueID }.forEach { $0.send(.lost) }
        observers.values.forEach { $0() }
    }
}
