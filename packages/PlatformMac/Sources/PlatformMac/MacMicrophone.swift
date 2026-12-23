import AVFoundation
import PlatformServices

final class MacMicrophone: NSObject, PlatformMicrophone, AVCaptureAudioDataOutputSampleBufferDelegate {
    static let format: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
    ]

    let sampleRate = 48000
    var route: PlatformObservation?
    private let session = AVCaptureSession()
    private let queue: DispatchQueue
    private var handler: ((PlatformMicrophoneEvent) -> Void)?
    private var loss: PlatformObservation?

    init?(device: AVCaptureDevice, queue: DispatchQueue, handler: @escaping (PlatformMicrophoneEvent) -> Void) {
        (self.queue, self.handler) = (queue, handler)
        super.init()
        let output = AVCaptureAudioDataOutput()
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input), session.canAddOutput(output) else { return nil }
        session.addInput(input)
        session.addOutput(output)
        output.audioSettings = Self.format
        output.setSampleBufferDelegate(self, queue: DispatchQueue(label: "microphone", qos: .userInitiated))
        loss = Self.observeLoss(of: device, in: session) { [weak self] in self?.send(.lost) }
        session.startRunning()
        guard session.isRunning else { return nil }
    }

    static func observeLoss(of device: AnyObject, in session: AnyObject, _ lost: @escaping () -> Void) -> PlatformObservation {
        let observations = [NotificationCenter.default.observe([.AVCaptureDeviceWasDisconnected], object: device, lost),
                            NotificationCenter.default.observe([.AVCaptureSessionRuntimeError], object: session, lost)]
        return PlatformBlockObservation { observations.forEach { $0.cancel() } }
    }

    func send(_ event: PlatformMicrophoneEvent) {
        queue.async { [weak self] in self?.handler?(event) }
    }

    func stop() {
        (handler, loss, route) = (nil, nil, nil)
        session.stopRunning()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        send(.sound(Self.bytes(of: sampleBuffer)))
    }

    static func bytes(of sampleBuffer: CMSampleBuffer) -> [UInt8] {
        guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return [] }
        var bytes = [UInt8](repeating: 0, count: CMBlockBufferGetDataLength(block))
        return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: &bytes) == noErr ? bytes : []
    }
}
